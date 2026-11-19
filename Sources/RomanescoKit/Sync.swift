import Foundation
@preconcurrency import CloudKit

/// Retry an interrupted live fetch while its caller is still active. A new attempt
/// rechecks the route and resumes replication from the engine's durable state.
@MainActor
public enum CloudRefreshRetry {
    public static func run(_ refresh: () async throws -> Bool) async throws -> Bool {
        try await run(sleep: { try await Task.sleep(for: .seconds($0)) }, refresh: refresh)
    }

    static func run(sleep: (TimeInterval) async throws -> Void,
                    refresh: () async throws -> Bool) async throws -> Bool {
        let delays: [TimeInterval] = [2, 5, 15]
        var retries = 0
        while true {
            try Task.checkCancellation()
            do {
                return try await refresh()
            } catch let error as CKError {
                switch error.code {
                case .internalError, .networkFailure, .networkUnavailable, .serviceUnavailable, .requestRateLimited, .zoneBusy:
                    guard retries < delays.count else { throw error }
                    let serverDelay = (error.userInfo[CKErrorRetryAfterKey] as? NSNumber)?.doubleValue ?? error.retryAfterSeconds ?? 0
                    let delay = max(delays[retries], serverDelay)
                    retries += 1
                    try await sleep(delay)
                default:
                    throw error
                }
            }
        }
    }
}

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

public struct FetchedMutations: Sendable {
    public let mutations: [Mutation]
    /// Captures the cursor for exactly this batch. A fetch used for preview never commits it.
    public let acknowledge: @Sendable () async throws -> Void

    public init(_ mutations: [Mutation], acknowledge: @escaping @Sendable () async throws -> Void = {}) {
        self.mutations = mutations
        self.acknowledge = acknowledge
    }
}

public protocol MutationTransport: Sendable {
    func prepare(householdID: EntityID) async throws
    func upload(_ mutations: [Mutation], householdID: EntityID) async throws -> Set<EntityID>
    func fetchChanges(householdID: EntityID, fullHistory: Bool) async throws -> FetchedMutations
    func bootstrapIsComplete(householdID: EntityID) async throws -> Bool
    func completeBootstrap(householdID: EntityID) async throws
}

public actor InMemoryMutationTransport: MutationTransport {
    private var mutations: [EntityID: [EntityID: Mutation]] = [:]
    private var completedBootstraps: Set<EntityID> = []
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
    public func fetchChanges(householdID: EntityID, fullHistory: Bool) async throws -> FetchedMutations {
        FetchedMutations(try await fetch(householdID: householdID))
    }
    public func bootstrapIsComplete(householdID: EntityID) -> Bool { completedBootstraps.contains(householdID) }
    public func completeBootstrap(householdID: EntityID) { completedBootstraps.insert(householdID) }

}

