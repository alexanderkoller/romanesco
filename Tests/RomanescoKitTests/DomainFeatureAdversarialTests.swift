import XCTest
@testable import RomanescoKit

final class DomainFeatureAdversarialTests: XCTestCase {
    // MARK: Domain validation

    func testRecipeValidationTrimsAndAcceptsExactMaximumLength() throws {
        let household = Household(name: "Test")
        let name = String(repeating: "x", count: 300)
        let value = try Recipe(householdID: household.id, name: " \n\(name)\t ", sourceURL: URL(string: "HTTPS://example.com/r")!).validated()
        XCTAssertEqual(value.name, name)
    }

    func testRecipeValidationRejectsBlankOverlongRatingAndNonHTTPSource() {
        let household = Household(name: "Test")
        XCTAssertThrowsError(try Recipe(householdID: household.id, name: " \n\t ").validated())
        XCTAssertThrowsError(try Recipe(householdID: household.id, name: String(repeating: "x", count: 301)).validated())

        var invalidRating = Recipe(householdID: household.id, name: "A")
        invalidRating.rating = 6
        XCTAssertThrowsError(try invalidRating.validated())
        XCTAssertThrowsError(try Recipe(householdID: household.id, name: "A", sourceURL: URL(string: "ftp://example.com")!).validated())
    }

    func testIngredientParsingPreservesSourceIndicesAndRecognizesOnlyTrailingColonHeadings() {
        let lines = IngredientLine.parse("  Sauce:  \n\n\t1 EL Öl\t\nHinweis: extra\nSalz:")
        XCTAssertEqual(lines.map(\.index), [0, 2, 3, 4])
        XCTAssertEqual(lines.map(\.rawText), ["Sauce:", "1 EL Öl", "Hinweis: extra", "Salz:"])
        XCTAssertEqual(lines.map(\.isHeading), [true, false, false, true])
    }

    func testLocalDateLeapDayOrderingFormattingAndCodableRoundTrip() throws {
        let before = try LocalDate(year: 1999, month: 12, day: 31)
        let leap = try LocalDate(year: 2000, month: 2, day: 29)
        let after = try LocalDate(year: 2000, month: 3, day: 1)
        XCTAssertLessThan(before, leap)
        XCTAssertLessThan(leap, after)
        XCTAssertEqual(leap.description, "2000-02-29")
        XCTAssertEqual(try JSONDecoder().decode(LocalDate.self, from: JSONEncoder().encode(leap)), leap)
        XCTAssertThrowsError(try LocalDate(year: 1900, month: 2, day: 29))
        XCTAssertThrowsError(try LocalDate(year: 2026, month: 13, day: 1))
        XCTAssertThrowsError(try LocalDate(year: 2026, month: 4, day: 31))
    }

    func testLocalDateUsesProvidedCalendarAcrossDSTBoundaries() throws {
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        for components in [
            DateComponents(year: 2026, month: 3, day: 29, hour: 12),
            DateComponents(year: 2026, month: 10, day: 25, hour: 12)
        ] {
            let date = try XCTUnwrap(berlin.date(from: components))
            let local = LocalDate(date, calendar: berlin)
            XCTAssertEqual(local.year, 2026)
            XCTAssertEqual(local.month, components.month)
            XCTAssertEqual(local.day, components.day)
        }
    }

    // MARK: Recipes and categories

    func testHouseholdAndCategoryValidationBoundaries() async throws {
        let repository = InMemoryRepository()
        await assertDomainError(.validation("Household name must contain 1–80 characters.")) {
            _ = try await repository.createHousehold(name: "   ")
        }
        let household = try await repository.createHousehold(name: String(repeating: "H", count: 80))
        let valid = try await repository.saveCategory(RecipeCategory(householdID: household.id, name: String(repeating: "C", count: 80)))
        XCTAssertEqual(valid.name.count, 80)
        await assertDomainError(.validation("Category name must contain 1–80 characters.")) {
            _ = try await repository.saveCategory(RecipeCategory(householdID: household.id, name: String(repeating: "C", count: 81)))
        }
        await assertDomainError(.validation("A category cannot contain itself.")) {
            let id = UUID()
            _ = try await repository.saveCategory(RecipeCategory(id: id, householdID: household.id, name: "Loop", parentID: id))
        }
    }

