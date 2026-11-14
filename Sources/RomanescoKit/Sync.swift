import Foundation
@preconcurrency import CloudKit

public struct CloudCollectionCandidate: Identifiable, Hashable, Sendable {
    public var route: HouseholdCloudRoute
    public var name: String
    public var lastMutationAt: Date?
    public var recipeCount: Int?

    public init(
        route: HouseholdCloudRoute,
        name: String,
        lastMutationAt: Date? = nil,
        recipeCount: Int? = nil
    ) {
        self.route = route
        self.name = name
        self.lastMutationAt = lastMutationAt
        self.recipeCount = recipeCount
    }

    public var id: EntityID { route.householdID }
    public var role: HouseholdCloudRole { route.role }
}

public enum CloudActivationDecision: Equatable, Sendable {
    case createCloudCollection
    case synchronizeExisting(CloudCollectionCandidate)
    case confirmReplacement(CloudCollectionCandidate)

    public static func decide(
        localHouseholdID: EntityID,
        activeCollection: CloudCollectionCandidate?
    ) -> Self {
        guard let activeCollection else { return .createCloudCollection }
        return activeCollection.id == localHouseholdID
            ? .synchronizeExisting(activeCollection)
            : .confirmReplacement(activeCollection)
    }
}

public protocol MutationTransport: Sendable {
    func prepare(householdID: EntityID) async throws
    func upload(_ mutations: [Mutation], householdID: EntityID) async throws -> Set<EntityID>
    func fetch(householdID: EntityID) async throws -> [Mutation]
    /// Replays the complete mutation history for bootstrapping an empty local
    /// repository. Device-local incremental checkpoints must not suppress it.
    func fetchAll(householdID: EntityID) async throws -> [Mutation]
    /// Commits the transport checkpoint produced by the preceding fetch. The
    /// coordinator calls this only after every fetched mutation was applied,
    /// so a crash or repository failure safely replays an idempotent batch.
    func acknowledgeFetchedChanges(householdID: EntityID) async throws
}

public extension MutationTransport {
    func fetchAll(householdID: EntityID) async throws -> [Mutation] {
        try await fetch(householdID: householdID)
    }
}

public extension MutationTransport {
    func acknowledgeFetchedChanges(householdID: EntityID) async throws {}
}

public actor InMemoryMutationTransport: MutationTransport {
    private var mutations: [EntityID: [EntityID: Mutation]] = [:]
    public init() {}
    public func prepare(householdID: EntityID) async throws { mutations[householdID, default: [:]] = mutations[householdID, default: [:]] }
    public func upload(_ values: [Mutation], householdID: EntityID) async throws -> Set<EntityID> {
        var accepted: Set<EntityID> = []
        for value in values where value.householdID == householdID {
            if let existing = mutations[householdID]?[value.id], existing != value {
                throw DomainError.storage("A mutation ID was reused with a different payload.")
            }
            mutations[householdID, default: [:]][value.id] = value; accepted.insert(value.id)
        }
        return accepted
    }
    public func fetch(householdID: EntityID) async throws -> [Mutation] { Array(mutations[householdID, default: [:]].values) }
}