public actor SyncCoordinator {
    private let repository: any RecipeRepository
    private let photos: PhotoAssetSynchronizer?
    private let transport: any MutationTransport
    private var active = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    private func acquire() async {
        if active {
            await withCheckedContinuation { waiters.append($0) }
        } else {
            active = true
        }
    }

    private func release() {
        if waiters.isEmpty { active = false }
        else { waiters.removeFirst().resume() }
    }

    public init(repository: any RecipeRepository, transport: any MutationTransport, photos: PhotoAssetSynchronizer? = nil) {
        self.repository = repository
        self.transport = transport
        self.photos = photos
    }

    private func bootstrapIfNeeded(householdID: EntityID) async throws {
        guard try await !transport.bootstrapIsComplete(householdID: householdID) else { return }
        let snapshot = try await repository.bootstrapMutations()
        try await stagePhotos(for: snapshot, householdID: householdID)
        let accepted = try await transport.upload(snapshot, householdID: householdID)
        guard accepted == Set(snapshot.map(\.id)) else {
            throw DomainError.storage("CloudKit accepted only part of the collection bootstrap.")
        }
        try await transport.completeBootstrap(householdID: householdID)
    }

    public func synchronize(ensuringBootstrap: Bool = false) async throws {
        await acquire()
        defer { release() }
        try Task.checkCancellation()
        try await synchronizeCurrentHousehold(ensuringBootstrap: ensuringBootstrap)
    }

    private func synchronizeCurrentHousehold(ensuringBootstrap: Bool = false) async throws {
        guard let household = try await repository.currentHousehold() else { return }
        try await transport.prepare(householdID: household.id)
        if ensuringBootstrap { try await bootstrapIfNeeded(householdID: household.id) }
        let pending = try await repository.pendingMutations()
        try await stagePhotos(for: pending, householdID: household.id)
        let accepted = try await transport.upload(pending, householdID: household.id)
        let fetched = try await transport.fetchChanges(householdID: household.id, fullHistory: false)
        if !fetched.mutations.isEmpty { try await repository.applyRemoteMutations(fetched.mutations) }
        if !accepted.isEmpty { try await repository.acknowledgeMutations(accepted) }
        if let photos {
            let hashes = try await repository.fetchPhotoHashes(householdID: household.id)
            try await verify(photos.downloadMissing(hashes: hashes, householdID: household.id))
        }
        try await fetched.acknowledge()
    }

    private func stagePhotos(for mutations: [Mutation], householdID: EntityID) async throws {
        guard let photos else { return }
        let recipes = try mutations.filter { $0.entityKind == .recipe }.map {
            try JSONDecoder.storage.decode(Recipe.self, from: $0.payload)
        }
        let hashes = PhotoAssetSynchronizer.referencedHashes(in: recipes, householdID: householdID)
        try await verify(photos.synchronize(hashes: hashes, householdID: householdID))
    }

    private func verify(_ report: PhotoAssetSyncReport) throws {
        guard report.missingHashes.isEmpty else { throw MissingCloudPhotosError(count: report.missingHashes.count) }
    }

    /// Bootstraps a newly accepted shared household before the local store has a
    /// Household value. The owner's household mutation establishes local scope;
    /// normal bidirectional synchronization can then continue.
    public func synchronize(householdID: EntityID) async throws {
        await acquire()
        defer { release() }
        try await transport.prepare(householdID: householdID)
        let fetched = try await transport.fetchChanges(householdID: householdID, fullHistory: true)
        if !fetched.mutations.isEmpty { try await repository.applyRemoteMutations(fetched.mutations) }
        guard try await repository.currentHousehold()?.id == householdID else {
            throw DomainError.cloudBootstrapUnavailable
        }
        try await fetched.acknowledge()
        try await synchronizeCurrentHousehold()
    }
}

