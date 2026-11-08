import Foundation
import XCTest
@testable import SaffronKit

final class PersistenceSyncAdversarialTests: XCTestCase {
    private let householdID = UUID(uuidString: "00000000-0000-0000-0000-000000000101")!
    private let listID = UUID(uuidString: "00000000-0000-0000-0000-000000000102")!
    private let entityID = UUID(uuidString: "00000000-0000-0000-0000-000000000103")!
    private let deviceA = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!
    private let deviceB = UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!

    func testCorruptPersistentSnapshotIsRejected() throws {
        let directory = temporaryDirectory()
        let file = directory.appendingPathComponent("store.json")
        try Data("not-json".utf8).write(to: file)
        XCTAssertThrowsError(try LocalRepository(fileURL: file))
    }

    func testFailedAtomicWriteDoesNotPublishCandidateStateOrOutbox() async throws {
        let directory = temporaryDirectory()
        let file = directory.appendingPathComponent("store.json")
        let repository = try LocalRepository(fileURL: file)
        let household = try await repository.createHousehold(name: "Atomic")
        let initialMutationIDs = Set(try await repository.pendingMutations().map(\.id))
        try FileManager.default.removeItem(at: directory)

        do {
            _ = try await repository.saveRecipe(Recipe(householdID: household.id, name: "Must fail"), expectedRevision: nil)
            XCTFail("Writing into a removed parent directory should fail")
        } catch { }

        let recipes = try await repository.fetchRecipes(query: RecipeQuery())
        let mutationIDs = Set(try await repository.pendingMutations().map(\.id))
        XCTAssertTrue(recipes.isEmpty)
        XCTAssertEqual(mutationIDs, initialMutationIDs)
    }

    func testStaleRecipeUpdateDoesNotChangeRecipeHistoryOrOutbox() async throws {
        let repository = InMemoryRepository()
        let household = try await repository.createHousehold(name: "Conflicts")
        let saved = try await repository.saveRecipe(Recipe(householdID: household.id, name: "Original"), expectedRevision: nil)
        let beforeMutationCount = try await repository.pendingMutations().count
        let beforeHistoryCount = try await repository.recipeRevisions(id: saved.id).count
        var stale = saved
        stale.name = "Stale"

        do {
            _ = try await repository.saveRecipe(stale, expectedRevision: UUID())
            XCTFail("A stale revision must be rejected")
        } catch let error as DomainError {
            XCTAssertEqual(error, .conflict)
        }

        let current = try await repository.recipe(id: saved.id)
        let afterMutationCount = try await repository.pendingMutations().count
        let afterHistoryCount = try await repository.recipeRevisions(id: saved.id).count
        XCTAssertEqual(current?.name, "Original")
        XCTAssertEqual(afterMutationCount, beforeMutationCount)
        XCTAssertEqual(afterHistoryCount, beforeHistoryCount)
    }

    func testAcknowledgingSubsetOfOutboxPersistsOnlyUnacknowledgedMutations() async throws {
        let directory = temporaryDirectory()
        let file = directory.appendingPathComponent("store.json")
        let repository = try LocalRepository(fileURL: file)
        let household = try await repository.createHousehold(name: "Outbox")
        _ = try await repository.saveRecipe(Recipe(householdID: household.id, name: "One"), expectedRevision: nil)
        _ = try await repository.addManualShoppingItem("Milk")
        let before = try await repository.pendingMutations()
        XCTAssertEqual(before.count, 3)

        try await repository.acknowledgeMutations([before[1].id, UUID()])
        let reopened = try LocalRepository(fileURL: file)
        let after = try await reopened.pendingMutations()
        XCTAssertEqual(Set(after.map(\.id)), [before[0].id, before[2].id])
    }

    func testHouseholdIsolationRejectsLocalForeignWritesAndIgnoresRemoteForeignMutations() async throws {
        let repository = InMemoryRepository()
        let local = try await repository.createHousehold(name: "Local")
        let foreignID = UUID()
        do {
            _ = try await repository.saveRecipe(Recipe(householdID: foreignID, name: "Foreign"), expectedRevision: nil)
            XCTFail("Foreign local writes must be rejected")
        } catch let error as DomainError {
            XCTAssertEqual(error, .accessDenied)
        }

        let foreignRecipe = Recipe(id: entityID, householdID: foreignID, name: "Remote foreign")
        let mutation = try makeMutation(value: foreignRecipe, householdID: foreignID, kind: .recipe,
                                        entityID: entityID, field: "content", counter: 99, deviceID: deviceB)
        try await repository.applyRemoteMutations([mutation])
        let ignoredRecipe = try await repository.recipe(id: entityID)
        let currentHousehold = try await repository.currentHousehold()
        XCTAssertNil(ignoredRecipe)
        XCTAssertEqual(currentHousehold?.id, local.id)
    }

