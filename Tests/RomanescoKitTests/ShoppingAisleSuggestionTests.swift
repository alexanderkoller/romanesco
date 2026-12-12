import XCTest
@testable import RomanescoKit

final class ShoppingAisleSuggestionTests: XCTestCase {
    private let earlier = Date(timeIntervalSinceReferenceDate: 1_000)
    private let later = Date(timeIntervalSinceReferenceDate: 2_000)

    func testRecipeLineAndManualEntryShareRememberedCategory() {
        let history = [ShoppingAisleSuggestion.Occurrence(text: "2 Zwiebeln, gewürfelt", aisle: .chilled, updatedAt: earlier)]
        XCTAssertEqual(ShoppingAisleSuggestion.preferredAisle(for: "Zwiebel", history: history), .chilled)
        XCTAssertEqual(ShoppingAisleSuggestion.preferredAisle(for: "1 große Zwiebel (rot)", history: history), .chilled)
        XCTAssertEqual(ShoppingAisleSuggestion.preferredAisle(for: "3 frische Zwiebeln", history: history), .chilled)
    }

    func testNewestExactChoiceWinsOverOlderOne() {
        let history = [
            ShoppingAisleSuggestion.Occurrence(text: "Tomaten", aisle: .produce, updatedAt: later),
            ShoppingAisleSuggestion.Occurrence(text: "500 g Tomaten", aisle: .pantry, updatedAt: earlier)
        ]
        XCTAssertEqual(ShoppingAisleSuggestion.preferredAisle(for: "Tomate", history: history), .produce)
        XCTAssertEqual(ShoppingAisleSuggestion.preferredAisle(for: "Tomate", history: history.reversed()), .produce,
                       "Recency, not history order, decides")
    }

    func testDeliberateUserChoiceBeatsKeywordDefault() {
        let history = [ShoppingAisleSuggestion.Occurrence(text: "Hafermilch", aisle: .beverages, updatedAt: earlier)]
        XCTAssertEqual(ShoppingAisleSuggestion.preferredAisle(for: "1 l Hafermilch", history: history), .beverages)
    }

    func testAutomaticOtherDoesNotHideKeywordDefault() {
        let history = [ShoppingAisleSuggestion.Occurrence(text: "Karotten", aisle: .other, updatedAt: earlier)]
        XCTAssertEqual(ShoppingAisleSuggestion.preferredAisle(for: "Karotten", history: history), .produce)
        let unknown = [ShoppingAisleSuggestion.Occurrence(text: "Grünkernschrot", aisle: .other, updatedAt: earlier)]
        XCTAssertEqual(ShoppingAisleSuggestion.preferredAisle(for: "Grünkernschrot", history: unknown), .other)
    }

    func testHeadNounMemoryDoesNotOverrideAConfidentKeyword() {
        let milk = [ShoppingAisleSuggestion.Occurrence(text: "Milch", aisle: .dairy, updatedAt: earlier)]
        XCTAssertEqual(ShoppingAisleSuggestion.preferredAisle(for: "1 Dose Kokosmilch", history: milk), .pantry)
        let unknown = [ShoppingAisleSuggestion.Occurrence(text: "Grünkernschrot", aisle: .pantry, updatedAt: earlier)]
        XCTAssertEqual(ShoppingAisleSuggestion.preferredAisle(for: "feiner Grünkernschrot", history: unknown), .pantry)
    }

    func testKeywordDefaultsCoverGermanAndEnglishAndPreferLongestMatch() {
        let cases: [(String, Aisle)] = [
            ("2 Äpfel", .produce), ("3 cloves garlic, minced", .produce), ("1 Bund Petersilie", .produce),
            ("200 g Vollmilchschokolade", .pantry), ("400 ml Kokosmilch", .pantry), ("1 EL Olivenöl", .pantry),
            ("2 EL Tomatenmark", .pantry), ("1 TL Paprikapulver", .pantry),
            ("1 rote Paprika", .produce), ("250 g Quark", .dairy), ("2 eggs", .dairy), ("6 Eier", .dairy),
            ("1 eggplant", .produce), ("500 g Hähnchenbrust", .meatFish), ("1 Dose Thunfisch", .pantry),
            ("4 Brötchen", .bakery), ("1 Flasche Rotwein", .beverages), ("Zahnpasta", .drugstore),
            ("Küchenrolle", .household), ("Kaffeefilter", .household), ("Kaffee", .beverages),
            ("2 cups flour", .pantry)
        ]
        for (text, aisle) in cases {
            XCTAssertEqual(ShoppingAisleSuggestion.preferredAisle(for: text, history: []), aisle, text)
        }
        XCTAssertNil(ShoppingAisleSuggestion.keywordAisle(for: "Grünkernschrot"))
        XCTAssertNil(ShoppingAisleSuggestion.keywordAisle(for: "  "))
    }

