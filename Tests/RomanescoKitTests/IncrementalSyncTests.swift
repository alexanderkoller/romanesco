import XCTest
@testable import RomanescoKit

final class IncrementalSyncTests: XCTestCase {
    func testNewCloudEnvironmentBootstrapsCompleteStateAfterAnotherEnvironmentAcknowledgedOutbox() async throws {
        let source = InMemoryRepository()
        let household = try await source.createHousehold(name: "Production source")
        let photoHash = String(repeating: "a", count: 64)
        let archivalJSON = Data(#"{"legacy":"must stay local"}"#.utf8)
        _ = try await source.saveRecipe(
            Recipe(
                householdID: household.id,
                name: "Already acknowledged recipe",
                photos: [PhotoReference(assetHash: photoHash, caption: "Finished dish", role: .primary)],
                originalJSON: archivalJSON
            ),
            expectedRevision: nil
        )

        let development = InMemoryMutationTransport()
        try await SyncCoordinator(repository: source, transport: development).synchronize()
        let pendingAfterDevelopment = try await source.pendingMutations()
        XCTAssertTrue(pendingAfterDevelopment.isEmpty)

        let production = InMemoryMutationTransport()
        let productionCoordinator = SyncCoordinator(repository: source, transport: production)
        try await productionCoordinator.ensureRemoteBootstrap()
        let productionMutations = try await production.fetchAll(householdID: household.id)
        let recipeMutation = try XCTUnwrap(
            productionMutations.first { $0.entityKind == .recipe }
        )
        let synchronizedRecipe = try JSONDecoder.storage.decode(Recipe.self, from: recipeMutation.payload)
        XCTAssertEqual(synchronizedRecipe.photos.first?.caption, "Finished dish")
        XCTAssertNil(synchronizedRecipe.originalJSON)

        let destination = InMemoryRepository()
        try await SyncCoordinator(repository: destination, transport: production)
            .synchronize(householdID: household.id)
        let restoredHousehold = try await destination.currentHousehold()
        let restoredRecipes = try await destination.fetchRecipes(query: RecipeQuery())
        XCTAssertEqual(restoredHousehold?.id, household.id)
        XCTAssertEqual(restoredRecipes.map(\.name), ["Already acknowledged recipe"])
        XCTAssertEqual(restoredRecipes.first?.photos.map(\.assetHash), [photoHash])
    }

    func testCloudEnvironmentBootstrapRejectsMalformedPhotoReferenceWithoutNeedingPhotoBytes() async throws {
        let source = InMemoryRepository()
        let household = try await source.createHousehold(name: "Invalid source")
        _ = try await source.saveRecipe(
            Recipe(
                householdID: household.id,
                name: "Bad photo reference",
                photos: [PhotoReference(assetHash: "not-a-sha256")]
            ),
            expectedRevision: nil
        )
        let coordinator = SyncCoordinator(repository: source, transport: InMemoryMutationTransport())
        do {
            try await coordinator.ensureRemoteBootstrap()
            XCTFail("Malformed photo references must not be published")
        } catch let error as DomainError {
            guard case .validation = error else {
                return XCTFail("Expected validation error, got \(error)")
            }
        }
    }
    func testCloudKitHouseholdZoneNameParsingRejectsUnrelatedAndMalformedZones() {
        let householdID = EntityID()
        XCTAssertEqual(
            CloudKitMutationTransport.householdID(fromZoneName: "household-\(householdID.uuidString.lowercased())"),
            householdID
        )
        XCTAssertNil(CloudKitMutationTransport.householdID(fromZoneName: "_defaultZone"))
        XCTAssertNil(CloudKitMutationTransport.householdID(fromZoneName: "household-not-a-uuid"))
    }

    func testCloudKitDatabaseChangeSubscriptionIDsSeparateEnvironmentAndDatabase() {
        let privateID = CloudKitMutationTransport.databaseChangeSubscriptionID(
            checkpointNamespace: "Production Candidate",
            database: .privateDatabase
        )
        let sharedID = CloudKitMutationTransport.databaseChangeSubscriptionID(
            checkpointNamespace: "Production Candidate",
            database: .sharedDatabase
        )

        XCTAssertEqual(
            privateID,
            "romanesco-database-changes-v1-production-candidate-privateDatabase"
        )
        XCTAssertNotEqual(privateID, sharedID)
        XCTAssertTrue(CloudKitMutationTransport.isDatabaseChangeSubscriptionID(privateID))
        XCTAssertTrue(CloudKitMutationTransport.isDatabaseChangeSubscriptionID(sharedID))
        XCTAssertFalse(CloudKitMutationTransport.isDatabaseChangeSubscriptionID(nil))
        XCTAssertFalse(CloudKitMutationTransport.isDatabaseChangeSubscriptionID(
            "romanesco-database-changes-v10-production-privateDatabase"
        ))
    }

    func testCheckpointResumesAcrossRepositoryAndTransportRestart() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RomanescoIncrementalSync-\(UUID().uuidString)", isDirectory: true)
        let file = directory.appendingPathComponent("store.json")
        defer { try? FileManager.default.removeItem(at: directory) }

        let source = InMemoryRepository()
        let household = try await source.createHousehold(name: "Incremental")
        let server = IncrementalTestServer(try await source.pendingMutations())
        let checkpoint = IncrementalTestCheckpoint()

        let firstRepository = try LocalRepository(fileURL: file)
        let firstTransport = IncrementalTestTransport(server: server, checkpoint: checkpoint)
        try await SyncCoordinator(repository: firstRepository, transport: firstTransport)
            .synchronize(householdID: household.id)
        let firstFetchSizes = await firstTransport.fetchSizes()
        XCTAssertEqual(firstFetchSizes, [1, 0],
                       "Bootstrap consumes history once; the immediately chained normal sync must be empty")

        let reopenedRepository = try LocalRepository(fileURL: file)
        let restartedTransport = IncrementalTestTransport(server: server, checkpoint: checkpoint)
        try await SyncCoordinator(repository: reopenedRepository, transport: restartedTransport).synchronize()
        let restartFetchSizes = await restartedTransport.fetchSizes()
        XCTAssertEqual(restartFetchSizes, [0],
                       "A restarted transport must resume the acknowledged checkpoint")

        _ = try await source.saveRecipe(Recipe(householdID: household.id, name: "Only new mutation"),
                                        expectedRevision: nil)
        await server.append(contentsOf: try await source.pendingMutations())
        try await SyncCoordinator(repository: reopenedRepository, transport: restartedTransport).synchronize()
        try await SyncCoordinator(repository: reopenedRepository, transport: restartedTransport).synchronize()
        let finalFetchSizes = await restartedTransport.fetchSizes()
        let recipeNames = try await reopenedRepository.fetchRecipes(query: RecipeQuery()).map(\.name)
        XCTAssertEqual(finalFetchSizes, [0, 1, 0])
        XCTAssertEqual(recipeNames, ["Only new mutation"])
    }

