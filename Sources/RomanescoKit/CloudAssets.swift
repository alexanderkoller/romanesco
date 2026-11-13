import CryptoKit
import Foundation
@preconcurrency import CloudKit

public protocol CloudPhotoAssetTransport: Sendable {
    func existingJPEGHashes(_ hashes: Set<String>, householdID: EntityID) async throws -> Set<String>
    func uploadJPEG(_ data: Data, hash: String, householdID: EntityID) async throws
    func downloadJPEG(hash: String, householdID: EntityID) async throws -> Data?
    func uploadJPEGs(_ assets: [String: Data], householdID: EntityID) async throws
    func downloadJPEGs(hashes: Set<String>, householdID: EntityID) async throws -> [String: Data]
}

public extension CloudPhotoAssetTransport {
    func uploadJPEGs(_ assets: [String: Data], householdID: EntityID) async throws {
        for (hash, data) in assets {
            try await uploadJPEG(data, hash: hash, householdID: householdID)
        }
    }

    func downloadJPEGs(hashes: Set<String>, householdID: EntityID) async throws -> [String: Data] {
        var result: [String: Data] = [:]
        for hash in hashes {
            if let data = try await downloadJPEG(hash: hash, householdID: householdID) {
                result[hash] = data
            }
        }
        return result
    }
}

public struct PhotoAssetSyncReport: Equatable, Sendable {
    public var uploadedCount: Int
    public var downloadedCount: Int
    public var missingHashes: Set<String>

    public init(uploadedCount: Int, downloadedCount: Int, missingHashes: Set<String>) {
        self.uploadedCount = uploadedCount
        self.downloadedCount = downloadedCount
        self.missingHashes = missingHashes
    }
}

public struct PhotoAssetSynchronizer: Sendable {
    private let local: any PhotoAssetStore
    private let cloud: any CloudPhotoAssetTransport

    public init(local: any PhotoAssetStore, cloud: any CloudPhotoAssetTransport) {
        self.local = local
        self.cloud = cloud
    }

    public static func referencedHashes(in recipes: [Recipe], householdID: EntityID) -> Set<String> {
        Set(
            recipes.lazy
                .filter { !$0.isDeleted && $0.householdID == householdID }
                .flatMap { $0.photos.lazy.map(\.assetHash) }
        )
    }

    public func synchronize(recipes: [Recipe], householdID: EntityID) async throws -> PhotoAssetSyncReport {
        let hashes = Self.referencedHashes(in: recipes, householdID: householdID)
        guard !hashes.isEmpty else {
            return PhotoAssetSyncReport(uploadedCount: 0, downloadedCount: 0, missingHashes: [])
        }

        var localAssets: [String: Data] = [:]
        var locallyMissing: Set<String> = []
        for hash in hashes {
            if let data = try await local.data(for: hash) {
                localAssets[hash] = data
            } else {
                locallyMissing.insert(hash)
            }
        }

        let existing = try await cloud.existingJPEGHashes(Set(localAssets.keys), householdID: householdID)
        let uploads = localAssets.filter { !existing.contains($0.key) }
        try await cloud.uploadJPEGs(uploads, householdID: householdID)

        // A successful non-atomic CloudKit save is not proof that every record
        // exists. Verify the complete referenced set before reporting success.
        let verifiedCloudHashes = try await cloud.existingJPEGHashes(hashes, householdID: householdID)
        let downloadable = locallyMissing.intersection(verifiedCloudHashes)
        let downloads = try await cloud.downloadJPEGs(hashes: downloadable, householdID: householdID)
        let missingHashes = hashes.subtracting(verifiedCloudHashes)
            .union(downloadable.subtracting(downloads.keys))
        try await local.saveJPEGBatch(downloads)
        return PhotoAssetSyncReport(
            uploadedCount: uploads.count,
            downloadedCount: downloads.count,
            missingHashes: missingHashes
        )
    }
}