public actor SyncCoordinator {
    private let repository: any RecipeRepository
    private let transport: any MutationTransport
    public init(repository: any RecipeRepository, transport: any MutationTransport) {
        self.repository = repository; self.transport = transport
    }

    /// Creates or validates the remote scope without uploading local mutations.
    /// This lets callers stage and verify referenced assets before publishing
    /// recipe records that point at them.
    public func prepare(householdID: EntityID) async throws {
        try await transport.prepare(householdID: householdID)
    }

    /// Ensures a newly selected CloudKit environment has a complete bootstrap
    /// even when this repository's ordinary outbox was acknowledged in another
    /// environment. Existing remote households keep using incremental sync.
    public func ensureRemoteBootstrap() async throws {
        guard let household = try await repository.currentHousehold() else { return }
        try await transport.prepare(householdID: household.id)
        let remote = try await transport.fetchAll(householdID: household.id)
        guard !remote.contains(where: { $0.entityKind == .household }) else { return }

        let portable = try await repository.exportHousehold()
        var snapshotState = StoreState.empty()
        try snapshotState.restorePortableForSyncSnapshot(portable)
        let snapshot = snapshotState.outbox
        let accepted = try await transport.upload(snapshot, householdID: household.id)
        guard accepted.count == snapshot.count else {
            throw DomainError.storage("CloudKit accepted only part of the collection bootstrap.")
        }
    }

    public func synchronize() async throws {
        guard let household = try await repository.currentHousehold() else { return }
        try await transport.prepare(householdID: household.id)
        let pending = try await repository.pendingMutations()
        let accepted = try await transport.upload(pending, householdID: household.id)
        if !accepted.isEmpty { try await repository.acknowledgeMutations(accepted) }
        let fetched = try await transport.fetch(householdID: household.id)
        if !fetched.isEmpty { try await repository.applyRemoteMutations(fetched) }
        try await transport.acknowledgeFetchedChanges(householdID: household.id)
    }

    /// Bootstraps a newly accepted shared household before the local store has a
    /// Household value. The owner's household mutation establishes local scope;
    /// normal bidirectional synchronization can then continue.
    public func synchronize(householdID: EntityID) async throws {
        try await transport.prepare(householdID: householdID)
        let fetched = try await transport.fetchAll(householdID: householdID)
        if !fetched.isEmpty { try await repository.applyRemoteMutations(fetched) }
        guard try await repository.currentHousehold()?.id == householdID else {
            throw DomainError.cloudBootstrapUnavailable
        }
        try await transport.acknowledgeFetchedChanges(householdID: householdID)
        try await synchronize()
    }
}

