import Foundation
@preconcurrency import CloudKit

/// The durable CloudKit configuration for one Romanesco collection.
///
/// A route only describes where synchronization happens. `ownerHasShare` is
/// deliberately separate so an owner can use the private database without
/// first creating a family share.
public struct HouseholdCloudConfiguration: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var route: HouseholdCloudRoute
    public var ownerHasShare: Bool
    public var schemaVersion: Int

    public init(
        route: HouseholdCloudRoute,
        ownerHasShare: Bool = false,
        schemaVersion: Int = currentSchemaVersion
    ) {
        self.route = route
        self.ownerHasShare = route.role == .owner && ownerHasShare
        self.schemaVersion = schemaVersion
    }

    public var statusState: HouseholdShareStatus.State {
        switch route.role {
        case .participant:
            return .participant
        case .owner:
            return ownerHasShare ? .ownerShared : .ownerPrivate
        }
    }

    private enum CodingKeys: String, CodingKey {
        case route, ownerHasShare, schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let version = try values.decode(Int.self, forKey: .schemaVersion)
        guard version == Self.currentSchemaVersion else {
            throw DecodingError.dataCorruptedError(
                forKey: .schemaVersion,
                in: values,
                debugDescription: "Cloud configuration schema \(version) is incompatible with supported schema \(Self.currentSchemaVersion)."
            )
        }
        let route = try values.decode(HouseholdCloudRoute.self, forKey: .route)
        self.init(
            route: route,
            ownerHasShare: try values.decode(Bool.self, forKey: .ownerHasShare),
            schemaVersion: version
        )
    }
}

/// Minimal backend surface shared by `UserDefaults` and iCloud key-value
/// storage. Keeping this protocol small makes configuration persistence testable
/// without coupling the domain model to either singleton store.
public protocol HouseholdCloudConfigurationKeyValueStore: AnyObject {
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
    func removeObject(forKey key: String)
}

extension UserDefaults: HouseholdCloudConfigurationKeyValueStore {}
extension NSUbiquitousKeyValueStore: HouseholdCloudConfigurationKeyValueStore {}

public final class HouseholdCloudConfigurationStore {
    public static let configurationKey = "Romanesco.HouseholdCloudConfiguration"
    public static let lastSyncHouseholdKey = "Romanesco.LastCloudSync.HouseholdID"
    public static let lastSyncDateKey = "Romanesco.LastCloudSync.Date"

    private let local: any HouseholdCloudConfigurationKeyValueStore
    private let shared: (any HouseholdCloudConfigurationKeyValueStore)?
    private let namespace: String?
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    /// - Parameters:
    ///   - local: Device-local storage. Last successful sync is always recorded
    ///     here because it describes an actual result on this device.
    ///   - shared: Optional iCloud key-value storage used only to make the route
    ///     and share state discoverable on another device for the same account.
    public init(
        local: any HouseholdCloudConfigurationKeyValueStore = UserDefaults.standard,
        shared: (any HouseholdCloudConfigurationKeyValueStore)? = nil,
        namespace: String? = nil
    ) {
        self.local = local
        self.shared = shared
        self.namespace = namespace?.isEmpty == false ? namespace : nil
    }

    public func load(
        for householdID: EntityID? = nil,
        preferShared: Bool = false
    ) -> HouseholdCloudConfiguration? {
        let configurationKey = key(Self.configurationKey)
        if preferShared,
           let data = shared?.object(forKey: configurationKey) as? Data,
           let configuration = decodedConfiguration(from: data, for: householdID) {
            local.set(data, forKey: configurationKey)
            return configuration
        }
        if let data = local.object(forKey: configurationKey) as? Data {
            return decodedConfiguration(from: data, for: householdID)
        }
        if let data = shared?.object(forKey: configurationKey) as? Data {
            guard let configuration = decodedConfiguration(from: data, for: householdID) else { return nil }
            local.set(data, forKey: configurationKey)
            return configuration
        }
        return nil
    }