public actor InMemoryCloudPhotoAssetTransport: CloudPhotoAssetTransport {
    private var values: [EntityID: [String: Data]] = [:]
    public init() {}

    public func existingJPEGHashes(_ hashes: Set<String>, householdID: EntityID) -> Set<String> {
        Set(values[householdID, default: [:]].keys).intersection(hashes)
    }

    public func uploadJPEG(_ data: Data, hash: String, householdID: EntityID) throws {
        guard Self.hash(data) == hash else { throw DomainError.validation("Photo hash does not match its bytes.") }
        if let existing = values[householdID]?[hash], existing != data {
            throw DomainError.storage("A photo hash was reused with different bytes.")
        }
        values[householdID, default: [:]][hash] = data
    }

    public func downloadJPEG(hash: String, householdID: EntityID) -> Data? { values[householdID]?[hash] }

    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

public actor CloudKitPhotoAssetTransport: CloudPhotoAssetTransport {
    private static let transferBatchSize = 20
    private static let transferBatchBytes = 15 * 1_024 * 1_024
    private static let maximumSaveAttempts = 3
    private let container: CKContainer
    private let routes: any HouseholdCloudRouteProvider
    private let stagingDirectory: URL

    public init(containerIdentifier: String, routes: any HouseholdCloudRouteProvider,
                stagingDirectory: URL? = nil) throws {
        container = CKContainer(identifier: containerIdentifier)
        self.routes = routes
        let root = stagingDirectory ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("RomanescoCloudAssets", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        self.stagingDirectory = root
    }

    public func existingJPEGHashes(_ hashes: Set<String>, householdID: EntityID) async throws -> Set<String> {
        guard !hashes.isEmpty else { return [] }
        let route = try await routes.route(for: householdID)
        let database = database(for: route.database)
        var existing: Set<String> = []
        let values = hashes.map { hash in
            (hash, CKRecord.ID(recordName: "asset-\(hash)", zoneID: route.zoneID))
        }
        for start in stride(from: 0, to: values.count, by: 200) {
            let batch = Array(values[start..<min(start + 200, values.count)])
            let hashesByID = Dictionary(uniqueKeysWithValues: batch.map { ($0.1, $0.0) })
            let results = try await database.records(for: batch.map(\.1), desiredKeys: ["hash", "bytes"])
            for (recordID, result) in results {
                switch result {
                case .success(let record):
                    if let requestedHash = hashesByID[recordID],
                       record["hash"] as? String == requestedHash,
                       let asset = record["bytes"] as? CKAsset,
                       asset.fileURL != nil {
                        existing.insert(requestedHash)
                    }
                case .failure(let error as CKError) where error.code == .unknownItem:
                    continue
                case .failure(let error):
                    throw error
                }
            }
        }
        return existing
    }

    public func uploadJPEG(_ data: Data, hash: String, householdID: EntityID) async throws {
        guard InMemoryCloudPhotoAssetTransport.hash(data) == hash else {
            throw DomainError.validation("Photo hash does not match its bytes.")
        }
        let route = try await routes.route(for: householdID)
        let database = database(for: route.database)
        let recordID = CKRecord.ID(recordName: "asset-\(hash)", zoneID: route.zoneID)
        let fileURL = stagingDirectory.appendingPathComponent("upload-\(UUID().uuidString).jpg")
        try data.write(to: fileURL, options: [.atomic])
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let record = CKRecord(recordType: "PhotoAsset", recordID: recordID)
        record["hash"] = hash as CKRecordValue
        record["bytes"] = CKAsset(fileURL: fileURL)
        do { _ = try await database.save(record) }
        catch let error as CKError where error.code == .serverRecordChanged {
            guard let serverHash = error.serverRecord?["hash"] as? String, serverHash == hash else {
                throw DomainError.storage("Cloud photo identity collision.")
            }
        }
    }

    public func uploadJPEGs(_ assets: [String: Data], householdID: EntityID) async throws {
        guard !assets.isEmpty else { return }
        for (hash, data) in assets where InMemoryCloudPhotoAssetTransport.hash(data) != hash {
            throw DomainError.validation("Photo hash does not match its bytes.")
        }
        let route = try await routes.route(for: householdID)
        let database = database(for: route.database)
        for batch in Self.transferBatches(Array(assets)) {
            let directory = stagingDirectory.appendingPathComponent("upload-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: directory) }
            let records = try batch.map { hash, data in
                let fileURL = directory.appendingPathComponent("\(hash).jpg")
                try data.write(to: fileURL, options: [.atomic])
                let recordID = CKRecord.ID(recordName: "asset-\(hash)", zoneID: route.zoneID)
                let record = CKRecord(recordType: "PhotoAsset", recordID: recordID)
                record["hash"] = hash as CKRecordValue
                record["bytes"] = CKAsset(fileURL: fileURL)
                return record
            }
            try await save(records, to: database)
        }
    }

    public func downloadJPEG(hash: String, householdID: EntityID) async throws -> Data? {
        let route = try await routes.route(for: householdID)
        let recordID = CKRecord.ID(recordName: "asset-\(hash)", zoneID: route.zoneID)
        let record: CKRecord
        do { record = try await database(for: route.database).record(for: recordID) }
        catch let error as CKError where error.code == .unknownItem { return nil }
        guard let asset = record["bytes"] as? CKAsset, let fileURL = asset.fileURL else {
            throw DomainError.storage("Cloud photo record has no asset file.")
        }
        let data = try Data(contentsOf: fileURL)
        guard InMemoryCloudPhotoAssetTransport.hash(data) == hash else {
            throw DomainError.storage("Downloaded photo failed its integrity check.")
        }
        return data
    }

    public func downloadJPEGs(hashes: Set<String>, householdID: EntityID) async throws -> [String: Data] {
        guard !hashes.isEmpty else { return [:] }
        let route = try await routes.route(for: householdID)
        let database = database(for: route.database)
        let values = hashes.map { hash in
            (hash, CKRecord.ID(recordName: "asset-\(hash)", zoneID: route.zoneID))
        }
        var downloads: [String: Data] = [:]
        for start in stride(from: 0, to: values.count, by: Self.transferBatchSize) {
            let batch = Array(values[start..<min(start + Self.transferBatchSize, values.count)])
            let hashesByID = Dictionary(uniqueKeysWithValues: batch.map { ($0.1, $0.0) })
            let results = try await database.records(for: batch.map(\.1), desiredKeys: ["hash", "bytes"])
            for (recordID, result) in results {
                switch result {
                case .success(let record):
                    guard let requestedHash = hashesByID[recordID],
                          record["hash"] as? String == requestedHash,
                          let asset = record["bytes"] as? CKAsset,
                          let fileURL = asset.fileURL else {
                        throw DomainError.storage("Cloud photo record has invalid metadata.")
                    }
                    let data = try Data(contentsOf: fileURL)
                    guard InMemoryCloudPhotoAssetTransport.hash(data) == requestedHash else {
                        throw DomainError.storage("Downloaded photo failed its integrity check.")
                    }
                    downloads[requestedHash] = data
                case .failure(let error as CKError) where error.code == .unknownItem:
                    continue
                case .failure(let error):
                    throw error
                }
            }
        }
        return downloads
    }

    private func database(for target: HouseholdCloudDatabase) -> CKDatabase {
        container.database(with: target.cloudKitScope)
    }

    private static func transferBatches(_ values: [(key: String, value: Data)]) -> [[(key: String, value: Data)]] {
        var batches: [[(key: String, value: Data)]] = []
        var current: [(key: String, value: Data)] = []
        var currentBytes = 0
        for value in values {
            if !current.isEmpty,
               (current.count >= transferBatchSize || currentBytes + value.value.count > transferBatchBytes) {
                batches.append(current)
                current = []
                currentBytes = 0
            }
            current.append(value)
            currentBytes += value.value.count
        }
        if !current.isEmpty { batches.append(current) }
        return batches
    }

    private func save(_ records: [CKRecord], to database: CKDatabase) async throws {
        var attempt = 0
        while true {
            do {
                let results = try await database.modifyRecords(
                    saving: records,
                    deleting: [],
                    savePolicy: .changedKeys,
                    atomically: false
                ).saveResults
                guard results.count == records.count,
                      records.allSatisfy({ results[$0.recordID] != nil }) else {
                    throw DomainError.storage("CloudKit returned an incomplete photo upload result.")
                }
                for record in records {
                    guard let result = results[record.recordID] else { continue }
                    if case .failure(let error) = result { throw error }
                }
                return
            } catch let error as CKError where Self.isRetryable(error) && attempt < Self.maximumSaveAttempts - 1 {
                attempt += 1
                let delay = error.userInfo[CKErrorRetryAfterKey] as? TimeInterval ?? Double(attempt)
                try await Task.sleep(for: .seconds(delay))
            }
        }
    }

    private static func isRetryable(_ error: CKError) -> Bool {
        switch error.code {
        case .networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited, .zoneBusy:
            true
        default:
            false
        }
    }
}
