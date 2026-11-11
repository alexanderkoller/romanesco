import Foundation
import XCTest
@testable import SaffronKit

final class SQLiteRepositoryTests: XCTestCase {
    func testTypedRecipeSearchCoversIndexedFieldsUnicodeSubstringsAndShortPunctuationQueries() async throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }
        let repository = fixture.repository
        let household = try await repository.createHousehold(name: "Search")

        _ = try await repository.saveRecipe(
            Recipe(householdID: household.id, name: "Crème brûlée \"Spezial\""),
            expectedRevision: nil
        )
        _ = try await repository.saveRecipe(
            Recipe(householdID: household.id, name: "Zutatenfund", rawIngredients: "Tahini 100%_pur"),
            expectedRevision: nil
        )
        _ = try await repository.saveRecipe(
            Recipe(householdID: household.id, name: "Anweisung", directions: "Kurz karamellisieren"),
            expectedRevision: nil
        )
        _ = try await repository.saveRecipe(
            Recipe(householdID: household.id, name: "Kurzzeichen xy", notes: "notizsignal"),
            expectedRevision: nil
        )

        try await assertNames(["Crème brûlée \"Spezial\""], matching: "CREME", in: repository)
        try await assertNames(["Crème brûlée \"Spezial\""], matching: "ème brû", in: repository)
        try await assertNames(["Zutatenfund"], matching: "tahini", in: repository)
        try await assertNames(["Anweisung"], matching: "ramell", in: repository)
        try await assertNames(["Kurzzeichen xy"], matching: "xy", in: repository)
        try await assertNames(["Kurzzeichen xy"], matching: "x", in: repository)
        try await assertNames(["Zutatenfund"], matching: "%_", in: repository)
        try await assertNames(["Crème brûlée \"Spezial\""], matching: "\"", in: repository)
        let noteMatches = try await names(matching: "notizsignal", in: repository)
        XCTAssertTrue(noteMatches.isEmpty,
                      "Notes are not part of the documented recipe keyword index")
        await repository.closeSQLiteForTesting()
    }

    func testSearchIndexTracksUpdateDeleteRestoreAndRestart() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let databaseURL = directory.appendingPathComponent("store.sqlite")
        var repository: LocalRepository? = try LocalRepository(fileURL: databaseURL)
        let household = try await repository!.createHousehold(name: "Search lifecycle")
        var recipe = try await repository!.saveRecipe(
            Recipe(householdID: household.id, name: "Alter Suchbegriff"),
            expectedRevision: nil
        )

        try await assertNames(["Alter Suchbegriff"], matching: "Suchbegriff", in: repository!)
        recipe.name = "Neuer Marker"
        recipe = try await repository!.saveRecipe(recipe, expectedRevision: recipe.revisionID)
        try await assertNames([], matching: "Suchbegriff", in: repository!)
        try await assertNames(["Neuer Marker"], matching: "Marker", in: repository!)

        try await repository!.deleteRecipe(id: recipe.id)
        try await assertNames([], matching: "Marker", in: repository!)
        _ = try await repository!.restoreRecipe(id: recipe.id)
        try await assertNames(["Neuer Marker"], matching: "Marker", in: repository!)
        try await assertIntegrity(repository!)

        repository = nil
        let reopened = try LocalRepository(fileURL: databaseURL)
        try await assertNames(["Neuer Marker"], matching: "Marker", in: reopened)
        try await assertIntegrity(reopened)
        await reopened.closeSQLiteForTesting()
    }

    func testQueryPlansUseFTSAndMealDateIndex() async throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }

        let searchPlan = try await fixture.repository.sqliteSearchQueryPlan(for: "vanille")
            .joined(separator: " ").lowercased()
        XCTAssertTrue(searchPlan.contains("virtual table"), searchPlan)

        let shortSearchPlan = try await fixture.repository.sqliteSearchQueryPlan(for: "va")
            .joined(separator: " ").lowercased()
        XCTAssertTrue(shortSearchPlan.contains("recipe_search_short_by_gram"), shortSearchPlan)

        let mealPlan = try await fixture.repository.sqliteMealQueryPlan()
            .joined(separator: " ").lowercased()
        XCTAssertTrue(mealPlan.contains("meals_by_date"), mealPlan)
        XCTAssertFalse(mealPlan.contains("scan meals"), mealPlan)

        let shoppingPlan = try await fixture.repository.sqliteShoppingQueryPlan()
            .joined(separator: " ").lowercased()
        XCTAssertTrue(shoppingPlan.contains("shopping_items_visible"), shoppingPlan)
        XCTAssertFalse(shoppingPlan.contains("scan shopping_items"), shoppingPlan)
        try await assertIntegrity(fixture.repository)
        await fixture.repository.closeSQLiteForTesting()
    }

    func testApplicationRepositoryDeletesLegacyJSONAndStartsEmptySQLiteStore() async throws {
        let identifier = "sqlite-legacy-reset-\(UUID().uuidString)"
        let applicationSupport = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = applicationSupport
            .appendingPathComponent("Saffron", isDirectory: true)
            .appendingPathComponent("UITests", isDirectory: true)
            .appendingPathComponent(identifier, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let legacyURL = directory.appendingPathComponent("store-v1.json")
        let originalsURL = directory.appendingPathComponent("store-v1-originals", isDirectory: true)
        try JSONEncoder.storage.encode(StoreState.empty()).write(to: legacyURL)
        try FileManager.default.createDirectory(at: originalsURL, withIntermediateDirectories: true)
        try Data("obsolete".utf8).write(to: originalsURL.appendingPathComponent("source.json"))

        let repository = try LocalRepository.applicationRepository(storeIdentifier: identifier)
        let household = try await repository.currentHousehold()
        let recipes = try await repository.fetchRecipes(query: RecipeQuery())
        XCTAssertNil(household)
        XCTAssertTrue(recipes.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: originalsURL.path))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: directory.appendingPathComponent("store-v2.sqlite").path
        ))
        try await assertIntegrity(repository)
        await repository.closeSQLiteForTesting()
    }

    func testInvalidPortableRestoreIsAtomicAcrossRestart() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let databaseURL = directory.appendingPathComponent("store.sqlite")
        var repository: LocalRepository? = try LocalRepository(fileURL: databaseURL)
        let current = try await repository!.createHousehold(name: "Current")
        _ = try await repository!.saveRecipe(
            Recipe(householdID: current.id, name: "Keep me"),
            expectedRevision: nil
        )
        let outboxBefore = try await repository!.pendingMutations()

        let foreign = Household(name: "Foreign")
        let invalid = PortableHousehold(
            household: foreign,
            recipes: [Recipe(householdID: foreign.id, name: "Invalid", categoryIDs: [UUID()])],
            categories: [], shoppingItems: [], meals: []
        )
        do {
            try await repository!.restoreHousehold(invalid)
            XCTFail("Expected restore validation to fail")
        } catch { }

        let householdAfterFailure = try await repository!.currentHousehold()
        let outboxAfterFailure = try await repository!.pendingMutations()
        assertHouseholdEquivalent(householdAfterFailure, current)
        try await assertNames(["Keep me"], matching: "Keep", in: repository!)
        XCTAssertEqual(outboxAfterFailure, outboxBefore)
        repository = nil

        let reopened = try LocalRepository(fileURL: databaseURL)
        let reopenedHousehold = try await reopened.currentHousehold()
        let reopenedOutbox = try await reopened.pendingMutations()
        assertHouseholdEquivalent(reopenedHousehold, current)
        try await assertNames(["Keep me"], matching: "Keep", in: reopened)
        XCTAssertEqual(reopenedOutbox, outboxBefore)
        try await assertIntegrity(reopened)
        await reopened.closeSQLiteForTesting()
    }

    func testCorruptRemoteBatchRollsBackEveryMutationAndCanRetry() async throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }
        let source = InMemoryRepository()
        let household = try await source.createHousehold(name: "Remote")
        _ = try await source.saveRecipe(
            Recipe(householdID: household.id, name: "Remote recipe"),
            expectedRevision: nil
        )
        let pending = try await source.pendingMutations()
        let householdMutation = try XCTUnwrap(pending.first { $0.entityKind == .household })
        let recipeMutation = try XCTUnwrap(pending.first { $0.entityKind == .recipe })
        var corruptRecipeMutation = recipeMutation
        corruptRecipeMutation.payload = Data("not-json".utf8)

        do {
            try await fixture.repository.applyRemoteMutations([householdMutation, corruptRecipeMutation])
            XCTFail("Expected the corrupt mutation to roll back the entire remote batch")
        } catch { }
        let householdAfterFailure = try await fixture.repository.currentHousehold()
        let recipesAfterFailure = try await fixture.repository.fetchRecipes(query: RecipeQuery())
        XCTAssertNil(householdAfterFailure)
        XCTAssertTrue(recipesAfterFailure.isEmpty)

        try await fixture.repository.applyRemoteMutations([householdMutation, recipeMutation])
        let appliedHousehold = try await fixture.repository.currentHousehold()
        assertHouseholdEquivalent(appliedHousehold, household)
        try await assertNames(["Remote recipe"], matching: "Remote", in: fixture.repository)
        try await assertIntegrity(fixture.repository)
        await fixture.repository.closeSQLiteForTesting()
    }

    func testFutureSQLiteSchemaIsRejectedWithoutDowngrade() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let databaseURL = directory.appendingPathComponent("future.sqlite")
        let futureVersion = SQLiteSchema.currentVersion + 1
        do {
            let database = try SQLiteDatabase(url: databaseURL)
            try database.setUserVersion(futureVersion)
            database.close()
        }

        XCTAssertThrowsError(try LocalRepository(fileURL: databaseURL)) { error in
            guard case DomainError.unsupported = error else {
                return XCTFail("Expected unsupported schema error, got \(error)")
            }
        }
        let database = try SQLiteDatabase(url: databaseURL)
        XCTAssertEqual(try database.userVersion, futureVersion)
        database.close()
    }

    private func names(matching text: String, in repository: LocalRepository) async throws -> [String] {
        var query = RecipeQuery()
        query.text = text
        return try await repository.fetchRecipes(query: query).map(\.name)
    }

    private func assertNames(
        _ expected: [String],
        matching text: String,
        in repository: LocalRepository,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        let actual = try await names(matching: text, in: repository)
        XCTAssertEqual(actual, expected, file: file, line: line)
    }

    private func assertIntegrity(
        _ repository: LocalRepository,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        let valid = try await repository.sqliteIntegrityCheck()
        XCTAssertTrue(valid, file: file, line: line)
    }

    private func assertHouseholdEquivalent(
        _ actual: Household?,
        _ expected: Household,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let actual else {
            return XCTFail("Expected household \(expected.id)", file: file, line: line)
        }
        XCTAssertEqual(actual.id, expected.id, file: file, line: line)
        XCTAssertEqual(actual.name, expected.name, file: file, line: line)
        XCTAssertEqual(actual.defaultListID, expected.defaultListID, file: file, line: line)
    }

    private func assertMutationsEquivalent(
        _ actual: [Mutation],
        _ expected: [Mutation],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(actual.count, expected.count, file: file, line: line)
        for (actual, expected) in zip(actual, expected) {
            XCTAssertEqual(actual.id, expected.id, file: file, line: line)
            XCTAssertEqual(actual.householdID, expected.householdID, file: file, line: line)
            XCTAssertEqual(actual.entityKind, expected.entityKind, file: file, line: line)
            XCTAssertEqual(actual.entityID, expected.entityID, file: file, line: line)
            XCTAssertEqual(actual.fieldGroup, expected.fieldGroup, file: file, line: line)
            XCTAssertEqual(actual.payload, expected.payload, file: file, line: line)
            XCTAssertEqual(actual.logicalCounter, expected.logicalCounter, file: file, line: line)
            XCTAssertEqual(actual.deviceID, expected.deviceID, file: file, line: line)
            XCTAssertEqual(actual.schemaVersion, expected.schemaVersion, file: file, line: line)
        }
    }

    private func makeFixture() throws -> (repository: LocalRepository, cleanup: () -> Void) {
        let directory = temporaryDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return (
            try LocalRepository(fileURL: directory.appendingPathComponent("store.sqlite")),
            { try? FileManager.default.removeItem(at: directory) }
        )
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("SaffronSQLiteTests-\(UUID().uuidString)", isDirectory: true)
    }

}
