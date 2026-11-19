import XCTest
@testable import RomanescoKit

final class RecoveryExportTests: XCTestCase {
    func testBackupRecoversExactPhotoAndKeepsUnrecoverableReferences() async throws {
        let household = UUID()
        let jpeg = try makeTestJPEG()
        let hash = sha256(jpeg)
        let absent = String(repeating: "0", count: 64)
        let cloud = InMemoryCloudPhotoAssetTransport()
        try await cloud.uploadJPEG(jpeg, hash: hash, householdID: household)
        let local = InMemoryPhotoAssetStore()
        let missing = try await local.recoverMissingJPEGs([hash, absent], householdID: household, replica: nil, cloud: cloud)
        XCTAssertEqual(missing, [absent])
        let restored = try await local.data(for: hash)
        XCTAssertEqual(restored, jpeg)
        let second = InMemoryPhotoAssetStore()
        let remaining = try await second.recoverMissingJPEGs([hash], householdID: household, replica: local, cloud: nil)
        XCTAssertTrue(remaining.isEmpty)
        let replicaBytes = try await second.data(for: hash)
        XCTAssertEqual(replicaBytes, jpeg)
    }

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

    func testCurrentBackupRejectsEachMissingEnvelopeField() throws {
        let household = Household(name: "Familie")
        let value = PortableHousehold(household: household, recipes: [Recipe(householdID: household.id, name: "Brot")],
                                      categories: [], shoppingItems: [], meals: [])
        let encoded = try PortableHouseholdCodec.encode(value)
        let complete = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        for field in complete.keys {
            var partial = complete
            partial.removeValue(forKey: field)
            let damaged = try JSONSerialization.data(withJSONObject: partial)
            XCTAssertThrowsError(try PortableHouseholdCodec.decode(damaged), field)
        }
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

extension RecoveryExportTests {
    func testCutoverComparesSharedContentAcrossCloudTimestampPrecision() {
        let time = Date(timeIntervalSinceReferenceDate: 800_000_000.123456)
        let household = Household(name: "Family", createdAt: time)
        let recipe = Recipe(householdID: household.id, name: "Potatoes", photos: [
            PhotoReference(assetHash: String(repeating: "0", count: 64))
        ], createdAt: time, updatedAt: time, originalJSON: Data("source".utf8))
        let source = PortableHousehold(household: household, recipes: [recipe], categories: [], shoppingItems: [], meals: [])
        var restored = source
        restored.household.createdAt.addTimeInterval(-0.0000004)
        restored.recipes[0].updatedAt.addTimeInterval(0.0000005)
        restored.recipes[0].originalJSON = nil
        XCTAssertTrue(restored.hasSameReplicatedContent(as: source))
        restored.recipes[0].updatedAt.addTimeInterval(0.001)
        XCTAssertFalse(restored.hasSameReplicatedContent(as: source))
        restored = source
        restored.recipes[0].revisionID = UUID()
        XCTAssertFalse(restored.hasSameReplicatedContent(as: source))
        restored = source
        restored.recipes[0].photos = []
        XCTAssertFalse(restored.hasSameReplicatedContent(as: source))
        restored = source
        restored.measurementDecisions["salt"] = CupWeightDecision(ingredientIdentity: "salt", kind: .keepOriginal)
        XCTAssertFalse(restored.hasSameReplicatedContent(as: source))
    }
}