    func testRecipeSearchIsUnicodeInsensitiveAndCombinesAllFilters() async throws {
        let repository = InMemoryRepository()
        let household = try await repository.createHousehold(name: "Test")
        let soups = try await repository.saveCategory(RecipeCategory(householdID: household.id, name: "Suppen"))
        _ = try await repository.saveRecipe(Recipe(householdID: household.id, name: "Crème brûlée", rawIngredients: "Vanille", rating: 5, categoryIDs: [soups.id], createdAt: Date(timeIntervalSince1970: 10)), expectedRevision: nil)
        _ = try await repository.saveRecipe(Recipe(householdID: household.id, name: "Creme-Suppe", directions: "Vanille zugeben", rating: 0, categoryIDs: [soups.id], createdAt: Date(timeIntervalSince1970: 30)), expectedRevision: nil)
        _ = try await repository.saveRecipe(Recipe(householdID: household.id, name: "Salat", rawIngredients: "Vanille", rating: 4, createdAt: Date(timeIntervalSince1970: 20)), expectedRevision: nil)

        var query = RecipeQuery()
        query.text = "creme"
        query.categoryIDs = [soups.id]
        query.ratedOnly = true
        var results = try await repository.fetchRecipes(query: query)
        XCTAssertEqual(results.map(\.name), ["Crème brûlée"])

        query.text = "vanille"; query.categoryIDs = []; query.ratedOnly = false; query.sort = .newest
        results = try await repository.fetchRecipes(query: query)
        XCTAssertTrue(results.isEmpty, "Recipe search must ignore ingredients and directions")
        query.text = ""
        results = try await repository.fetchRecipes(query: query)
        XCTAssertEqual(results.map(\.name), ["Creme-Suppe", "Salat", "Crème brûlée"])
        query.sort = .rating
        results = try await repository.fetchRecipes(query: query)
        XCTAssertEqual(results.map(\.rating), [5, 4, 0])
    }

    func testDeletingCategoryRemovesItFromRecipesButNotRecipes() async throws {
        let repository = InMemoryRepository()
        let household = try await repository.createHousehold(name: "Test")
        let category = try await repository.saveCategory(RecipeCategory(householdID: household.id, name: "Alt"))
        let recipe = try await repository.saveRecipe(Recipe(householdID: household.id, name: "Brot", categoryIDs: [category.id]), expectedRevision: nil)
        try await repository.deleteCategory(id: category.id)
        let categories = try await repository.fetchCategories()
        let updatedRecipe = try await repository.recipe(id: recipe.id)
        let recipes = try await repository.fetchRecipes(query: RecipeQuery())
        XCTAssertTrue(categories.isEmpty)
        XCTAssertEqual(updatedRecipe?.categoryIDs, [])
        XCTAssertEqual(recipes.map(\.name), ["Brot"])
    }

    func testWrongHouseholdWritesAreRejected() async throws {
        let repository = InMemoryRepository()
        _ = try await repository.createHousehold(name: "A")
        let other = Household(name: "B")
        await assertDomainError(.accessDenied) {
            _ = try await repository.saveRecipe(Recipe(householdID: other.id, name: "Leak"), expectedRevision: nil)
        }
        await assertDomainError(.accessDenied) {
            _ = try await repository.saveCategory(RecipeCategory(householdID: other.id, name: "Leak"))
        }
    }

    // MARK: Shopping

