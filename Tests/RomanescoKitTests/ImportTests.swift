import XCTest
@testable import RomanescoKit

final class ImportTests: XCTestCase {
    func testImportRunIdentityIsStableForRetryAndChangesWithSource() {
        let source = Data("same archive bytes".utf8)
        let householdID = UUID()
        XCTAssertEqual(importRunID(for: source, householdID: householdID), importRunID(for: source, householdID: householdID))
        XCTAssertNotEqual(importRunID(for: source, householdID: householdID), importRunID(for: Data("changed archive bytes".utf8), householdID: householdID))
        XCTAssertNotEqual(importRunID(for: source, householdID: householdID), importRunID(for: source, householdID: UUID()))
    }

    func testLibraryImportRollsBackCategoriesAndRecipesTogetherThenSameRunCanRetry() async throws {
        let repository = InMemoryRepository()
        let household = try await repository.createHousehold(name: "Atomic import")
        let category = RecipeCategory(householdID: household.id, name: "Suppen")
        let invalid = Recipe(householdID: household.id, name: "   ", categoryIDs: [category.id])
        let runID = UUID()

        do {
            _ = try await repository.importLibrary(recipes: [invalid], categories: [category], runID: runID)
            XCTFail("An invalid recipe must reject the complete library transaction")
        } catch let error as DomainError {
            guard case .validation = error else { return XCTFail("Unexpected error: \(error)") }
        }
        let categoriesAfterFailure = try await repository.fetchCategories()
        let recipesAfterFailure = try await repository.fetchRecipes(query: RecipeQuery())
        XCTAssertTrue(categoriesAfterFailure.isEmpty)
        XCTAssertTrue(recipesAfterFailure.isEmpty)

        let valid = Recipe(householdID: household.id, name: "Kartoffelsuppe", categoryIDs: [category.id])
        let result = try await repository.importLibrary(recipes: [valid], categories: [category], runID: runID)
        XCTAssertEqual(result, ImportCommitResult(created: 1))
        let categoriesAfterRetry = try await repository.fetchCategories()
        let recipesAfterRetry = try await repository.fetchRecipes(query: RecipeQuery())
        XCTAssertEqual(categoriesAfterRetry.map(\.name), ["Suppen"])
        XCTAssertEqual(recipesAfterRetry.map(\.name), ["Kartoffelsuppe"])
    }

    func testCompletedLibraryImportIsDurablyIdempotentAcrossRestart() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RomanescoImport-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("store.json")
        let repository = try LocalRepository(fileURL: file)
        let household = try await repository.createHousehold(name: "Durable import")
        let category = RecipeCategory(householdID: household.id, name: "Alltag")
        let recipe = Recipe(householdID: household.id, name: "Brot", categoryIDs: [category.id])
        let runID = importRunID(for: Data("paprika archive".utf8), householdID: household.id)

        let first = try await repository.importLibrary(recipes: [recipe], categories: [category], runID: runID)
        XCTAssertEqual(first, ImportCommitResult(created: 1))