/// CloudKit transport for the shared household zone. The app target must supply a real
/// container identifier and iCloud entitlements before physical-device validation.
public actor CloudKitMutationTransport: MutationTransport {
    private struct ActiveCollectionManifest: Codable {
        var route: HouseholdCloudRoute
        var name: String
        var environment: String
        var updatedAt: Date
    }

    private static let activeCollectionRecordName = "romanesco-active-collection-v1"
    public static let databaseChangeSubscriptionPrefix = "romanesco-database-changes-v1"
    public static let maximumInlineMutationBytes = 750_000
    private static let uploadBatchSize = 200
    private let container: CKContainer
    private let containerIdentifier: String
    private let checkpointNamespace: String
    private let routes: any HouseholdCloudRouteProvider
    private let checkpointStore: CloudMutationCheckpointStore
    private var pendingChangeTokens: [String: CKServerChangeToken] = [:]

    public init(containerIdentifier: String, routes: any HouseholdCloudRouteProvider,
                checkpointStore: CloudMutationCheckpointStore = CloudMutationCheckpointStore(),
                checkpointNamespace: String = "default") {
        container = CKContainer(identifier: containerIdentifier)
        self.containerIdentifier = containerIdentifier
        self.checkpointNamespace = checkpointNamespace
        self.routes = routes
        self.checkpointStore = checkpointStore
    }

    public nonisolated static func encodedInlineMutation(_ mutation: Mutation) throws -> Data {
        let encoded = try JSONEncoder.storage.encode(mutation)
        guard encoded.count <= maximumInlineMutationBytes else {
            throw DomainError.validation("A sync mutation exceeds the inline CloudKit limit; photo bytes must use CKAsset records.")
        }
        return encoded
    }

    public nonisolated static func decodeInlineMutation(
        _ data: Data?,
        expectedHouseholdID: EntityID
    ) throws -> Mutation {
        guard let data else {
            throw DomainError.storage("A CloudKit mutation record has no payload.")
        }
        let mutation: Mutation
        do {
            mutation = try JSONDecoder.storage.decode(Mutation.self, from: data)
        } catch {
            throw DomainError.storage("A CloudKit mutation payload is corrupt: \(error.localizedDescription)")
        }
        guard mutation.householdID == expectedHouseholdID else {
            throw DomainError.storage("A CloudKit mutation belongs to another household.")
        }
        return mutation
    }

    public nonisolated static func databaseChangeSubscriptionID(
        checkpointNamespace: String,
        database: HouseholdCloudDatabase
    ) -> CKSubscription.ID {
        let namespace = checkpointNamespace
            .lowercased()
            .map { $0.isLetter || $0.isNumber ? $0 : "-" }
        return "\(databaseChangeSubscriptionPrefix)-\(String(namespace))-\(database.rawValue)"
    }

    public nonisolated static func isDatabaseChangeSubscriptionID(_ value: String?) -> Bool {
        value?.hasPrefix("\(databaseChangeSubscriptionPrefix)-") == true
    }

    public func prepare(householdID: EntityID) async throws {
        let route = try await routes.route(for: householdID)
        if route.role == .owner {
            let zone = CKRecordZone(zoneID: route.zoneID)
            _ = try await database(for: route.database).modifyRecordZones(saving: [zone], deleting: [])
        }
        try await ensureDatabaseChangeSubscription(for: route.database)
    }

    private func ensureDatabaseChangeSubscription(for target: HouseholdCloudDatabase) async throws {
        let database = database(for: target)
        let subscriptionID = Self.databaseChangeSubscriptionID(
            checkpointNamespace: checkpointNamespace,
            database: target
        )
        do {
            _ = try await database.subscription(for: subscriptionID)
            return
        } catch let error as CKError where error.code == .unknownItem {
            // The subscription is per iCloud account and database. Create it
            // lazily after the active route is known.
        }

        let subscription = CKDatabaseSubscription(subscriptionID: subscriptionID)
        let notificationInfo = CKSubscription.NotificationInfo()
        notificationInfo.shouldSendContentAvailable = true
        subscription.notificationInfo = notificationInfo
        do {
            _ = try await database.save(subscription)
        } catch {
            // Another device using the same iCloud account may have created
            // the deterministic subscription concurrently.
            if (try? await database.subscription(for: subscriptionID)) != nil { return }
            throw error
        }
    }

    public func upload(_ mutations: [Mutation], householdID: EntityID) async throws -> Set<EntityID> {
        let route = try await routes.route(for: householdID)
        let database = database(for: route.database)
        var accepted: Set<EntityID> = []
        let values = try mutations.filter { $0.householdID == householdID }.map { mutation in
            let recordID = CKRecord.ID(recordName: mutation.id.uuidString.lowercased(), zoneID: route.zoneID)
            let record = CKRecord(recordType: "Mutation", recordID: recordID)
            record["householdID"] = householdID.uuidString as CKRecordValue
            record["createdAt"] = mutation.createdAt as CKRecordValue
            record["payload"] = try Self.encodedInlineMutation(mutation) as CKRecordValue
            return (mutation, record)
        }
        for start in stride(from: 0, to: values.count, by: Self.uploadBatchSize) {
            let batch = Array(values[start..<min(start + Self.uploadBatchSize, values.count)])
            let results = try await database.modifyRecords(
                saving: batch.map(\.1), deleting: [], savePolicy: .ifServerRecordUnchanged, atomically: false
            ).saveResults
            for (mutation, record) in batch {
                guard let result = results[record.recordID] else {
                    throw DomainError.storage("CloudKit omitted a mutation upload result.")
                }
                switch result {
                case .success:
                    accepted.insert(mutation.id)
                case .failure(let error as CKError) where error.code == .serverRecordChanged:
                    if let server = error.serverRecord,
                       let data = server["payload"] as? Data,
                       data == (record["payload"] as? Data) { accepted.insert(mutation.id) }
                    else { throw DomainError.storage("Cloud record identity collision.") }
                case .failure(let error):
                    throw error
                }
            }
        }
        return accepted
    }

    public func fetch(householdID: EntityID) async throws -> [Mutation] {
        let route = try await routes.route(for: householdID)
        let key = checkpointKey(route: route)
        let savedToken = try await checkpointStore.token(forKey: key)
        do {
            let result = try await fetchChanges(route: route, since: savedToken, householdID: householdID)
            pendingChangeTokens[key] = result.token
            return result.mutations
        } catch let error as CKError where error.code == .changeTokenExpired && savedToken != nil {
            // CloudKit can expire old tokens. Clear only this route's token and
            // replay the zone; repository mutation IDs make the fallback safe.
            try await checkpointStore.removeToken(forKey: key)
            let result = try await fetchChanges(route: route, since: nil, householdID: householdID)
            pendingChangeTokens[key] = result.token
            return result.mutations
        }
    }

    public func fetchAll(householdID: EntityID) async throws -> [Mutation] {
        let route = try await routes.route(for: householdID)
        let key = checkpointKey(route: route)
        let result = try await fetchChanges(route: route, since: nil, householdID: householdID)
        pendingChangeTokens[key] = result.token
        return result.mutations
    }

    public func acknowledgeFetchedChanges(householdID: EntityID) async throws {
        let route = try await routes.route(for: householdID)
        let key = checkpointKey(route: route)
        guard let token = pendingChangeTokens.removeValue(forKey: key) else { return }
        try await checkpointStore.save(token, forKey: key)
    }

    /// Finds CloudKit zones that contain their own household bootstrap mutation.
    /// This lets a new device recover when iCloud KVS still points at an older,
    /// empty collection route. Callers must only auto-select an unambiguous result.
    public func discoverBootstrapRoutes() async throws -> [HouseholdCloudRoute] {
        try await discoverBootstrapCollections().map(\.route)
    }

    public func discoverBootstrapCollections() async throws -> [CloudCollectionCandidate] {
        var candidates: [HouseholdCloudRoute] = []
        for (target, role) in [
            (HouseholdCloudDatabase.privateDatabase, HouseholdCloudRole.owner),
            (.sharedDatabase, .participant)
        ] {
            let zones = try await database(for: target).allRecordZones()
            for zone in zones {
                guard let householdID = Self.householdID(fromZoneName: zone.zoneID.zoneName) else { continue }
                let route = HouseholdCloudRoute(
                    householdID: householdID,
                    role: role,
                    database: target,
                    zoneName: zone.zoneID.zoneName,
                    ownerRecordName: zone.zoneID.ownerName
                )
                do {
                    let result = try await fetchChanges(route: route, since: nil, householdID: householdID)
                    if result.mutations.contains(where: { $0.entityKind == .household }) {
                        candidates.append(route)
                    }
                } catch let error as CKError where error.code == .unknownItem {
                    continue
                }
            }
        }
        var collections: [CloudCollectionCandidate] = []
        for route in candidates {
            let result = try await fetchChanges(route: route, since: nil, householdID: route.householdID)
            let repository = InMemoryRepository()
            try await repository.applyRemoteMutations(result.mutations)
            guard let household = try await repository.currentHousehold(), household.id == route.householdID else {
                continue
            }
            let recipeCount = try await repository.fetchRecipes(query: RecipeQuery()).count
            collections.append(CloudCollectionCandidate(
                route: route,
                name: household.name,
                lastMutationAt: result.mutations.map(\.createdAt).max(),
                recipeCount: recipeCount
            ))
        }
        return collections.sorted {
            ($0.lastMutationAt ?? .distantPast) > ($1.lastMutationAt ?? .distantPast)
        }
    }

    public func activeCollection() async throws -> CloudCollectionCandidate? {
        let recordID = CKRecord.ID(recordName: Self.activeCollectionRecordName)
        let record: CKRecord
        do {
            record = try await container.privateCloudDatabase.record(for: recordID)
        } catch let error as CKError where error.code == .unknownItem {
            return nil
        }
        guard let data = record["payload"] as? Data else {
            throw DomainError.storage("The active iCloud collection record has no payload.")
        }
        let manifest = try JSONDecoder.storage.decode(ActiveCollectionManifest.self, from: data)
        guard manifest.environment == checkpointNamespace else { return nil }
        return CloudCollectionCandidate(
            route: manifest.route,
            name: manifest.name,
            lastMutationAt: manifest.updatedAt
        )
    }

    public func publishActiveCollection(
        route: HouseholdCloudRoute,
        name: String,
        replacing expectedHouseholdID: EntityID? = nil
    ) async throws {
        let database = container.privateCloudDatabase
        let recordID = CKRecord.ID(recordName: Self.activeCollectionRecordName)
        let record: CKRecord
        do {
            let existing = try await database.record(for: recordID)
            if let data = existing["payload"] as? Data,
               let manifest = try? JSONDecoder.storage.decode(ActiveCollectionManifest.self, from: data),
               manifest.environment == checkpointNamespace,
               manifest.route.householdID != route.householdID,
               manifest.route.householdID != expectedHouseholdID {
                throw DomainError.conflict
            }
            record = existing
        } catch let error as CKError where error.code == .unknownItem {
            record = CKRecord(recordType: "Mutation", recordID: recordID)
        }
        let manifest = ActiveCollectionManifest(
            route: route,
            name: name,
            environment: checkpointNamespace,
            updatedAt: Date()
        )
        record["householdID"] = route.householdID.uuidString as CKRecordValue
        record["createdAt"] = manifest.updatedAt as CKRecordValue
        record["payload"] = try JSONEncoder.storage.encode(manifest) as CKRecordValue
        _ = try await database.save(record)
    }

    public nonisolated static func householdID(fromZoneName zoneName: String) -> EntityID? {
        let prefix = "household-"
        guard zoneName.hasPrefix(prefix) else { return nil }
        return UUID(uuidString: String(zoneName.dropFirst(prefix.count)))
    }

    private func fetchChanges(route: HouseholdCloudRoute, since initialToken: CKServerChangeToken?,
                              householdID: EntityID) async throws
        -> (mutations: [Mutation], token: CKServerChangeToken)
    {
        let database = database(for: route.database)
        var values: [Mutation] = []
        var token = initialToken
        repeat {
            let page = try await database.recordZoneChanges(
                inZoneWith: route.zoneID, since: token,
                desiredKeys: ["payload", "householdID", "createdAt"], resultsLimit: 200
            )
            for result in page.modificationResultsByID.values {
                let record = try result.get().record
                guard record.recordType == "Mutation" else { continue }
                values.append(try Self.decodeInlineMutation(record["payload"] as? Data,
                                                            expectedHouseholdID: householdID))
            }
            token = page.changeToken
            if !page.moreComing { return (values, page.changeToken) }
        } while true
    }

    private func checkpointKey(route: HouseholdCloudRoute) -> String {
        [containerIdentifier, checkpointNamespace, route.database.rawValue, route.householdID.uuidString.lowercased(),
         route.zoneName, route.ownerRecordName].joined(separator: "|")
    }

    private func database(for target: HouseholdCloudDatabase) -> CKDatabase {
        container.database(with: target.cloudKitScope)
    }
}

/// Durable storage for opaque CloudKit zone-change tokens. Keeping this state
/// outside the portable household snapshot prevents device-specific cursors
/// from being exported or synchronized to another device.
public actor CloudMutationCheckpointStore {
    private static let defaultsPrefix = "Romanesco.CloudMutationCheckpoint."
    private let defaults: UserDefaults

    public init(suiteName: String? = nil) {
        defaults = suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    public func token(forKey key: String) throws -> CKServerChangeToken? {
        let currentKey = Self.defaultsPrefix + key
        guard let data = defaults.data(forKey: currentKey) else { return nil }
        do {
            return try NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: data)
        } catch {
            defaults.removeObject(forKey: currentKey)
            return nil
        }
    }

    public func save(_ token: CKServerChangeToken, forKey key: String) throws {
        let data = try NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true)
        defaults.set(data, forKey: Self.defaultsPrefix + key)
    }

    public func removeToken(forKey key: String) throws {
        defaults.removeObject(forKey: Self.defaultsPrefix + key)
    }
}
