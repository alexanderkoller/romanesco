import XCTest
@testable import RomanescoKit

final class ShowcaseLibraryTests: XCTestCase {
    private func makeStore() throws -> (URL, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return (directory, directory.appendingPathComponent("store.sqlite"))
    }

    private let weekStart = try! LocalDate(year: 2026, month: 12, day: 12)

    func testInstallFillsEveryScreenAndSurvivesRestartWithoutDuplicating() async throws {
        let (directory, url) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = try LocalRepository(fileURL: url)
        let installed = try await ShowcaseLibrary.install(into: first, weekStart: weekStart)
        XCTAssertTrue(installed)

        let reopened = try LocalRepository(fileURL: url)
        let again = try await ShowcaseLibrary.install(into: reopened, weekStart: weekStart)
        XCTAssertFalse(again, "A second launch must not add a second copy")

        let recipes = try await reopened.fetchRecipes(query: RecipeQuery())
        XCTAssertEqual(recipes.count, ShowcaseLibrary.dishes.count)
        XCTAssertEqual(Set(recipes.map(\.name)).count, recipes.count, "Recipe names must be unique")
        let categories = try await reopened.fetchCategories()
        XCTAssertEqual(categories.map(\.name).sorted(), ShowcaseLibrary.categoryNames.sorted())
        for category in categories {
            XCTAssertGreaterThanOrEqual(recipes.filter { $0.categoryIDs.contains(category.id) }.count, 3,
                                        "Category \(category.name) should filter to a useful list")
        }

        let calendar = Calendar.current
        let weekEnd = LocalDate(calendar.date(byAdding: .day, value: 6, to: weekStart.date(in: calendar))!, calendar: calendar)
        let meals = try await reopened.fetchMeals(from: weekStart, through: weekEnd)
        XCTAssertEqual(meals.count, ShowcaseLibrary.weekPlan.count)
        XCTAssertEqual(Set(meals.map(\.date)).count, 7, "Every day of the visible week has a meal")
        XCTAssertTrue(meals.allSatisfy { $0.recipeID != nil }, "Planned meals link to recipes")

        let items = try await reopened.fetchShoppingItems()
        XCTAssertGreaterThanOrEqual(items.count, 20)
        XCTAssertGreaterThanOrEqual(Set(items.map(\.aisle)).count, 5, "The list should show several aisle groups")
        XCTAssertEqual(items.filter(\.purchased).count, ShowcaseLibrary.purchasedShoppingItems.count)
        XCTAssertFalse(items.contains { ["Salz", "Pfeffer"].contains($0.displayText) },
                       "Pantry staples are deliberately left off the list")
    }

    func testShoppingItemsLandInRealAisles() async throws {
        let (directory, url) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = try LocalRepository(fileURL: url)
        try await ShowcaseLibrary.install(into: repository, weekStart: weekStart)
        let misc = try await repository.fetchShoppingItems().filter { $0.aisle == .other }.map(\.displayText)
        XCTAssertEqual(misc, [], "Screenshots should not show items stranded in Verschiedenes")
    }

    func testContentIsWellFormed() throws {
        for dish in ShowcaseLibrary.dishes {
            XCTAssertNoThrow(try Recipe(householdID: UUID(), name: dish.name, rating: dish.rating).validated())
            XCTAssertFalse(dish.ingredients.isEmpty, dish.name)
            XCTAssertGreaterThanOrEqual(dish.steps.count, 3, dish.name)
            XCTAssertTrue(dish.category.allSatisfy(ShowcaseLibrary.categoryNames.contains), dish.name)
            for duration in [dish.prep, dish.cook] where !duration.isEmpty {
                XCTAssertTrue(duration.hasPrefix("PT"), "\(dish.name): durations are stored as ISO-8601")
            }
        }
        for entry in ShowcaseLibrary.weekPlan {
            XCTAssertTrue(ShowcaseLibrary.dishes.contains { $0.name == entry.dish }, entry.dish)
            XCTAssertTrue((0...6).contains(entry.day))
        }
    }

    func testCupRecipesConvertToGramsAndShowcaseTheReviewFlag() {
        let cupLines = ShowcaseLibrary.dishes.flatMap(\.ingredients).filter { $0.contains(" cup") }
        XCTAssertGreaterThanOrEqual(cupLines.count, 8, "The showcase should demonstrate cup conversion")
        let displays = cupLines.map { ($0, IngredientMeasurementFormatter.display($0, system: .metric)) }
        for (line, display) in displays {
            XCTAssertFalse(display.text.contains("cup"), "\(line) → \(display.text)")
        }
        let reviewed = displays.filter { $0.1.review != nil }.map(\.0)
        // "melted butter" / "butter, softened" are broad matches, so the app flags them for
        // review; that is the uncertain-conversion feature the showcase should show, but
        // only on a few lines.
        XCTAssertFalse(reviewed.isEmpty, "At least one line should show the review flag")
        XCTAssertLessThanOrEqual(reviewed.count, 2, "Too many flags would clutter screenshots: \(reviewed)")
    }
}