    func testExpiredCheckpointFallsBackToHistoryAndStillConverges() async throws {
        let source = InMemoryRepository()
        let household = try await source.createHousehold(name: "Fallback")
        _ = try await source.saveRecipe(Recipe(householdID: household.id, name: "Recovered"),
                                        expectedRevision: nil)
        let server = IncrementalTestServer(try await source.pendingMutations())
        let checkpoint = IncrementalTestCheckpoint()
        await checkpoint.save(10_000, householdID: household.id)
        let transport = IncrementalTestTransport(server: server, checkpoint: checkpoint)
        let target = InMemoryRepository()
        try await target.applyRemoteMutations(try await source.pendingMutations())

        try await SyncCoordinator(repository: target, transport: transport).synchronize()

        let fallbackCount = await transport.fallbackCount()
        let recipeNames = try await target.fetchRecipes(query: RecipeQuery()).map(\.name)
        let savedCursor = await checkpoint.load(householdID: household.id)
        XCTAssertEqual(fallbackCount, 1)
        XCTAssertEqual(recipeNames, ["Recovered"])
        XCTAssertEqual(savedCursor, 2)
    }

    func testBootstrapIgnoresAnIncrementalCheckpointFromAFormerLocalStore() async throws {
        let source = InMemoryRepository()
        let household = try await source.createHousehold(name: "Recovered from history")
        let server = IncrementalTestServer(try await source.pendingMutations())
        let checkpoint = IncrementalTestCheckpoint()
        await checkpoint.save(1, householdID: household.id)
        let target = InMemoryRepository()

        try await SyncCoordinator(
            repository: target,
            transport: IncrementalTestTransport(server: server, checkpoint: checkpoint)
        ).synchronize(householdID: household.id)

        let recovered = try await target.currentHousehold()
        XCTAssertEqual(recovered?.id, household.id)
        XCTAssertEqual(recovered?.name, "Recovered from history")
    }