    func testMalformedInputFallsBackToOther() {
        XCTAssertEqual(ShoppingAisleSuggestion.preferredAisle(for: "", history: []), .other)
        XCTAssertEqual(ShoppingAisleSuggestion.preferredAisle(for: "1/2", history: []), .other)
        XCTAssertEqual(ShoppingAisleSuggestion.matchKey(", gewürfelt"), "")
        let junk = [ShoppingAisleSuggestion.Occurrence(text: "", aisle: .frozen, updatedAt: later)]
        XCTAssertEqual(ShoppingAisleSuggestion.preferredAisle(for: "", history: junk), .other,
                       "An empty item must not inherit an empty earlier item's category")
    }

    func testSQLiteRepositoryRemembersAcrossRestartAndClearing() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("store.sqlite")
        let first = try LocalRepository(fileURL: url)
        let household = try await first.createHousehold(name: "Test")
        let recipe = try await first.saveRecipe(
            Recipe(householdID: household.id, name: "Suppe", rawIngredients: "2 Zwiebeln, gewürfelt"),
            expectedRevision: nil
        )
        var item = try await first.addIngredients(
            recipe: recipe,
            selections: recipe.ingredientLines.map { IngredientSelection(line: $0) },
            multiplier: 1,
            batchID: UUID()
        )[0]
        XCTAssertEqual(item.aisle, .produce, "Keyword default for a new ingredient")
        item.aisle = .chilled
        item.purchased = true
        item = try await first.saveShoppingItem(item)
        try await first.clearPurchased(itemIDs: [item.id])

        let reopened = try LocalRepository(fileURL: url)
        let manual = try await reopened.addManualShoppingItem("Zwiebel")
        XCTAssertEqual(manual.aisle, .chilled)
    }

    func testIndexedHistoryRecordsLinesAddedDuringTheSameOperation() {
        var history = ShoppingAisleSuggestion.History([
            .init(text: "Grünkernschrot", aisle: .pantry, updatedAt: earlier)
        ])
        XCTAssertEqual(history.preferredAisle(for: "feiner Grünkernschrot"), .pantry, "Head noun without a keyword")
        history.record(.init(text: "200 g Grünkernschrot", aisle: .bakery, updatedAt: later))
        XCTAssertEqual(history.preferredAisle(for: "Grünkernschrot"), .bakery, "A newer recorded line wins")
        history.record(.init(text: "Grünkernschrot", aisle: .frozen, updatedAt: Date(timeIntervalSinceReferenceDate: 0)))
        XCTAssertEqual(history.preferredAisle(for: "Grünkernschrot"), .bakery, "Recency, not record order, decides")
        history.record(.init(text: ", gehackt", aisle: .frozen, updatedAt: later))
        XCTAssertEqual(history.preferredAisle(for: ""), .other, "Lines without an ingredient are not remembered")
    }

    func testAddingARecipeParsesALargeHistoryOncePerBatch() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let repository = try LocalRepository(fileURL: directory.appendingPathComponent("store.sqlite"))
        let household = try await repository.createHousehold(name: "Test")
        let filler = try await repository.saveRecipe(
            Recipe(householdID: household.id, name: "Vorrat",
                   rawIngredients: (0..<400).map { "\($0 % 5 + 1) EL Zutat Nummer \($0), fein gehackt" }.joined(separator: "\n")),
            expectedRevision: nil
        )
        for _ in 0..<3 {
            _ = try await repository.addIngredients(
                recipe: filler, selections: filler.ingredientLines.map { IngredientSelection(line: $0) },
                multiplier: 1, batchID: UUID()
            )
        }
        let recipe = try await repository.saveRecipe(
            Recipe(householdID: household.id, name: "Eintopf",
                   rawIngredients: (0..<40).map { "\($0 + 1) Stück Gemüse Sorte \($0)" }.joined(separator: "\n")),
            expectedRevision: nil
        )
        let start = Date()
        let added = try await repository.addIngredients(
            recipe: recipe, selections: recipe.ingredientLines.map { IngredientSelection(line: $0) },
            multiplier: 1, batchID: UUID()
        )
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertEqual(added.count, 40)
        // Re-parsing 1,200 history rows for each of 40 lines took well over a second in
        // debug builds; parsing them once per batch takes a few tens of milliseconds.
        XCTAssertLessThan(elapsed, 0.5, "History must be parsed once per batch, not once per line")
    }

    func testCoreDataRepositoryRemembersAcrossRestart() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Ensembles/collection.sqlite")
        do {
            let first = try CoreDataRecipeRepository(storeURL: url)
            _ = try await first.createHousehold(name: "Test")
            var item = try await first.addManualShoppingItem("3 Karotten")
            item.aisle = .frozen
            _ = try await first.saveShoppingItem(item)
        }
        let reopened = try CoreDataRecipeRepository(storeURL: url)
        let repeated = try await reopened.addManualShoppingItem("Karotte, geraspelt")
        XCTAssertEqual(repeated.aisle, .frozen)
    }
}

