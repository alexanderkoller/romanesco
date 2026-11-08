import Foundation
@preconcurrency import CloudKit

public protocol MutationTransport: Sendable {
    func prepare(householdID: EntityID) async throws
    func upload(_ mutations: [Mutation], householdID: EntityID) async throws -> Set<EntityID>
    func fetch(householdID: EntityID) async throws -> [Mutation]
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

    public func synchronize() async throws {
        guard let household = try await repository.currentHousehold() else { return }
        try await transport.prepare(householdID: household.id)
        let pending = try await repository.pendingMutations()
        let accepted = try await transport.upload(pending, householdID: household.id)
        try await repository.acknowledgeMutations(accepted)
        try await repository.applyRemoteMutations(transport.fetch(householdID: household.id))
    }

    /// Bootstraps a newly accepted shared household before the local store has a
    /// Household value. The owner's household mutation establishes local scope;
    /// normal bidirectional synchronization can then continue.
    public func synchronize(householdID: EntityID) async throws {
        try await transport.prepare(householdID: householdID)
        try await repository.applyRemoteMutations(transport.fetch(householdID: householdID))
        guard try await repository.currentHousehold()?.id == householdID else {
            throw DomainError.storage("The shared household has no bootstrap record.")
        }
        try await synchronize()
    }
}

/// CloudKit transport for the shared household zone. The app target must supply a real
/// container identifier and iCloud entitlements before physical-device validation.
public actor CloudKitMutationTransport: MutationTransport {
    public static let maximumInlineMutationBytes = 750_000
    private let container: CKContainer
    private let routes: any HouseholdCloudRouteProvider

    public init(containerIdentifier: String, routes: any HouseholdCloudRouteProvider) {
        container = CKContainer(identifier: containerIdentifier)
        self.routes = routes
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

    public func prepare(householdID: EntityID) async throws {
        let route = try await routes.route(for: householdID)
        if route.role == .owner {
            let zone = CKRecordZone(zoneID: route.zoneID)
            _ = try await database(for: route.database).modifyRecordZones(saving: [zone], deleting: [])
        }
    }

    public func upload(_ mutations: [Mutation], householdID: EntityID) async throws -> Set<EntityID> {
        let route = try await routes.route(for: householdID)
        let database = database(for: route.database)
        var accepted: Set<EntityID> = []
        for mutation in mutations where mutation.householdID == householdID {
            let encoded = try Self.encodedInlineMutation(mutation)
            let recordID = CKRecord.ID(recordName: mutation.id.uuidString.lowercased(), zoneID: route.zoneID)
            let record = CKRecord(recordType: "Mutation", recordID: recordID)
            record["householdID"] = householdID.uuidString as CKRecordValue
            record["createdAt"] = mutation.createdAt as CKRecordValue
            record["payload"] = encoded as CKRecordValue
            do { _ = try await database.save(record); accepted.insert(mutation.id) }
            catch let error as CKError where error.code == .serverRecordChanged {
                if let server = error.serverRecord,
                   let data = server["payload"] as? Data,
                   data == (record["payload"] as? Data) { accepted.insert(mutation.id) }
                else { throw DomainError.storage("Cloud record identity collision.") }
            }
        }
        return accepted
    }

    public func fetch(householdID: EntityID) async throws -> [Mutation] {
        let route = try await routes.route(for: householdID)
        let database = database(for: route.database)
        let query = CKQuery(recordType: "Mutation", predicate: NSPredicate(value: true))
        var values: [Mutation] = []
        var cursor: CKQueryOperation.Cursor?
        repeat {
            let page: (matchResults: [(CKRecord.ID, Result<CKRecord, any Error>)], queryCursor: CKQueryOperation.Cursor?)
            if let cursor { page = try await database.records(continuingMatchFrom: cursor, resultsLimit: 200) }
            else { page = try await database.records(matching: query, inZoneWith: route.zoneID, resultsLimit: 200) }
            for (_, result) in page.matchResults {
                let record = try result.get()
                values.append(try Self.decodeInlineMutation(record["payload"] as? Data,
                                                            expectedHouseholdID: householdID))
            }
            cursor = page.queryCursor
        } while cursor != nil
        return values
    }

    private func database(for target: HouseholdCloudDatabase) -> CKDatabase {
        container.database(with: target.cloudKitScope)
    }
}