    public func save(_ configuration: HouseholdCloudConfiguration) throws {
        let data = try encoder.encode(configuration)
        local.set(data, forKey: key(Self.configurationKey))
        shared?.set(data, forKey: key(Self.configurationKey))
    }

    public func clear() {
        local.removeObject(forKey: key(Self.configurationKey))
        local.removeObject(forKey: key(Self.lastSyncHouseholdKey))
        local.removeObject(forKey: key(Self.lastSyncDateKey))
        shared?.removeObject(forKey: key(Self.configurationKey))
    }

    public func recordSuccessfulSync(for householdID: EntityID, at date: Date = Date()) {
        local.set(householdID.uuidString, forKey: key(Self.lastSyncHouseholdKey))
        local.set(date, forKey: key(Self.lastSyncDateKey))
    }

    public func lastSuccessfulSync(for householdID: EntityID) -> Date? {
        guard local.object(forKey: key(Self.lastSyncHouseholdKey)) as? String == householdID.uuidString else {
            return nil
        }
        return local.object(forKey: key(Self.lastSyncDateKey)) as? Date
    }

    private func key(_ base: String) -> String {
        namespace.map { "\(base).\($0)" } ?? base
    }

    private func decodedConfiguration(
        from data: Data,
        for householdID: EntityID?
    ) -> HouseholdCloudConfiguration? {
        guard let configuration = try? decoder.decode(HouseholdCloudConfiguration.self, from: data),
              householdID.map({ $0 == configuration.route.householdID }) ?? true else {
            return nil
        }
        return configuration
    }
}

/// The account’s selection in its private default zone, independent of the selected replication engine.
struct CloudCollectionDirectory: Sendable {
    let database: CKDatabase
    let environment: String
    private struct ActiveCollectionManifest: Codable {
        var route: HouseholdCloudRoute
        var name: String
        var environment: String
        var updatedAt: Date
    }

    static let legacyManifest = "romanesco-active-collection-v1"

    func activeCollection(recordName: String = Self.legacyManifest) async throws -> CloudCollectionCandidate? {
        let recordID = CKRecord.ID(recordName: recordName)
        let record: CKRecord
        do {
            record = try await database.record(for: recordID)
        } catch let error as CKError where error.code == .unknownItem {
            return nil
        }
        guard let data = record["payload"] as? Data else {
            throw DomainError.storage("The active iCloud collection record has no payload.")
        }
        let manifest = try JSONDecoder.storage.decode(ActiveCollectionManifest.self, from: data)
        guard manifest.environment == environment else { return nil }
        return CloudCollectionCandidate(
            route: manifest.route,
            name: manifest.name,
            lastMutationAt: manifest.updatedAt
        )
    }

    func publishActiveCollection(route: HouseholdCloudRoute, name: String, replacing expectedHouseholdID: EntityID?,
                                 recordName: String = Self.legacyManifest, priorRoute: HouseholdCloudRoute? = nil) async throws {
        let recordID = CKRecord.ID(recordName: recordName)
        let record: CKRecord
        do {
            let existing = try await database.record(for: recordID)
            guard let data = existing["payload"] as? Data else {
                throw DomainError.storage("The active iCloud collection record has no payload.")
            }
            let manifest = try JSONDecoder.storage.decode(ActiveCollectionManifest.self, from: data)
            if manifest.environment == environment, manifest.route != route {
                if recordName != Self.legacyManifest, manifest.route != priorRoute {
                    throw DomainError.conflict
                }
                if manifest.route.householdID != route.householdID && manifest.route.householdID != expectedHouseholdID {
                    throw DomainError.conflict
                }
            }
            record = existing
        } catch let error as CKError where error.code == .unknownItem {
            record = CKRecord(recordType: "Mutation", recordID: recordID)
        }
        let manifest = ActiveCollectionManifest(
            route: route,
            name: name,
            environment: environment,
            updatedAt: Date()
        )
        record["householdID"] = route.householdID.uuidString as CKRecordValue
        record["createdAt"] = manifest.updatedAt as CKRecordValue
        record["payload"] = try JSONEncoder.storage.encode(manifest) as CKRecordValue
        _ = try await database.save(record)
    }
}