    func testShoppingRejectsBlankManualAndEditedItems() async throws {
        let repository = InMemoryRepository()
        let household = try await repository.createHousehold(name: "Test")
        await assertDomainError(.validation("Shopping item cannot be empty.")) {
            _ = try await repository.addManualShoppingItem(" \n ")
        }
        var item = ShoppingItem(householdID: household.id, listID: household.defaultListID, rawText: "Milch")
        item.displayText = "\t"
        await assertDomainError(.validation("Shopping item cannot be empty.")) {
            _ = try await repository.saveShoppingItem(item)
        }
    }

    func testIngredientTransferRejectsHeadingsAndEmptySelection() async throws {
        let repository = InMemoryRepository()
        let household = try await repository.createHousehold(name: "Test")
        let recipe = Recipe(householdID: household.id, name: "Suppe", rawIngredients: "Basis:\n1 l Wasser")
        let headingOnly = recipe.ingredientLines.map { IngredientSelection(line: $0, selected: $0.isHeading) }
        await assertDomainError(.validation("Select at least one ingredient.")) {
            _ = try await repository.addIngredients(recipe: recipe, selections: headingOnly, multiplier: 2, batchID: UUID())
        }
        let none = recipe.ingredientLines.map { IngredientSelection(line: $0, selected: false) }
        await assertDomainError(.validation("Select at least one ingredient.")) {
            _ = try await repository.addIngredients(recipe: recipe, selections: none, multiplier: 2, batchID: UUID())
        }
    }

    func testShoppingSnapshotsSurviveRecipeEditAndDelete() async throws {
        let repository = InMemoryRepository()
        let household = try await repository.createHousehold(name: "Test")
        let original = try await repository.saveRecipe(Recipe(householdID: household.id, name: "Original", rawIngredients: "1 kg Mehl"), expectedRevision: nil)
        _ = try await repository.addIngredients(recipe: original, selections: original.ingredientLines.map { IngredientSelection(line: $0) }, multiplier: 3, batchID: UUID())
        var edited = original; edited.name = "Geändert"; edited.rawIngredients = "2 kg Reis"
        let saved = try await repository.saveRecipe(edited, expectedRevision: original.revisionID)
        try await repository.deleteRecipe(id: saved.id)
        let shoppingItems = try await repository.fetchShoppingItems()
        let snapshot = try XCTUnwrap(shoppingItems.first)
        XCTAssertEqual(snapshot.recipeNameSnapshot, "Original")
        XCTAssertEqual(snapshot.rawText, "1 kg Mehl")
        XCTAssertEqual(snapshot.multiplier, 3)
    }

    func testClearPurchasedOnlyDeletesExplicitPurchasedIDsAndKeepsLateArrival() async throws {
        let repository = InMemoryRepository()
        _ = try await repository.createHousehold(name: "Test")
        var first = try await repository.addManualShoppingItem("Alt")
        first.purchased = true; first = try await repository.saveShoppingItem(first)
        var late = try await repository.addManualShoppingItem("Spät")
        late.purchased = true; late = try await repository.saveShoppingItem(late)
        try await repository.clearPurchased(itemIDs: [first.id])
        let remaining = try await repository.fetchShoppingItems()
        XCTAssertEqual(remaining.map(\.displayText), ["Spät"])
    }

    func testIngredientBatchRetryDoesNotRecreateDeletedBatchItems() async throws {
        let repository = InMemoryRepository()
        let household = try await repository.createHousehold(name: "Test")
        let recipe = Recipe(householdID: household.id, name: "Brot", rawIngredients: "Mehl")
        let batch = UUID()
        let first = try await repository.addIngredients(recipe: recipe, selections: recipe.ingredientLines.map { IngredientSelection(line: $0) }, multiplier: 1, batchID: batch)
        try await repository.deleteShoppingItem(id: try XCTUnwrap(first.first).id)
        let retry = try await repository.addIngredients(recipe: recipe, selections: recipe.ingredientLines.map { IngredientSelection(line: $0) }, multiplier: 1, batchID: batch)
        XCTAssertEqual(retry.count, 1)
        XCTAssertTrue(retry[0].isDeleted)
        let activeItems = try await repository.fetchShoppingItems()
        XCTAssertTrue(activeItems.isEmpty)
    }

