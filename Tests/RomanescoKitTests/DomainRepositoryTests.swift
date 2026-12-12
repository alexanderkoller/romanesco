import XCTest
@testable import RomanescoKit

final class DomainRepositoryTests: XCTestCase {
    func testRecipeValidationAndIngredientHeadings() throws {
        let household = Household(name: "Test")
        var recipe = Recipe(householdID: household.id, name: "  Suppe  ", rawIngredients: "Sauce:\n1 l Wasser\n\nSalz")
        recipe = try recipe.validated()
        XCTAssertEqual(recipe.name, "Suppe")
        XCTAssertEqual(recipe.ingredientLines.count, 3)
        XCTAssertTrue(recipe.ingredientLines[0].isHeading)
    }

    func testIngredientBatchIsIdempotentButNewBatchRepeats() async throws {
        let repository = InMemoryRepository()
        let household = try await repository.createHousehold(name: "Test")
        let recipe = try await repository.saveRecipe(Recipe(householdID: household.id, name: "Brot", rawIngredients: "Teig:\n1 kg Mehl\nWasser"), expectedRevision: nil)
        let selections = recipe.ingredientLines.map { IngredientSelection(line: $0, selected: true) }
        let batch = UUID()
        let first = try await repository.addIngredients(recipe: recipe, selections: selections, multiplier: 1, batchID: batch)
        let retry = try await repository.addIngredients(recipe: recipe, selections: selections, multiplier: 1, batchID: batch)
        let repeatAdd = try await repository.addIngredients(recipe: recipe, selections: selections, multiplier: 1, batchID: UUID())
        XCTAssertEqual(first.count, 2)
        XCTAssertEqual(Set(first.map(\.id)), Set(retry.map(\.id)))
        XCTAssertEqual(repeatAdd.count, 2)
        let allItems = try await repository.fetchShoppingItems()
        XCTAssertEqual(allItems.count, 4)
    }

    func testShoppingCategoryIsRememberedAfterItemIsRemoved() async throws {
        let repository = InMemoryRepository()
        _ = try await repository.createHousehold(name: "Test")
        var milk = try await repository.addManualShoppingItem("Milch")
        milk.aisle = .dairy
        milk = try await repository.saveShoppingItem(milk)
        milk.purchased = true
        milk = try await repository.saveShoppingItem(milk)
        try await repository.clearPurchased(itemIDs: [milk.id])

        let repeated = try await repository.addManualShoppingItem("1 l Milch")
        XCTAssertEqual(repeated.aisle, .dairy)
    }

    func testShoppingCategoryMemoryUsesNewestChoice() async throws {
        let repository = InMemoryRepository()
        _ = try await repository.createHousehold(name: "Test")
        var first = try await repository.addManualShoppingItem("Tomaten")
        first.aisle = .pantry
        _ = try await repository.saveShoppingItem(first)
        var second = try await repository.addManualShoppingItem("Tomaten")
        second.aisle = .produce
        _ = try await repository.saveShoppingItem(second)

        let repeated = try await repository.addManualShoppingItem("500 g Tomaten")
        XCTAssertEqual(repeated.aisle, .produce)
    }

    func testShoppingCategoryMemorySurvivesRepositoryRestart() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("store.json")
        let first = try LocalRepository(fileURL: url)
        _ = try await first.createHousehold(name: "Test")
        var item = try await first.addManualShoppingItem("Hafermilch")
        item.aisle = .beverages
        _ = try await first.saveShoppingItem(item)

