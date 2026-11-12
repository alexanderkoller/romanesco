import CryptoKit
import Foundation
@preconcurrency import CloudKit

public protocol CloudPhotoAssetTransport: Sendable {
    func uploadJPEG(_ data: Data, hash: String, householdID: EntityID) async throws
    func downloadJPEG(hash: String, householdID: EntityID) async throws -> Data?
}

public actor InMemoryCloudPhotoAssetTransport: CloudPhotoAssetTransport {
    private var values: [EntityID: [String: Data]] = [:]
    public init() {}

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

    private func database(for target: HouseholdCloudDatabase) -> CKDatabase {
        container.database(with: target.cloudKitScope)
    }
}