    // MARK: Planner

    func testMealValidationTrimsTitleAndAcceptsMultiplierBounds() async throws {
        let repository = InMemoryRepository()
        let household = try await repository.createHousehold(name: "Test")
        let date = try LocalDate(year: 2028, month: 2, day: 29)
        let low = try await repository.saveMeal(MealEntry(householdID: household.id, date: date, recipeTitleSnapshot: "  Frühstück  ", multiplier: Decimal(string: "0.0001")!), expectedRevision: nil)
        let high = try await repository.saveMeal(MealEntry(householdID: household.id, date: date, recipeTitleSnapshot: "Fest", multiplier: 100), expectedRevision: nil)
        XCTAssertEqual(low.recipeTitleSnapshot, "Frühstück")
        XCTAssertEqual(high.multiplier, 100)
    }

    func testMealRejectsBlankAndOutOfRangeMultipliers() async throws {
        let repository = InMemoryRepository()
        let household = try await repository.createHousehold(name: "Test")
        let date = try LocalDate(year: 2026, month: 1, day: 1)
        for meal in [
            MealEntry(householdID: household.id, date: date, recipeTitleSnapshot: " "),
            MealEntry(householdID: household.id, date: date, recipeTitleSnapshot: "A", multiplier: 0),
            MealEntry(householdID: household.id, date: date, recipeTitleSnapshot: "A", multiplier: -1),
            MealEntry(householdID: household.id, date: date, recipeTitleSnapshot: "A", multiplier: 101)
        ] {
            do { _ = try await repository.saveMeal(meal, expectedRevision: nil); XCTFail("Expected meal validation failure") }
            catch let error as DomainError {
                guard case .validation = error else { return XCTFail("Unexpected error: \(error)") }
            } catch { XCTFail("Unexpected error: \(error)") }
        }
    }

    func testFreeTextMealSurvivesMissingOrDeletedRecipeAndDeleteDoesNotDeleteRecipe() async throws {
        let repository = InMemoryRepository()
        let household = try await repository.createHousehold(name: "Test")
        let recipe = try await repository.saveRecipe(Recipe(householdID: household.id, name: "Suppe"), expectedRevision: nil)
        let date = try LocalDate(year: 2026, month: 5, day: 1)
        let missingID = UUID()
        _ = try await repository.saveMeal(MealEntry(householdID: household.id, date: date, recipeID: missingID, recipeTitleSnapshot: "Gelöschtes Rezept"), expectedRevision: nil)
        let linked = try await repository.saveMeal(MealEntry(householdID: household.id, date: date, recipeID: recipe.id, recipeTitleSnapshot: recipe.name), expectedRevision: nil)
        try await repository.deleteMeal(id: linked.id)
        let meals = try await repository.fetchMeals(from: date, through: date)
        let existingRecipe = try await repository.recipe(id: recipe.id)
        XCTAssertEqual(meals.map(\.recipeTitleSnapshot), ["Gelöschtes Rezept"])
        XCTAssertNotNil(existingRecipe)
    }

    func testMealOrderingUsesDateSlotPositionThenID() async throws {
        let repository = InMemoryRepository()
        let household = try await repository.createHousehold(name: "Test")
        let date = try LocalDate(year: 2027, month: 1, day: 2)
        let lowID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let highID = UUID(uuidString: "FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF")!
        let values = [
            MealEntry(id: highID, householdID: household.id, date: date, slot: .dinner, position: 2, recipeTitleSnapshot: "D2-high"),
            MealEntry(householdID: household.id, date: date, slot: .breakfast, position: 9, recipeTitleSnapshot: "Breakfast"),
            MealEntry(id: lowID, householdID: household.id, date: date, slot: .dinner, position: 2, recipeTitleSnapshot: "D2-low"),
            MealEntry(householdID: household.id, date: date, slot: .dinner, position: 1, recipeTitleSnapshot: "D1")
        ]
        for value in values { _ = try await repository.saveMeal(value, expectedRevision: nil) }
        let ordered = try await repository.fetchMeals(from: date, through: date)
        XCTAssertEqual(ordered.map(\.recipeTitleSnapshot), ["Breakfast", "D1", "D2-low", "D2-high"])
    }