        let reopened = try LocalRepository(fileURL: url)
        let repeated = try await reopened.addManualShoppingItem("Hafermilch")
        XCTAssertEqual(repeated.aisle, .beverages)
    }

    func testIngredientAdditionUsesRememberedShoppingCategory() async throws {
        let repository = InMemoryRepository()
        let household = try await repository.createHousehold(name: "Test")
        var remembered = try await repository.addManualShoppingItem("Mehl")
        remembered.aisle = .bakery
        _ = try await repository.saveShoppingItem(remembered)
        let recipe = Recipe(householdID: household.id, name: "Brot", rawIngredients: "1 kg Mehl")

        let added = try await repository.addIngredients(
            recipe: recipe,
            selections: recipe.ingredientLines.map { IngredientSelection(line: $0, selected: true) },
            multiplier: 1,
            batchID: UUID()
        )
        XCTAssertEqual(added.map(\.aisle), [.bakery])
    }

    func testShoppingCategoryMemoryIgnoresQuantityAndUnitSpellingVariants() async throws {
        let repository = InMemoryRepository()
        _ = try await repository.createHousehold(name: "Test")
        var remembered = try await repository.addManualShoppingItem("1 cup milk")
        remembered.aisle = .dairy
        _ = try await repository.saveShoppingItem(remembered)

        let plural = try await repository.addManualShoppingItem("2 cups milk")
        let metric = try await repository.addManualShoppingItem("500 ml milk")

        XCTAssertEqual(plural.aisle, .dairy)
        XCTAssertEqual(metric.aisle, .dairy)
    }

    func testBulkShoppingSaveIsAtomicWhenOneItemIsInvalid() async throws {
        let repository = InMemoryRepository()
        _ = try await repository.createHousehold(name: "Test")
        let first = try await repository.addManualShoppingItem("Milch")
        let second = try await repository.addManualShoppingItem("Brot")
        let beforeMutationCount = try await repository.pendingMutations().count
        var moved = first
        moved.aisle = .dairy
        var invalid = second
        invalid.displayText = "   "

        do {
            _ = try await repository.saveShoppingItems([moved, invalid])
            XCTFail("The complete bulk update must fail")
        } catch let error as DomainError {
            guard case .validation = error else { return XCTFail("Unexpected error: \(error)") }
        }

        let after = try await repository.fetchShoppingItems()
        let afterMutationCount = try await repository.pendingMutations().count
        XCTAssertEqual(after.first(where: { $0.id == first.id })?.aisle, first.aisle)
        XCTAssertEqual(afterMutationCount, beforeMutationCount)
    }

    func testKnownDairyItemsReceiveUsefulInitialCategory() async throws {
        let repository = InMemoryRepository()
        _ = try await repository.createHousehold(name: "Test")
        let yoghurt = try await repository.addManualShoppingItem("Joghurt")
        let cheese = try await repository.addManualShoppingItem("250 g Käse")
        let filters = try await repository.addManualShoppingItem("Kaffeefilter")
        XCTAssertEqual(yoghurt.aisle, .dairy)
        XCTAssertEqual(cheese.aisle, .dairy)
        // Contains "kaffee" but is not a drink: the longer household keyword must win.
        XCTAssertEqual(filters.aisle, .household)
        let unknown = try await repository.addManualShoppingItem("Grünkernschrot")
        XCTAssertEqual(unknown.aisle, .other)
    }

    func testLocalRepositorySurvivesRestartAndPersistsOutboxAtomically() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("store.json")
        let first = try LocalRepository(fileURL: url)
        let household = try await first.createHousehold(name: "Test")
        _ = try await first.saveRecipe(Recipe(householdID: household.id, name: "Persistiert"), expectedRevision: nil)
        let mutations = try await first.pendingMutations()
        XCTAssertEqual(mutations.count, 2)
        let second = try LocalRepository(fileURL: url)
        let restoredRecipes = try await second.fetchRecipes(query: RecipeQuery())
        let restoredMutations = try await second.pendingMutations()
        XCTAssertEqual(restoredRecipes.map(\.name), ["Persistiert"])
        XCTAssertEqual(restoredMutations.count, 2)
    }

    func testLocalRepositoryArchivesOriginalJSONOutsideHotSnapshotAndRehydratesIt() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("store.json")
        let first = try LocalRepository(fileURL: url)
        let household = try await first.createHousehold(name: "Test")
        let original = Data(#"{"unknown-private-field":"archival-marker"}"#.utf8)
        let saved = try await first.saveRecipe(
            Recipe(householdID: household.id, name: "Archiv", originalJSON: original),
            expectedRevision: nil
        )

        let hotSnapshot = try Data(contentsOf: url)
        XCTAssertNil(String(decoding: hotSnapshot, as: UTF8.self).range(of: "archival-marker"))

        let reopened = try LocalRepository(fileURL: url)
        let reopenedRecipe = try await reopened.recipe(id: saved.id)
        XCTAssertEqual(reopenedRecipe?.originalJSON, original)
    }

    func testFakeSyncConvergesAndRetriesAreIdempotent() async throws {
        let transport = InMemoryMutationTransport()
        let deviceA = InMemoryRepository(); let deviceB = InMemoryRepository()
        let household = try await deviceA.createHousehold(name: "Test")
        try await transport.prepare(householdID: household.id)
        let initial = try await deviceA.pendingMutations()
        _ = try await transport.upload(initial, householdID: household.id)
        try await deviceB.applyRemoteMutations(try await transport.fetch(householdID: household.id))
        _ = try await deviceA.saveRecipe(Recipe(householdID: household.id, name: "A"), expectedRevision: nil)
        let pending = try await deviceA.pendingMutations()
        _ = try await transport.upload(pending, householdID: household.id)
        _ = try await transport.upload(pending, householdID: household.id)
        try await deviceB.applyRemoteMutations(try await transport.fetch(householdID: household.id).reversed())
        let syncedRecipes = try await deviceB.fetchRecipes(query: RecipeQuery())
        XCTAssertEqual(syncedRecipes.map(\.name), ["A"])
    }
}