/// CloudKit transport for the shared household zone. The app target must supply a real
/// container identifier and iCloud entitlements before physical-device validation.
public actor CloudKitMutationTransport: MutationTransport {
    public static let databaseChangeSubscriptionPrefix = "romanesco-database-changes-v1"
    public static let maximumInlineMutationBytes = 750_000
    private static let uploadBatchSize = 200
    private let container: CKContainer
    private let containerIdentifier: String
    private let checkpointNamespace: String
    private let routes: any HouseholdCloudRouteProvider
    private let directory: CloudCollectionDirectory
    private let checkpointStore: CloudMutationCheckpointStore
    private static let bootstrapRecordName = "romanesco-bootstrap-complete-v1"

    public init(containerIdentifier: String, routes: any HouseholdCloudRouteProvider,
                checkpointStore: CloudMutationCheckpointStore = CloudMutationCheckpointStore(),
                checkpointNamespace: String = "default") {
        container = CKContainer(identifier: containerIdentifier)
        self.containerIdentifier = containerIdentifier
        self.checkpointNamespace = checkpointNamespace
        self.routes = routes
        self.checkpointStore = checkpointStore
        directory = CloudCollectionDirectory(database: container.privateCloudDatabase, environment: checkpointNamespace)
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

    public nonisolated static func recognizesRemoteChange(container: String?, expectedContainer: String,
                                                         type: CKNotification.NotificationType,
                                                         subscriptionID: String?) -> Bool {
        // A push only schedules a fetch on the persisted route. Both Ensembles and
        // Romanesco subscriptions can announce a change in this container.
        if let container {
            guard container == expectedContainer else { return false }
            return type == .database || type == .recordZone || type == .query
        }
        return isDatabaseChangeSubscriptionID(subscriptionID)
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
        try await Self.ensureDatabaseChangeSubscription(in: database(for: target), namespace: checkpointNamespace, target: target)
    }

    static func ensureDatabaseChangeSubscription(in database: CKDatabase, namespace: String,
                                                 target: HouseholdCloudDatabase) async throws {
        let subscriptionID = Self.databaseChangeSubscriptionID(
            checkpointNamespace: namespace,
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

    private func bootstrapIsComplete(route: HouseholdCloudRoute) async throws -> Bool {
        let id = CKRecord.ID(recordName: Self.bootstrapRecordName, zoneID: route.zoneID)
        do {
            let record = try await database(for: route.database).record(for: id)
            guard record.recordType == "Mutation",
                  record["householdID"] as? String == route.householdID.uuidString else {
                throw DomainError.storage("Invalid collection bootstrap marker.")
            }
            return true
        } catch let error as CKError where error.code == .unknownItem { return false }
    }

    public func bootstrapIsComplete(householdID: EntityID) async throws -> Bool {
        let route = try await routes.route(for: householdID)
        let complete = try await bootstrapIsComplete(route: route)
        if !complete && route.role != .owner { throw DomainError.cloudBootstrapUnavailable }
        return complete
    }

    public func completeBootstrap(householdID: EntityID) async throws {
        let route = try await routes.route(for: householdID)
        guard route.role == .owner else { throw DomainError.accessDenied }
        let id = CKRecord.ID(recordName: Self.bootstrapRecordName, zoneID: route.zoneID)
        let record = CKRecord(recordType: "Mutation", recordID: id)
        record["householdID"] = householdID.uuidString as CKRecordValue
        do { _ = try await database(for: route.database).save(record) }
        catch let error as CKError where error.code == .serverRecordChanged {
            guard try await bootstrapIsComplete(route: route) else { throw error }
        }
    }

    public func fetchChanges(householdID: EntityID, fullHistory: Bool) async throws -> FetchedMutations {
        let route = try await routes.route(for: householdID)
        if fullHistory {
            guard try await bootstrapIsComplete(route: route) else { throw DomainError.cloudBootstrapUnavailable }
        }
        let key = checkpointKey(route: route)
        let token = fullHistory ? nil : try await checkpointStore.token(forKey: key)
        let result: (mutations: [Mutation], token: CKServerChangeToken)
        do {
            result = try await fetchChanges(route: route, since: token, householdID: householdID)
        } catch let error as CKError where error.code == .changeTokenExpired && token != nil {
            result = try await fetchChanges(route: route, since: nil, householdID: householdID)
        }
        return FetchedMutations(result.mutations) { [checkpointStore, token = result.token] in
            try await checkpointStore.save(token, forKey: key)
        }
    }

    public func discoverBootstrapCollections() async throws -> [CloudCollectionCandidate] {
        var collections: [CloudCollectionCandidate] = []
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
                    guard try await bootstrapIsComplete(route: route) else { continue }
                    let result = try await fetchChanges(route: route, since: nil, householdID: householdID)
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
                } catch let error as CKError where error.code == .unknownItem {
                    continue
                }
            }
        }
        return collections.sorted {
            ($0.lastMutationAt ?? .distantPast) > ($1.lastMutationAt ?? .distantPast)
        }
    }

    public func activeCollection() async throws -> CloudCollectionCandidate? {
        try await directory.activeCollection()
    }

    public func publishActiveCollection(
        route: HouseholdCloudRoute,
        name: String,
        replacing expectedHouseholdID: EntityID? = nil
    ) async throws {
        try await directory.publishActiveCollection(route: route, name: name, replacing: expectedHouseholdID)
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
                guard record.recordType == "Mutation", record.recordID.recordName != Self.bootstrapRecordName else { continue }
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


}