    func testEqualCounterTieBreakConvergesIndependentOfDeliveryOrder() async throws {
        let household = Household(id: householdID, name: "Tie", defaultListID: listID)
        let first = InMemoryRepository(seed: state(household: household, deviceID: UUID()))
        let second = InMemoryRepository(seed: state(household: household, deviceID: UUID()))
        let valueA = Recipe(id: entityID, householdID: householdID, name: "Device A")
        let valueB = Recipe(id: entityID, householdID: householdID, name: "Device B")
        let mutationA = try makeMutation(value: valueA, kind: .recipe, entityID: entityID,
                                         field: "content", counter: 7, deviceID: deviceA,
                                         mutationID: UUID(uuidString: "00000000-0000-0000-0000-000000000011")!)
        let mutationB = try makeMutation(value: valueB, kind: .recipe, entityID: entityID,
                                         field: "content", counter: 7, deviceID: deviceB,
                                         mutationID: UUID(uuidString: "00000000-0000-0000-0000-000000000012")!)

        try await first.applyRemoteMutations([mutationB, mutationA, mutationB])
        try await second.applyRemoteMutations([mutationA, mutationB, mutationA])
        let firstWinner = try await first.recipe(id: entityID)
        let secondWinner = try await second.recipe(id: entityID)
        XCTAssertEqual(firstWinner?.name, "Device B")
        XCTAssertEqual(secondWinner?.name, "Device B")
    }

    func testRemoteMutationsForEveryFeatureConvergeAndRetriesAreIdempotent() async throws {
        let transport = InMemoryMutationTransport()
        let source = InMemoryRepository()
        let household = try await source.createHousehold(name: "All entities")
        let target = InMemoryRepository()
        _ = try await transport.upload(try await source.pendingMutations(), householdID: household.id)
        try await target.applyRemoteMutations(try await transport.fetch(householdID: household.id))
        try await source.acknowledgeMutations(Set(try await source.pendingMutations().map(\.id)))

        let category = try await source.saveCategory(RecipeCategory(householdID: household.id, name: "Dinner"))
        let recipe = try await source.saveRecipe(Recipe(householdID: household.id, name: "Soup", categoryIDs: [category.id]), expectedRevision: nil)
        _ = try await source.addManualShoppingItem("Salt")
        let date = try LocalDate(year: 2028, month: 2, day: 29)
        _ = try await source.saveMeal(MealEntry(householdID: household.id, date: date, recipeID: recipe.id,
                                                recipeTitleSnapshot: recipe.name), expectedRevision: nil)
        let pending = try await source.pendingMutations()
        _ = try await transport.upload(pending, householdID: household.id)
        let fetched = try await transport.fetch(householdID: household.id)
        try await target.applyRemoteMutations(Array(fetched.reversed()) + fetched)
        try await target.applyRemoteMutations(fetched.shuffled())

        let categories = try await target.fetchCategories()
        let recipes = try await target.fetchRecipes(query: RecipeQuery())
        let items = try await target.fetchShoppingItems()
        let meals = try await target.fetchMeals(from: date, through: date)
        XCTAssertEqual(categories.map(\.name), ["Dinner"])
        XCTAssertEqual(recipes.map(\.name), ["Soup"])
        XCTAssertEqual(items.map(\.displayText), ["Salt"])
        XCTAssertEqual(meals.map(\.recipeTitleSnapshot), ["Soup"])
    }

    func testSyncCoordinatorUploadsAcknowledgesAndDownloadsAcrossTwoDevices() async throws {
        let transport = InMemoryMutationTransport()
        let first = InMemoryRepository()
        let household = try await first.createHousehold(name: "Coordinated")
        let firstCoordinator = SyncCoordinator(repository: first, transport: transport)
        try await firstCoordinator.synchronize()
        let firstPendingAfterUpload = try await first.pendingMutations()
        XCTAssertTrue(firstPendingAfterUpload.isEmpty)

        let second = InMemoryRepository()
        try await second.applyRemoteMutations(try await transport.fetch(householdID: household.id))
        let secondCoordinator = SyncCoordinator(repository: second, transport: transport)
        _ = try await first.saveRecipe(Recipe(householdID: household.id, name: "From first"), expectedRevision: nil)
        try await firstCoordinator.synchronize()
        try await secondCoordinator.synchronize()
        let secondRecipes = try await second.fetchRecipes(query: RecipeQuery())
        XCTAssertEqual(secondRecipes.map(\.name), ["From first"])

        _ = try await second.addManualShoppingItem("From second")
        try await secondCoordinator.synchronize()
        try await firstCoordinator.synchronize()
        let firstItems = try await first.fetchShoppingItems()
        let secondPendingAfterUpload = try await second.pendingMutations()
        XCTAssertEqual(firstItems.map(\.displayText), ["From second"])
        XCTAssertTrue(secondPendingAfterUpload.isEmpty)
    }

