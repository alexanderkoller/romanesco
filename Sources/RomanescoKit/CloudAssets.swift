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

public struct MissingCloudPhotosError: Error, Sendable {
    public let count: Int
    public init(count: Int) { self.count = count }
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
                .filter { $0.householdID == householdID }
                .flatMap { $0.photos.lazy.map(\.assetHash) }
        )
    }

    public func synchronize(recipes: [Recipe], householdID: EntityID) async throws -> PhotoAssetSyncReport {
        try await synchronize(hashes: Self.referencedHashes(in: recipes, householdID: householdID), householdID: householdID)
    }

    /// Locally present content-addressed files require no network or byte reads on a warm device.
    public func downloadMissing(hashes: Set<String>, householdID: EntityID) async throws -> PhotoAssetSyncReport {
        let localHashes = try await local.existingHashes(hashes)
        return try await synchronize(hashes: hashes.subtracting(localHashes), householdID: householdID)
    }

    public func synchronize(hashes: Set<String>, householdID: EntityID) async throws -> PhotoAssetSyncReport {
        var report = PhotoAssetSyncReport(uploadedCount: 0, downloadedCount: 0, missingHashes: [])
        let ordered = hashes.sorted()
        // Bound live JPEG buffers even for a phone joining a large collection.
        for start in stride(from: 0, to: ordered.count, by: 8) {
            let batch = Set(ordered[start..<min(start + 8, ordered.count)])
            let localHashes = try await local.existingHashes(batch)
            let remote = try await cloud.existingJPEGHashes(batch, householdID: householdID)
            let needed = localHashes.subtracting(remote)
            if !needed.isEmpty {
                var uploads: [String: Data] = [:]
                for hash in needed { uploads[hash] = try await local.data(for: hash) }
                try await cloud.uploadJPEGs(uploads, householdID: householdID)
                report.uploadedCount += uploads.count
                let verified = try await cloud.existingJPEGHashes(needed, householdID: householdID)
                report.missingHashes.formUnion(needed.subtracting(verified))
            }
            let downloadable = remote.subtracting(localHashes)
            if !downloadable.isEmpty {
                let downloads = try await cloud.downloadJPEGs(hashes: downloadable, householdID: householdID)
                try await local.saveJPEGBatch(downloads)
                report.downloadedCount += downloads.count
                report.missingHashes.formUnion(downloadable.subtracting(downloads.keys))
            }
            report.missingHashes.formUnion(batch.subtracting(localHashes).subtracting(remote))
        }
        return report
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
                stagingDirectory: URL? = nil) {
        container = CKContainer(identifier: containerIdentifier)
        self.routes = routes
        self.stagingDirectory = stagingDirectory ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("RomanescoCloudAssets", isDirectory: true)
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
        try await uploadJPEGs([hash: data], householdID: householdID)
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
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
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
        try await downloadJPEGs(hashes: [hash], householdID: householdID)[hash]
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