    // MARK: Assets and backups

    func testPhotoStoresAreContentAddressedAndDoNotAliasDifferentJPEGs() async throws {
        let memory = InMemoryPhotoAssetStore()
        let first = try makeTestJPEG(red: 255)
        let second = try makeTestJPEG(red: 0, green: 255)
        let hash1 = try await memory.saveJPEG(first)
        let duplicateHash = try await memory.saveJPEG(first)
        XCTAssertEqual(duplicateHash, hash1)
        let hash2 = try await memory.saveJPEG(second)
        XCTAssertNotEqual(hash1, hash2)
        let firstData = try await memory.data(for: hash1)
        let secondData = try await memory.data(for: hash2)
        XCTAssertEqual(firstData, first)
        XCTAssertEqual(secondData, second)
        await assertAnyError { _ = try await memory.saveJPEG(Data([0xff, 0xd8])) }
    }

    func testFilePhotoStorePersistsAcrossInstances() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let jpeg = try makeTestJPEG()
        let first = try FilePhotoAssetStore(directory: directory)
        let hash = try await first.saveJPEG(jpeg)
        let second = try FilePhotoAssetStore(directory: directory)
        let restored = try await second.data(for: hash)
        let missing = try await second.data(for: "missing")
        XCTAssertEqual(restored, jpeg)
        XCTAssertNil(missing)
    }

    func testPortableCodecRejectsUnsupportedVersionBlankHouseholdAndMalformedData() throws {
        let household = Household(name: "Test")
        XCTAssertThrowsError(try PortableHouseholdCodec.encode(PortableHousehold(formatVersion: 2, household: household, recipes: [], categories: [], shoppingItems: [], meals: [])))
        XCTAssertThrowsError(try PortableHouseholdCodec.encode(PortableHousehold(household: Household(name: " \n"), recipes: [], categories: [], shoppingItems: [], meals: [])))
        XCTAssertThrowsError(try PortableHouseholdCodec.decode(Data("not json".utf8)))
    }

    func testPortableCodecPreservesUnicodeAssetsAndExcludesRepositoryInternals() throws {
        let household = Household(name: "Küche 👩🏽‍🍳")
        let asset = try makeTestJPEG()
        let assetHash = sha256(asset)
        let value = PortableHousehold(household: household,
                                      recipes: [Recipe(householdID: household.id, name: "Crème brûlée 🍮")],
                                      categories: [], shoppingItems: [], meals: [], assets: [assetHash: asset])
        let data = try PortableHouseholdCodec.encode(value)
        let decoded = try PortableHouseholdCodec.decode(data)
        XCTAssertEqual(decoded.household.name, household.name)
        XCTAssertEqual(decoded.recipes.map(\.name), ["Crème brûlée 🍮"])
        XCTAssertEqual(decoded.assets[assetHash], asset)
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        for forbidden in ["outbox", "winningVersions", "appliedMutationIDs", "deviceID", "CloudKit", "token"] {
            XCTAssertFalse(text.contains(forbidden), "Portable backup leaked \(forbidden)")
        }
    }

    func testRestoreIntoExistingHouseholdRetargetsAllEntityAndListIDs() async throws {
        let sourceHousehold = Household(name: "Quelle")
        let category = RecipeCategory(householdID: sourceHousehold.id, name: "Kategorie")
        let recipe = Recipe(householdID: sourceHousehold.id, name: "Rezept", categoryIDs: [category.id])
        let item = ShoppingItem(householdID: sourceHousehold.id, listID: sourceHousehold.defaultListID, rawText: "Milch")
        let meal = MealEntry(householdID: sourceHousehold.id, date: try LocalDate(year: 2026, month: 6, day: 1), recipeID: recipe.id, recipeTitleSnapshot: recipe.name)
        let portable = PortableHousehold(household: sourceHousehold, recipes: [recipe], categories: [category], shoppingItems: [item], meals: [meal])

        let target = InMemoryRepository()
        let targetHousehold = try await target.createHousehold(name: "Ziel")
        try await target.restoreHousehold(portable)
        let currentHousehold = try await target.currentHousehold()
        let recipes = try await target.fetchRecipes(query: RecipeQuery())
        let categories = try await target.fetchCategories()
        let shoppingItems = try await target.fetchShoppingItems()
        XCTAssertEqual(currentHousehold?.id, targetHousehold.id)
        XCTAssertEqual(recipes.map(\.householdID), [targetHousehold.id])
        XCTAssertEqual(categories.map(\.householdID), [targetHousehold.id])
        let restoredItem = try XCTUnwrap(shoppingItems.first)
        XCTAssertEqual(restoredItem.householdID, targetHousehold.id)
        XCTAssertEqual(restoredItem.listID, targetHousehold.defaultListID)
        let restoredMeals = try await target.fetchMeals(from: meal.date, through: meal.date)
        XCTAssertEqual(restoredMeals.map(\.householdID), [targetHousehold.id])
    }

    func testTrashRevisionHistoryAndConflictAcknowledgement() async throws {
        let household = Household(name: "Test")
        let recipe = Recipe(householdID: household.id, name: "Konflikt")
        let revision = RecipeRevision(recipe: recipe, source: "seed")
        let seed = StoreState(schemaVersion: 1, deviceID: UUID(), logicalCounter: 0, household: household,
                              recipes: [recipe.id: recipe], categories: [:], shoppingItems: [:], meals: [:],
                              recipeRevisions: [recipe.id: [revision]], conflictingRecipeIDs: [recipe.id],
                              batchIDs: [], importRunIDs: [], outbox: [], appliedMutationIDs: [], winningVersions: [:])
        let repository = InMemoryRepository(seed: seed)
        var conflicts = try await repository.fetchConflictingRecipes()
        var revisions = try await repository.recipeRevisions(id: recipe.id)
        XCTAssertEqual(conflicts.map(\.id), [recipe.id])
        XCTAssertEqual(revisions.map(\.source), ["seed"])
        try await repository.clearRecipeConflict(id: recipe.id)
        conflicts = try await repository.fetchConflictingRecipes()
        XCTAssertTrue(conflicts.isEmpty)
        try await repository.deleteRecipe(id: recipe.id)
        var visible = try await repository.recipe(id: recipe.id)
        let deleted = try await repository.fetchDeletedRecipes()
        XCTAssertNil(visible)
        XCTAssertEqual(deleted.map(\.id), [recipe.id])
        _ = try await repository.restoreRecipe(id: recipe.id)
        visible = try await repository.recipe(id: recipe.id)
        revisions = try await repository.recipeRevisions(id: recipe.id)
        XCTAssertNotNil(visible)
        XCTAssertEqual(revisions.map(\.source), ["seed", "local-delete", "local-restore"])
    }

    // MARK: Helpers

    private func assertDomainError(_ expected: DomainError, operation: () async throws -> Void, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            try await operation()
            XCTFail("Expected \(expected)", file: file, line: line)
        } catch let error as DomainError {
            XCTAssertEqual(error, expected, file: file, line: line)
        } catch {
            XCTFail("Unexpected error: \(error)", file: file, line: line)
        }
    }

    private func assertAnyError(operation: () async throws -> Void, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            try await operation()
            XCTFail("Expected an error", file: file, line: line)
        } catch { }
    }
}
