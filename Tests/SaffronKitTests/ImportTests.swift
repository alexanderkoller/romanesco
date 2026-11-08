import XCTest
@testable import SaffronKit

final class ImportTests: XCTestCase {
    func testPlainTextImportPreservesUnclassifiedText() {
        let recipe = PlainTextRecipeParser.parse("Kuchen\nEine Einleitung\nZutaten:\n1 Ei\nZubereitung:\nRühren", householdID: UUID())
        XCTAssertEqual(recipe.name, "Kuchen")
        XCTAssertEqual(recipe.rawIngredients, "1 Ei")
        XCTAssertEqual(recipe.directions, "Rühren")
        XCTAssertEqual(recipe.notes, "Eine Einleitung")
    }

    func testJSONLDGraphAndSections() throws {
        let html = #"<script type="application/ld+json">{"@graph":[{"@type":"Recipe","name":"Test","recipeIngredient":["1 Ei"],"recipeInstructions":[{"@type":"HowToSection","itemListElement":[{"@type":"HowToStep","text":"Rühren"}]}]}]}</script>"#
        let values = try JSONLDRecipeParser.recipes(in: html, householdID: UUID(), sourceURL: URL(string: "https://example.com/r")!)
        XCTAssertEqual(values.count, 1)
        XCTAssertEqual(values[0].directions, "Rühren")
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
