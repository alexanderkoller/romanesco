import XCTest
@testable import RomanescoKit

final class RecoveryExportTests: XCTestCase {
    func testPortableCodecRoundTripsEveryCollection() throws {
        let household = Household(name: "Familie")
        let category = RecipeCategory(householdID: household.id, name: "Abendessen")
        let recipe = Recipe(householdID: household.id, name: "Suppe", categoryIDs: [category.id])
        let item = ShoppingItem(householdID: household.id, listID: household.defaultListID, rawText: "Salz")
        let meal = MealEntry(householdID: household.id, date: LocalDate(Date()), recipeID: recipe.id,
                             recipeTitleSnapshot: recipe.name)
        let asset = try makeTestJPEG()
        let assetHash = sha256(asset)
        let value = PortableHousehold(exportedAt: Date(timeIntervalSince1970: 1_700_000_000), household: household,
                                      recipes: [recipe], categories: [category], shoppingItems: [item], meals: [meal],
                                      assets: [assetHash: asset])

        let decoded = try PortableHouseholdCodec.decode(PortableHouseholdCodec.encode(value))

        XCTAssertEqual(decoded.formatVersion, 1)
        XCTAssertEqual(decoded.household, household)
        XCTAssertEqual(decoded.recipes, [recipe])
        XCTAssertEqual(decoded.categories, [category])
        XCTAssertEqual(decoded.shoppingItems, [item])
        XCTAssertEqual(decoded.meals, [meal])
        XCTAssertEqual(decoded.assets, [assetHash: asset])
    }

    func testPortableCodecReadsLegacyExportWithoutEnvelopeMetadataOrMeals() throws {
        let household = Household(name: "Alt")
        let recipe = Recipe(householdID: household.id, name: "Archiv")
        let encoder = JSONEncoder.portable
        let householdJSON = try XCTUnwrap(String(data: encoder.encode(household), encoding: .utf8))
        let recipeJSON = try XCTUnwrap(String(data: encoder.encode(recipe), encoding: .utf8))
        let data = Data("{\"household\":\(householdJSON),\"recipes\":[\(recipeJSON)]}".utf8)

        let decoded = try PortableHouseholdCodec.decode(data)

        XCTAssertEqual(decoded.formatVersion, 1)
        XCTAssertEqual(decoded.recipes.map(\.name), ["Archiv"])
        XCTAssertTrue(decoded.categories.isEmpty)
        XCTAssertTrue(decoded.shoppingItems.isEmpty)
        XCTAssertTrue(decoded.meals.isEmpty)
    }

    func testDeleteRestoreAndRevisionHistory() async throws {
        let repository = InMemoryRepository()
        let household = try await repository.createHousehold(name: "Test")
        let first = try await repository.saveRecipe(Recipe(householdID: household.id, name: "Eintopf"), expectedRevision: nil)
        var changed = first
        changed.notes = "Mehr Pfeffer"
        let second = try await repository.saveRecipe(changed, expectedRevision: first.revisionID)
        try await repository.deleteRecipe(id: second.id)

        let deleted = try await repository.fetchDeletedRecipes()
        let visibleBeforeRestore = try await repository.fetchRecipes(query: RecipeQuery())
        XCTAssertEqual(deleted.map(\.name), ["Eintopf"])
        XCTAssertTrue(visibleBeforeRestore.isEmpty)
        _ = try await repository.restoreRecipe(id: second.id)

        let visibleAfterRestore = try await repository.fetchRecipes(query: RecipeQuery())
        XCTAssertEqual(visibleAfterRestore.map(\.name), ["Eintopf"])
        let history = try await repository.recipeRevisions(id: second.id)
        XCTAssertEqual(history.count, 4)
        XCTAssertEqual(history.map(\.source), ["local", "local", "local-delete", "local-restore"])
    }

    func testRepositoryExportRestoresIntoAnEmptyRepository() async throws {
        let source = InMemoryRepository()
        let household = try await source.createHousehold(name: "Quelle")
        let recipe = try await source.saveRecipe(Recipe(householdID: household.id, name: "Brot"), expectedRevision: nil)
        _ = try await source.addManualShoppingItem("Mehl")
        _ = try await source.saveMeal(
            MealEntry(householdID: household.id, date: LocalDate(Date()), recipeID: recipe.id,
                      recipeTitleSnapshot: recipe.name), expectedRevision: nil
        )

        let target = InMemoryRepository()
        try await target.restoreHousehold(try await source.exportHousehold())

        let restoredHousehold = try await target.currentHousehold()
        let restoredRecipes = try await target.fetchRecipes(query: RecipeQuery())
        let restoredItems = try await target.fetchShoppingItems()
        XCTAssertEqual(restoredHousehold?.name, "Quelle")
        XCTAssertEqual(restoredRecipes.map(\.name), ["Brot"])
        XCTAssertEqual(restoredItems.map(\.displayText), ["Mehl"])
        let today = LocalDate(Date())
        let restoredMeals = try await target.fetchMeals(from: today, through: today)
        XCTAssertEqual(restoredMeals.map(\.recipeTitleSnapshot), ["Brot"])
    }
}