    func testTransportRejectsMutationIDReusedWithDifferentPayloadAndFiltersWrongHousehold() async throws {
        let transport = InMemoryMutationTransport()
        try await transport.prepare(householdID: householdID)
        let firstRecipe = Recipe(id: entityID, householdID: householdID, name: "First")
        let secondRecipe = Recipe(id: entityID, householdID: householdID, name: "Second")
        let mutationID = UUID()
        let first = try makeMutation(value: firstRecipe, kind: .recipe, entityID: entityID,
                                     field: "content", counter: 1, deviceID: deviceA, mutationID: mutationID)
        let collision = try makeMutation(value: secondRecipe, kind: .recipe, entityID: entityID,
                                         field: "content", counter: 2, deviceID: deviceA, mutationID: mutationID)
        let foreignHousehold = UUID()
        let foreign = try makeMutation(value: Recipe(householdID: foreignHousehold, name: "Foreign"),
                                       householdID: foreignHousehold, kind: .recipe, entityID: UUID(),
                                       field: "content", counter: 1, deviceID: deviceA)

        let accepted = try await transport.upload([first, foreign], householdID: householdID)
        XCTAssertEqual(accepted, [first.id])
        do {
            _ = try await transport.upload([collision], householdID: householdID)
            XCTFail("A mutation identity collision must fail")
        } catch let error as DomainError {
            guard case .storage = error else { return XCTFail("Expected storage error, got \(error)") }
        }
        let stored = try await transport.fetch(householdID: householdID)
        let foreignStored = try await transport.fetch(householdID: foreignHousehold)
        XCTAssertEqual(stored, [first])
        XCTAssertTrue(foreignStored.isEmpty)
    }

    func testConcurrentActorWritesAreSerializedWithoutLoss() async throws {
        let repository = InMemoryRepository()
        _ = try await repository.createHousehold(name: "Concurrent")
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<50 {
                group.addTask { _ = try await repository.addManualShoppingItem("Item \(index)") }
            }
            try await group.waitForAll()
        }
        let items = try await repository.fetchShoppingItems()
        let outbox = try await repository.pendingMutations()
        XCTAssertEqual(items.count, 50)
        XCTAssertEqual(Set(items.map(\.displayText)).count, 50)
        XCTAssertEqual(outbox.count, 51)
        XCTAssertEqual(Set(outbox.map(\.id)).count, 51)
    }

    func testNewerTombstoneSurvivesLateOlderContentMutation() async throws {
        let household = Household(id: householdID, name: "Deletes", defaultListID: listID)
        let repository = InMemoryRepository(seed: state(household: household, deviceID: UUID()))
        let live = Recipe(id: entityID, householdID: householdID, name: "Live", isDeleted: false)
        var deleted = live
        deleted.revisionID = UUID()
        deleted.isDeleted = true
        let olderContent = try makeMutation(value: live, kind: .recipe, entityID: entityID,
                                            field: "content", counter: 2, deviceID: deviceA)
        let newerDelete = try makeMutation(value: deleted, kind: .recipe, entityID: entityID,
                                           field: "deleted", counter: 3, deviceID: deviceB)

        try await repository.applyRemoteMutations([newerDelete])
        try await repository.applyRemoteMutations([olderContent])

        let visible = try await repository.recipe(id: entityID)
        let deletedRecipes = try await repository.fetchDeletedRecipes()
        XCTAssertNil(visible,
                     "A late older content payload must not resurrect a newer tombstone")
        XCTAssertEqual(deletedRecipes.map(\.id), [entityID])
    }

    private func temporaryDirectory() -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SaffronPersistenceTests-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func state(household: Household, deviceID: UUID) -> StoreState {
        StoreState(schemaVersion: 1, deviceID: deviceID, logicalCounter: 0, household: household,
                   recipes: [:], categories: [:], shoppingItems: [:], batchIDs: [], importRunIDs: [],
                   outbox: [], appliedMutationIDs: [], winningVersions: [:])
    }

    private func makeMutation<T: Encodable>(
        value: T, householdID: UUID? = nil, kind: Mutation.EntityKind, entityID: UUID,
        field: String, counter: Int64, deviceID: UUID, mutationID: UUID = UUID()
    ) throws -> Mutation {
        Mutation(id: mutationID, householdID: householdID ?? self.householdID, entityKind: kind,
                 entityID: entityID, fieldGroup: field, payload: try JSONEncoder.storage.encode(value),
                 logicalCounter: counter, deviceID: deviceID,
                 createdAt: Date(timeIntervalSince1970: TimeInterval(counter)), schemaVersion: 1)
    }
}