    func testFailedRepositoryApplyDoesNotAdvanceCheckpoint() async throws {
        let target = InMemoryRepository()
        let household = try await target.createHousehold(name: "Apply failure")
        let corrupt = Mutation(
            id: UUID(), householdID: household.id, entityKind: .recipe, entityID: UUID(),
            fieldGroup: "content", payload: Data("not-json".utf8), logicalCounter: 10,
            deviceID: UUID(), createdAt: .now, schemaVersion: 1
        )
        let server = IncrementalTestServer([corrupt])
        let checkpoint = IncrementalTestCheckpoint()
        let transport = IncrementalTestTransport(server: server, checkpoint: checkpoint)

        do {
            try await SyncCoordinator(repository: target, transport: transport).synchronize()
            XCTFail("A corrupt fetched mutation must fail before checkpoint acknowledgement")
        } catch {
            let savedCursor = await checkpoint.load(householdID: household.id)
            XCTAssertEqual(savedCursor, 0)
        }
    }

    func testEmptyBootstrapReportsUnavailableCloudCollectionWithoutAdvancingCheckpoint() async throws {
        let householdID = EntityID()
        let checkpoint = IncrementalTestCheckpoint()
        let transport = IncrementalTestTransport(
            server: IncrementalTestServer([]),
            checkpoint: checkpoint
        )

        do {
            try await SyncCoordinator(repository: InMemoryRepository(), transport: transport)
                .synchronize(householdID: householdID)
            XCTFail("An empty cloud zone must not be reported as a successful bootstrap")
        } catch {
            XCTAssertEqual(error as? DomainError, .cloudBootstrapUnavailable)
        }

        let savedCursor = await checkpoint.load(householdID: householdID)
        XCTAssertEqual(savedCursor, 0, "A failed bootstrap must remain retryable")
    }
}

private actor IncrementalTestServer {
    private var mutations: [Mutation]

    init(_ mutations: [Mutation]) { self.mutations = mutations }

    func append(contentsOf values: [Mutation]) {
        let existing = Set(mutations.map(\.id))
        mutations.append(contentsOf: values.filter { !existing.contains($0.id) })
    }

    func values(householdID: EntityID) -> [Mutation] {
        mutations.filter { $0.householdID == householdID }
    }
}

private actor IncrementalTestCheckpoint {
    private var cursors: [EntityID: Int] = [:]

    func load(householdID: EntityID) -> Int { cursors[householdID, default: 0] }
    func save(_ cursor: Int, householdID: EntityID) { cursors[householdID] = cursor }
}

private actor IncrementalTestTransport: MutationTransport {
    private let server: IncrementalTestServer
    private let checkpoint: IncrementalTestCheckpoint
    private var pendingCursors: [EntityID: Int] = [:]
    private var observedFetchSizes: [Int] = []
    private var observedFallbackCount = 0

    init(server: IncrementalTestServer, checkpoint: IncrementalTestCheckpoint) {
        self.server = server
        self.checkpoint = checkpoint
    }

    func prepare(householdID: EntityID) async throws {}

    func upload(_ mutations: [Mutation], householdID: EntityID) async throws -> Set<EntityID> {
        await server.append(contentsOf: mutations.filter { $0.householdID == householdID })
        return Set(mutations.filter { $0.householdID == householdID }.map(\.id))
    }

    func fetch(householdID: EntityID) async throws -> [Mutation] {
        let values = await server.values(householdID: householdID)
        var cursor = await checkpoint.load(householdID: householdID)
        if cursor > values.count {
            observedFallbackCount += 1
            cursor = 0
        }
        let fetched = Array(values.dropFirst(cursor))
        pendingCursors[householdID] = values.count
        observedFetchSizes.append(fetched.count)
        return fetched
    }

    func fetchAll(householdID: EntityID) async throws -> [Mutation] {
        let values = await server.values(householdID: householdID)
        pendingCursors[householdID] = values.count
        observedFetchSizes.append(values.count)
        return values
    }

    func acknowledgeFetchedChanges(householdID: EntityID) async throws {
        guard let cursor = pendingCursors.removeValue(forKey: householdID) else { return }
        await checkpoint.save(cursor, householdID: householdID)
    }

    func fetchSizes() -> [Int] { observedFetchSizes }
    func fallbackCount() -> Int { observedFallbackCount }
}