final class RecipeCookingScaleMemoryTests: XCTestCase {
    private let recipe = UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!
    private let other = UUID(uuidString: "00000000-0000-0000-0000-0000000000A2")!
    private let start = Date(timeIntervalSinceReferenceDate: 10_000)

    func testScaleIsKeptPerRecipeAndSurvivesEncoding() throws {
        var memory = RecipeCookingScaleMemory()
        XCTAssertEqual(memory.multiplier(for: recipe, now: start), 1)
        memory.setMultiplier(1.5, for: recipe, now: start)
        memory.setPlannedMultiplier(Decimal(string: "0.75")!, for: other, now: start)

        let restored = try JSONDecoder().decode(
            RecipeCookingScaleMemory.self,
            from: JSONEncoder().encode(memory)
        )
        XCTAssertEqual(restored.multiplier(for: recipe, now: start.addingTimeInterval(60)), 1.5)
        XCTAssertEqual(restored.multiplier(for: other, now: start.addingTimeInterval(60)), 0.75)
    }

    func testScaleExpiresAndClockSkewDoesNotKeepItAlive() {
        var memory = RecipeCookingScaleMemory()
        memory.setMultiplier(2, for: recipe, now: start)
        XCTAssertEqual(memory.multiplier(for: recipe, now: start.addingTimeInterval(RecipeCookingScaleMemory.lifetime - 1)), 2)
        XCTAssertEqual(memory.multiplier(for: recipe, now: start.addingTimeInterval(RecipeCookingScaleMemory.lifetime)), 1)
        XCTAssertEqual(memory.multiplier(for: recipe, now: start.addingTimeInterval(-3_600)), 1)
    }

    func testResetToOneAndInvalidValuesAreNormalized() {
        var memory = RecipeCookingScaleMemory()
        memory.setMultiplier(1.5, for: recipe, now: start)
        memory.setMultiplier(1, for: recipe, now: start)
        XCTAssertEqual(memory, RecipeCookingScaleMemory(), "Returning to 1 must not leave an entry behind")
        memory.setMultiplier(.nan, for: recipe, now: start)
        XCTAssertEqual(memory.multiplier(for: recipe, now: start), 1)
        memory.setMultiplier(500, for: recipe, now: start)
        XCTAssertEqual(memory.multiplier(for: recipe, now: start), RecipeCookingScaleMemory.range.upperBound)
        memory.setMultiplier(-3, for: recipe, now: start)
        XCTAssertEqual(memory.multiplier(for: recipe, now: start), RecipeCookingScaleMemory.range.lowerBound)
    }

    func testExpiredEntriesArePrunedOnWrite() {
        var memory = RecipeCookingScaleMemory()
        memory.setMultiplier(1.5, for: recipe, now: start)
        let later = start.addingTimeInterval(RecipeCookingScaleMemory.lifetime + 1)
        memory.setMultiplier(2, for: other, now: later)
        var expected = RecipeCookingScaleMemory()
        expected.setMultiplier(2, for: other, now: later)
        XCTAssertEqual(memory, expected)
    }
}
