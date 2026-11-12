import XCTest
@testable import RomanescoKit

final class IncrementalSyncTests: XCTestCase {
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

        try await SyncCoordinator(repository: target, transport: transport)
            .synchronize(householdID: household.id)

        let fallbackCount = await transport.fallbackCount()
        let recipeNames = try await target.fetchRecipes(query: RecipeQuery()).map(\.name)
        let savedCursor = await checkpoint.load(householdID: household.id)
        XCTAssertEqual(fallbackCount, 1)
        XCTAssertEqual(recipeNames, ["Recovered"])
        XCTAssertEqual(savedCursor, 2)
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

    func acknowledgeFetchedChanges(householdID: EntityID) async throws {
        guard let cursor = pendingCursors.removeValue(forKey: householdID) else { return }
        await checkpoint.save(cursor, householdID: householdID)
    }

    func fetchSizes() -> [Int] { observedFetchSizes }
    func fallbackCount() -> Int { observedFallbackCount }
}
