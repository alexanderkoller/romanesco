import Foundation
import XCTest
@testable import RomanescoKit

final class CoreDataLibraryMigrationTests: XCTestCase {
    /// Runs entirely offline. Optionally supply a Paprika archive to exercise a real-size v6 database.
    func testMigratedLibraryPreservesRecordsAndPhotosAndSearchesTitlesOnly() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let oldURL = directory.appendingPathComponent("store-v2.sqlite")
        let newURL = directory.appendingPathComponent("collection.sqlite")
        let legacy = try LocalRepository(fileURL: oldURL)
        let photos = try FilePhotoAssetStore(directory: directory.appendingPathComponent("Assets"))
        let household = try await legacy.createHousehold(name: "Migration")
        var assets = [String: Data]()
        if let path = ProcessInfo.processInfo.environment["ROMANESCO_MIGRATION_TEST_ARCHIVE"] {
            let archive = try Data(contentsOf: URL(fileURLWithPath: path))
            let library = try PaprikaArchiveImporter.decode(archive, household: household)
            assets = library.photoDataByHash
            try await photos.saveJPEGBatch(assets)
            _ = try await legacy.importLibrary(recipes: library.recipes, categories: library.categories, runID: UUID())
        }
        let marker = "qa" + UUID().uuidString.lowercased()
        let title = "Crème " + marker
        let expected = try await legacy.saveRecipe(Recipe(householdID: household.id, name: title), expectedRevision: nil)
        _ = try await legacy.saveRecipe(Recipe(householdID: household.id, name: "Other",
                                               rawIngredients: marker, directions: marker, notes: marker), expectedRevision: nil)
        _ = try await legacy.addManualShoppingItem("Milk")
        let before = try await legacy.exportHousehold()
        await legacy.closeSQLiteForTesting()

        func verify(_ repo: CoreDataRecipeRepository) async throws {
            let after = try await repo.exportHousehold()
            XCTAssertEqual(after.household, before.household)
            // Avoid printing private records when comparing a supplied archive.
            XCTAssertTrue(Set(before.recipes) == Set(after.recipes), "Recipe data changed across migration")
            XCTAssertTrue(Set(before.categories) == Set(after.categories), "Category data changed across migration")
            XCTAssertTrue(Set(before.shoppingItems) == Set(after.shoppingItems), "Shopping data changed across migration")
            var query = RecipeQuery()
            query.text = "CREME " + marker.uppercased()
            let folded = try await repo.fetchRecipes(query: query)
            XCTAssertEqual(folded.map(\.id), [expected.id])
            query.text = marker
            let nameOnly = try await repo.fetchRecipes(query: query)
            XCTAssertEqual(nameOnly.map(\.id), [expected.id])
            for (hash, bytes) in assets {
                let restored = try await repo.data(for: hash)
                XCTAssertTrue(restored == bytes, "Photo bytes changed across migration")
            }
        }
        try await verify(CoreDataRecipeRepository(storeURL: newURL, legacyURL: oldURL))
        try await verify(CoreDataRecipeRepository(storeURL: newURL, legacyURL: oldURL))
        XCTAssertTrue(FileManager.default.fileExists(atPath: oldURL.path))
        if !assets.isEmpty {
            print("Verified \(before.recipes.count) recipes, \(before.categories.count) categories, and \(assets.count) distinct photos before and after reopening.")
        }
    }
}

extension CoreDataLibraryMigrationTests {
    func testPlanUsesLatestRecipeRevisionAfterAnEditFromTitleSearch() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repo = try CoreDataRecipeRepository(storeURL: directory.appendingPathComponent("new.sqlite"))
        let household = try await repo.createHousehold(name: "Planner")
        let archive = Data("original source document".utf8)
        let saved = try await repo.saveRecipe(Recipe(householdID: household.id, name: "Soup", originalJSON: archive),
                                              expectedRevision: nil)
        var query = RecipeQuery()
        query.text = "oup"
        let results = try await repo.fetchRecipes(query: query)
        var edited = try XCTUnwrap(results.first)
        XCTAssertNil(edited.originalJSON)
        edited.name = "Bean soup"
        let revised = try await repo.saveRecipe(edited, expectedRevision: edited.revisionID)
        let reloaded = try await repo.recipe(id: revised.id)
        XCTAssertEqual(reloaded?.originalJSON, archive)
        let date = try LocalDate(year: 2026, month: 11, day: 20)
        let meal = MealEntry(householdID: household.id, date: date, recipeID: revised.id, recipeTitleSnapshot: revised.name)
        do {
            _ = try await repo.saveMealPlan([.init(meal: meal, expectedRecipeRevision: saved.revisionID)])
            XCTFail("A draft referencing an older recipe revision was accepted")
        } catch DomainError.conflict { }
        let committed = try await repo.saveMealPlan([.init(meal: meal, expectedRecipeRevision: revised.revisionID)])
        XCTAssertEqual(committed.map(\.recipeID), [revised.id])
    }
}
