import CloudKit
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
        try await productionCoordinator.synchronize(ensuringBootstrap: true)
        let productionMutations = try await production.fetchChanges(householdID: household.id, fullHistory: true).mutations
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

    func testInterruptedBootstrapRetriesAfterRestartAndConcurrentEdit() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("collection.sqlite")
        let source = try LocalRepository(fileURL: file)
        let household = try await source.createHousehold(name: "Interrupted")
        var edited = try await source.saveRecipe(Recipe(householdID: household.id, name: "Old"), expectedRevision: nil)
        _ = try await source.saveRecipe(Recipe(householdID: household.id, name: "Missing"), expectedRevision: nil)
        try await source.acknowledgeMutations(Set(try await source.pendingMutations().map(\.id)))
        let server = IncrementalTestServer([], completed: false)
        let transport = IncrementalTestTransport(server: server, checkpoint: IncrementalTestCheckpoint())
        await transport.interruptUpload(afterSaving: edited.id)
        do {
            try await SyncCoordinator(repository: source, transport: transport).synchronize(ensuringBootstrap: true)
            XCTFail("Interrupted bootstrap must fail")
        } catch DomainError.storage {}
        do {
            try await SyncCoordinator(repository: InMemoryRepository(), transport: transport).synchronize(householdID: household.id)
            XCTFail("An incomplete collection must not be joined")
        } catch DomainError.cloudBootstrapUnavailable {}
        let reopened = try LocalRepository(fileURL: file)
        edited.name = "Updated"
        _ = try await reopened.saveRecipe(edited, expectedRevision: edited.revisionID)
        // Another environment can acknowledge this edit before the original bootstrap resumes.
        try await reopened.acknowledgeMutations(Set(try await reopened.pendingMutations().map(\.id)))
        try await SyncCoordinator(repository: reopened, transport: transport).synchronize(ensuringBootstrap: true)
        let destination = InMemoryRepository()
        try await SyncCoordinator(repository: destination, transport: transport).synchronize(householdID: household.id)
        let names = try await destination.fetchRecipes(query: RecipeQuery()).map(\.name).sorted()
        XCTAssertEqual(names, ["Missing", "Updated"])
    }

    func testSnapshotSettingsUseStableBytesAndKeepTheirWireFormat() throws {
        let settings = ShoppingListSettings(aisleCustomizations: [
            .produce: AisleCustomization(color: .leaf), .bakery: AisleCustomization(color: .clay)
        ])
        let data = try JSONEncoder.storage.encode(settings)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let alternating = try XCTUnwrap(json["aisleCustomizations"] as? [Any])
        XCTAssertEqual(alternating.compactMap { $0 as? String }, [Aisle.bakery.rawValue, Aisle.produce.rawValue])
        XCTAssertEqual(try JSONDecoder.storage.decode(ShoppingListSettings.self, from: data), settings)
        let reversed = ShoppingListSettings(aisleCustomizations: Dictionary(uniqueKeysWithValues: settings.aisleCustomizations.reversed()))
        XCTAssertEqual(try JSONEncoder.storage.encode(reversed), data)
    }

    func testAcknowledgementBelongsToItsFetchedBatch() async throws {
        let source = InMemoryRepository()
        let household = try await source.createHousehold(name: "Cursor")
        let server = IncrementalTestServer(try await source.pendingMutations())
        let checkpoint = IncrementalTestCheckpoint()
        let transport = IncrementalTestTransport(server: server, checkpoint: checkpoint)
        let first = try await transport.fetchChanges(householdID: household.id, fullHistory: false)
        _ = try await source.saveRecipe(Recipe(householdID: household.id, name: "Second"), expectedRevision: nil)
        await server.append(contentsOf: try await source.pendingMutations())
        _ = try await transport.fetchChanges(householdID: household.id, fullHistory: false)
        try await first.acknowledge()
        let replay = try await transport.fetchChanges(householdID: household.id, fullHistory: false)
        XCTAssertEqual(replay.mutations.map(\.entityKind), [.recipe])
    }

    func testWarmConfiguredSyncDoesNotFetchHistoryOrReadJPEGBytes() async throws {
        let source = InMemoryRepository()
        let household = try await source.createHousehold(name: "Warm sync")
        let local = CountingPhotoInventory()
        let hash = try await local.saveJPEG(makeTestJPEG(red: 80))
        _ = try await source.saveRecipe(Recipe(householdID: household.id, name: "Photo",
                                                photos: [PhotoReference(assetHash: hash)]), expectedRevision: nil)
        let server = IncrementalTestServer([], completed: false)
        let transport = IncrementalTestTransport(server: server, checkpoint: IncrementalTestCheckpoint())
        let coordinator = SyncCoordinator(repository: source, transport: transport,
            photos: PhotoAssetSynchronizer(local: local, cloud: InMemoryCloudPhotoAssetTransport()))
        try await coordinator.synchronize(ensuringBootstrap: true)
        let coldReads = await local.reads
        XCTAssertEqual(coldReads, 1)
        try await coordinator.synchronize(ensuringBootstrap: true)
        let sizes = await transport.fetchSizes()
        let historyReads = await transport.fullHistoryFetchCount
        let finalReads = await local.reads
        XCTAssertEqual(sizes.last, 0)
        XCTAssertEqual(historyReads, 0)
        XCTAssertEqual(finalReads, coldReads)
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
            try await coordinator.synchronize(ensuringBootstrap: true)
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

    @MainActor
    func testInterruptedRefreshRetriesWithoutAnotherPushAndHonorsServerDelay() async throws {
        var delays: [TimeInterval] = []
        var attempts = 0
        let result = try await CloudRefreshRetry.run(sleep: { delays.append($0) }) {
            attempts += 1
            switch attempts {
            case 1: throw CKError(.internalError)
            case 2: throw CKError(.requestRateLimited, userInfo: [CKErrorRetryAfterKey: 20])
            default: return true
            }
        }
        XCTAssertTrue(result)
        XCTAssertEqual(attempts, 3)
        XCTAssertEqual(delays, [2, 20])
    }

    @MainActor
    func testLiveRefreshStopsForPermanentErrorsAndBoundsTransientFailures() async {
        for (code, expected) in [(CKError.Code.permissionFailure, 1), (.internalError, 4)] {
            var attempts = 0
            do {
                _ = try await CloudRefreshRetry.run(sleep: { _ in }) {
                    attempts += 1
                    throw CKError(code)
                }
                XCTFail("Expected the final failure to reach the caller")
            } catch {
                XCTAssertEqual((error as? CKError)?.code, code)
            }
            XCTAssertEqual(attempts, expected)
        }
    }

    func testPushRoutingAcceptsContainerChangesAndRestrictsUnscopedNotifications() {
        let container = "iCloud.de.akoller.saffron"
        let legacyID = CloudKitMutationTransport.databaseChangeSubscriptionID(checkpointNamespace: "Production",
                                                                              database: .privateDatabase)
        for (source, type, subscription, expected) in [
            (container as String?, CKNotification.NotificationType.database, nil as String?, true),
            (container, .query, "CDEFileAddedSubscription", true),
            (container, .recordZone, "new-zone-subscription", true),
            (container, .readNotification, nil, false),
            ("iCloud.other", .database, legacyID, false),
            (nil, .database, legacyID, true),
            (nil, .query, "unknown", false)
        ] {
            XCTAssertEqual(CloudKitMutationTransport.recognizesRemoteChange(container: source, expectedContainer: container,
                type: type, subscriptionID: subscription), expected)
        }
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

    var completed: Bool
    init(_ mutations: [Mutation], completed: Bool = true) {
        self.mutations = mutations
        self.completed = completed
    }
    func finishBootstrap() { completed = true }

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
    private var failAfterEntity: EntityID?
    private(set) var fullHistoryFetchCount = 0
    private var observedFetchSizes: [Int] = []
    private var observedFallbackCount = 0

    init(server: IncrementalTestServer, checkpoint: IncrementalTestCheckpoint) {
        self.server = server
        self.checkpoint = checkpoint
    }

    func prepare(householdID: EntityID) async throws {}

    func upload(_ mutations: [Mutation], householdID: EntityID) async throws -> Set<EntityID> {
        if let id = failAfterEntity {
            failAfterEntity = nil
            await server.append(contentsOf: mutations.filter { $0.entityKind == .household || $0.entityID == id })
            throw DomainError.storage("Simulated partial upload")
        }
        await server.append(contentsOf: mutations.filter { $0.householdID == householdID })
        return Set(mutations.filter { $0.householdID == householdID }.map(\.id))
    }

    func interruptUpload(afterSaving id: EntityID) { failAfterEntity = id }
    func bootstrapIsComplete(householdID: EntityID) async -> Bool { await server.completed }
    func completeBootstrap(householdID: EntityID) async { await server.finishBootstrap() }

    func fetchChanges(householdID: EntityID, fullHistory: Bool) async throws -> FetchedMutations {
        if fullHistory {
            fullHistoryFetchCount += 1
            guard await server.completed else { throw DomainError.cloudBootstrapUnavailable }
        }
        let values = await server.values(householdID: householdID)
        var cursor = fullHistory ? 0 : await checkpoint.load(householdID: householdID)
        if cursor > values.count {
            observedFallbackCount += 1
            cursor = 0
        }
        let fetched = Array(values.dropFirst(cursor))
        observedFetchSizes.append(fetched.count)
        return FetchedMutations(fetched) { [checkpoint, next = values.count] in
            await checkpoint.save(next, householdID: householdID)
        }
    }

    func fetchSizes() -> [Int] { observedFetchSizes }
    func fallbackCount() -> Int { observedFallbackCount }
}

private actor CountingPhotoInventory: PhotoAssetStore {
    private let store = InMemoryPhotoAssetStore()
    private(set) var reads = 0
    func saveJPEG(_ data: Data) async throws -> String { try await store.saveJPEG(data) }
    func existingHashes(_ hashes: Set<String>) async -> Set<String> { await store.existingHashes(hashes) }
    func data(for hash: String) async throws -> Data? {
        reads += 1
        return try await store.data(for: hash)
    }
    func removeAll() async throws { try await store.removeAll() }
}