        let reopened = try LocalRepository(fileURL: file)
        let retried = try await reopened.importLibrary(recipes: [recipe], categories: [category], runID: runID)
        let categories = try await reopened.fetchCategories()
        let recipes = try await reopened.fetchRecipes(query: RecipeQuery())
        XCTAssertEqual(retried, ImportCommitResult(skipped: 1))
        XCTAssertEqual(categories.count, 1)
        XCTAssertEqual(recipes.count, 1)
    }

    func testPlainTextImportPreservesUnclassifiedText() {
        let recipe = PlainTextRecipeParser.parse("Kuchen\nEine Einleitung\nZutaten:\n1 Ei\nZubereitung:\nRühren", householdID: UUID())
        XCTAssertEqual(recipe.name, "Kuchen")
        XCTAssertEqual(recipe.rawIngredients, "1 Ei")
        XCTAssertEqual(recipe.directions, "Rühren")
        XCTAssertEqual(recipe.notes, "Eine Einleitung")
    }

    func testDirectionFormattingSeparatesStepsAndNormalizesExistingGaps() {
        XCTAssertEqual(
            RecipeDirectionFormatting.withBlankLines("Erster Schritt\r\nZweiter Schritt\n\n\n Dritter Schritt "),
            "Erster Schritt\n\nZweiter Schritt\n\nDritter Schritt"
        )
        XCTAssertEqual(RecipeDirectionFormatting.withBlankLines(" \n\r\n "), "")
    }

    func testRecipeDurationFormattingHandlesJSONLDAndPreservesFreeText() {
        let german = Locale(identifier: "de_DE")
        XCTAssertEqual(RecipeDurationFormatting.storageText(" pt4h30m "), "PT4H30M")
        XCTAssertEqual(RecipeDurationFormatting.durationSeconds("PT4H30M"), 16_200)
        XCTAssertEqual(RecipeDurationFormatting.displayText("PT4H0M", locale: german), "4 Std.")
        XCTAssertEqual(RecipeDurationFormatting.displayText("PT0H30M", locale: german), "30 Min.")
        XCTAssertEqual(RecipeDurationFormatting.displayText("PT4H30M", locale: german), "4 Std., 30 Min.")
        XCTAssertEqual(RecipeDurationFormatting.displayText("P1DT2H5M", locale: german), "1 Tg., 2 Std. und 5 Min.")
        XCTAssertEqual(RecipeDurationFormatting.displayText("10 minutes", locale: german), "10 Min.")
        XCTAssertEqual(RecipeDurationFormatting.displayText("1 hour and 30 minutes", locale: german), "1 Std., 30 Min.")
        XCTAssertEqual(RecipeDurationFormatting.displayText("10 Minuten", locale: Locale(identifier: "en_US")), "10 min")
        XCTAssertEqual(RecipeDurationFormatting.displayText("ca. 45 Minuten", locale: german), "ca. 45 Minuten")
        XCTAssertEqual(RecipeDurationFormatting.storageText("10 minutes"), "10 minutes")
    }

    func testJSONLDGraphAndSections() throws {
        let html = #"<script type="application/ld+json">{"@graph":[{"@type":"Recipe","name":"Test","description":"Werblicher Vorspann","prepTime":"PT4H0M","cookTime":"PT0H30M","totalTime":"PT4H30M","recipeIngredient":["1 Ei"],"recipeInstructions":[{"@type":"HowToSection","itemListElement":[{"@type":"HowToStep","text":"Rühren"}]}]}]}</script>"#
        let values = try JSONLDRecipeParser.recipes(in: html, householdID: UUID(), sourceURL: URL(string: "https://example.com/r")!)
        XCTAssertEqual(values.count, 1)
        XCTAssertEqual(values[0].recipe.directions, "Rühren")
        XCTAssertTrue(values[0].recipe.descriptionText.isEmpty)
        XCTAssertEqual(values[0].recipe.prepTimeText, "PT4H0M")
        XCTAssertEqual(values[0].recipe.cookTimeText, "PT0H30M")
        XCTAssertEqual(values[0].recipe.totalTimeText, "PT4H30M")
    }

    func testPaprikaMappingAndJPEGHash() throws {
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xD9])
        let json: [[String: Any]] = [["uid": "one", "name": "Äpfel", "ingredients": "1 Apfel", "directions": "Essen", "categories": ["Obst"], "photo": "a.jpg", "photo_data": jpeg.base64EncodedString()]]
        let data = try JSONSerialization.data(withJSONObject: json)
        let result = try PaprikaImporter.decodeJSON(data, household: Household(name: "Test"))
        XCTAssertEqual(result.recipes.count, 1)
        XCTAssertEqual(result.categories.map(\.name), ["Obst"])
        XCTAssertEqual(result.photoDataByHash.count, 1)
        XCTAssertEqual(result.recipes[0].photos.count, 1)
    }

    func testPrivatePaprikaExportWhenPresent() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("recipes-json/all-recipes.json")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Private migration fixture is not present.") }
        let household = Household(name: "Migration")
        let result = try PaprikaImporter.decodeJSON(Data(contentsOf: url), household: household)
        XCTAssertEqual(result.recipes.count, 496)
        XCTAssertEqual(result.recipes.flatMap(\.photos).count, 379)
        XCTAssertEqual(result.recipes.first(where: { $0.name == "3 - Minuten - Brot" })?.rawIngredients.contains("Würfel Hefe"), true)
        XCTAssertTrue(result.recipes.allSatisfy { !$0.name.isEmpty && $0.householdID == household.id })
    }

    func testPrivatePaprikaExportCommitsIdempotentlyWhenPresent() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("recipes-json/all-recipes.json")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Private migration fixture is not present.") }
        let repository = InMemoryRepository()
        let household = try await repository.createHousehold(name: "Migration")
        let library = try PaprikaImporter.decodeJSON(Data(contentsOf: url), household: household)
        for category in library.categories { _ = try await repository.saveCategory(category) }
        let first = try await repository.importRecipes(library.recipes, runID: UUID())
        let second = try await repository.importRecipes(library.recipes, runID: UUID())
        let stored = try await repository.fetchRecipes(query: RecipeQuery())
        XCTAssertEqual(first.created, 496)
        XCTAssertEqual(second.skipped, 496)
        XCTAssertEqual(stored.count, 496)
    }

    func testPrivatePaprikaArchiveWhenPresent() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let candidates = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "paprikarecipes" }
        guard let url = candidates.first else { throw XCTSkip("Private Paprika archive is not present.") }
        let result = try PaprikaArchiveImporter.decode(Data(contentsOf: url), household: Household(name: "Archive"))
        XCTAssertEqual(result.recipes.count, 496)
        XCTAssertEqual(result.recipes.flatMap(\.photos).count, 379)
    }
}
