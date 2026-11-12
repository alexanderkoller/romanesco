import Foundation
import XCTest
@testable import RomanescoKit

/// Crosses repository boundaries deliberately: these tests compare the SQLite
/// implementation with the in-memory semantic oracle, close and reopen real
/// databases, and retry reordered synchronization work.
final class SQLiteIntegrationAdversarialTests: XCTestCase {
    func testRichOperationSequenceMatchesInMemoryAndSurvivesRestart() async throws {
        let directory = temporaryDirectory("differential")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let databaseURL = directory.appendingPathComponent("store.sqlite")

        let household = Household(
            id: fixedID(1),
            name: "Differential",
            defaultListID: fixedID(2),
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let emptyBackup = PortableHousehold(
            exportedAt: Date(timeIntervalSince1970: 1_700_000_001),
            household: household,
            recipes: [], categories: [], shoppingItems: [], meals: []
        )
        let memory = InMemoryRepository()
        var sqlite: LocalRepository? = try LocalRepository(fileURL: databaseURL)
        try await memory.restoreHousehold(emptyBackup)
        try await sqlite!.restoreHousehold(emptyBackup)
        try await memory.acknowledgeMutations(Set(try await memory.pendingMutations().map(\.id)))
        try await sqlite!.acknowledgeMutations(Set(try await sqlite!.pendingMutations().map(\.id)))

        let memoryResults = try await exerciseRichSequence(memory, household: household)
        let sqliteResults = try await exerciseRichSequence(sqlite!, household: household)
        XCTAssertEqual(sqliteResults, memoryResults)
        let memoryOriginal = try await memory.recipe(id: fixedID(12))?.originalJSON
        let sqliteOriginal = try await sqlite!.recipe(id: fixedID(12))?.originalJSON
        let memoryImportedOriginal = try await memory.recipe(id: fixedID(16))?.originalJSON
        let sqliteImportedOriginal = try await sqlite!.recipe(id: fixedID(16))?.originalJSON
        XCTAssertEqual(sqliteOriginal, memoryOriginal)
        XCTAssertEqual(sqliteImportedOriginal, memoryImportedOriginal)
        let memoryExportOriginals = Dictionary(uniqueKeysWithValues:
            try await memory.exportHousehold().recipes.compactMap { recipe in
                recipe.originalJSON.map { (recipe.id, $0) }
            }
        )
        let sqliteExportOriginals = Dictionary(uniqueKeysWithValues:
            try await sqlite!.exportHousehold().recipes.compactMap { recipe in
                recipe.originalJSON.map { (recipe.id, $0) }
            }
        )
        XCTAssertEqual(sqliteExportOriginals, memoryExportOriginals)

        let expected = try await semanticSnapshot(memory)
        let sqliteSnapshot = try await semanticSnapshot(sqlite!)
        XCTAssertEqual(sqliteSnapshot, expected)
        let pendingBeforeRestart = try await mutationSummary(sqlite!)
        let memoryMutationSummary = try await mutationSummary(memory)
        XCTAssertEqual(pendingBeforeRestart, memoryMutationSummary)
        let integrityBeforeRestart = try await sqlite!.sqliteIntegrityCheck()
        XCTAssertTrue(integrityBeforeRestart)

        await sqlite!.closeSQLiteForTesting()
        sqlite = nil
        let reopened = try LocalRepository(fileURL: databaseURL)
        let reopenedSnapshot = try await semanticSnapshot(reopened)
        let reopenedMutationSummary = try await mutationSummary(reopened)
        let reopenedIntegrity = try await reopened.sqliteIntegrityCheck()
        let reopenedOriginal = try await reopened.recipe(id: fixedID(12))?.originalJSON
        XCTAssertEqual(reopenedSnapshot, expected)
        XCTAssertEqual(reopenedMutationSummary, pendingBeforeRestart)
        XCTAssertEqual(reopenedOriginal, memoryOriginal)
        XCTAssertTrue(reopenedIntegrity)
        await reopened.closeSQLiteForTesting()
    }

    func testGeneratedSearchCorpusMatchesInMemoryAcrossIndexUpdatesAndDeletes() async throws {
        let directory = temporaryDirectory("search-differential")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let databaseURL = directory.appendingPathComponent("store.sqlite")
        let household = Household(id: fixedID(100), name: "Search", defaultListID: fixedID(101))
        let portable = PortableHousehold(household: household, recipes: [], categories: [], shoppingItems: [], meals: [])
        let memory = InMemoryRepository()
        let sqlite = try LocalRepository(fileURL: databaseURL)
        try await memory.restoreHousehold(portable)
        try await sqlite.restoreHousehold(portable)

        let corpus: [(String, String, String)] = [
            ("Crème brûlée", "Vanille-Zucker 100%", "Langsam karamellisieren"),
            ("Jalapeño & Limette", "½ TL Salz", "Rühren, dann ruhen."),
            ("Sushi 👩‍🍳", "Reis\nNori", "Fest rollen"),
            ("Ｔｏｆｕ Bowl", "Miso_Paste", "cross-width probe"),
            ("Straße nach Rom", "Öl", "Anbraten"),
            ("Quote \"special\"", "A+B", "(vorsichtig)"),
            ("Καλημέρα", "φέτα", "ψήσιμο"),
            ("Київський торт", "горіхи", "збити"),
            ("東京ラーメン", "味噌", "煮込む"),
            ("Emoji 🥕🥔", "🧄", "🔥"),
        ]
        var memoryRecipes: [EntityID: Recipe] = [:]
        var sqliteRecipes: [EntityID: Recipe] = [:]
        for (offset, item) in corpus.enumerated() {
            let value = Recipe(
                id: fixedID(200 + offset), householdID: household.id,
                name: item.0, rawIngredients: item.1, directions: item.2,
                rating: offset.isMultiple(of: 2) ? 5 : 0,
                createdAt: Date(timeIntervalSince1970: Double(1_700_001_000 + offset)),
                updatedAt: Date(timeIntervalSince1970: Double(1_700_001_000 + offset))
            )
            memoryRecipes[value.id] = try await memory.saveRecipe(value, expectedRevision: nil)
            sqliteRecipes[value.id] = try await sqlite.saveRecipe(value, expectedRevision: nil)
        }

        let probes = [
            "", "c", "CR", "creme", "ème brû", "%", "100%", "jalapeno", "½",
            "👩‍🍳", "🥕🥔", "tofu", "Ｔｏ", "STRASSE", "\"special\"", "A+B",
            "φέ", "Київ", "東京", "味噌", "🔥", "not-present"
        ]
        for probe in probes {
            try await assertSearchEquivalent(probe, memory: memory, sqlite: sqlite)
        }

        let firstID = fixedID(200)
        var memoryFirst = try XCTUnwrap(memoryRecipes[firstID])
        memoryFirst.name = "Renamed saffron marker"
        memoryRecipes[firstID] = try await memory.saveRecipe(memoryFirst, expectedRevision: memoryFirst.revisionID)
        var sqliteFirst = try XCTUnwrap(sqliteRecipes[firstID])
        sqliteFirst.name = "Renamed saffron marker"
        sqliteRecipes[firstID] = try await sqlite.saveRecipe(sqliteFirst, expectedRevision: sqliteFirst.revisionID)
        try await memory.deleteRecipe(id: fixedID(201))
        try await sqlite.deleteRecipe(id: fixedID(201))

        for probe in ["creme", "saffron", "jalapeno", "ja", "a"] {
            try await assertSearchEquivalent(probe, memory: memory, sqlite: sqlite)
        }
        await sqlite.closeSQLiteForTesting()
    }

    func testBoundedGeneratedMixedWorkloadMatchesInMemoryAfterEveryPhase() async throws {
        let directory = temporaryDirectory("generated-mixed")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let databaseURL = directory.appendingPathComponent("store.sqlite")
        let household = Household(id: fixedID(800), name: "Generated", defaultListID: fixedID(801))
        let portable = PortableHousehold(household: household, recipes: [], categories: [], shoppingItems: [], meals: [])
        let memory = InMemoryRepository()
        let sqlite = try LocalRepository(fileURL: databaseURL)
        try await memory.restoreHousehold(portable)
        try await sqlite.restoreHousehold(portable)

        let category = RecipeCategory(id: fixedID(802), householdID: household.id, name: "Generated")
        _ = try await memory.saveCategory(category)
        _ = try await sqlite.saveCategory(category)
        var memoryRecipes: [EntityID: Recipe] = [:]
        var sqliteRecipes: [EntityID: Recipe] = [:]
        for index in 0..<24 {
            let recipe = Recipe(
                id: fixedID(900 + index), householdID: household.id,
                name: "Recipe \(index) \(index.isMultiple(of: 3) ? "saffron" : "pepper")",
                rawIngredients: "\(index + 1)/\(index + 2) cup ingredient-\(index)",
                directions: index.isMultiple(of: 2) ? "Toast; stir" : "Fold & rest",
                rating: index % 6, categoryIDs: index.isMultiple(of: 2) ? [category.id] : []
            )
            memoryRecipes[recipe.id] = try await memory.saveRecipe(recipe, expectedRevision: nil)
            sqliteRecipes[recipe.id] = try await sqlite.saveRecipe(recipe, expectedRevision: nil)
        }
        var memorySnapshot = try await semanticSnapshot(memory)
        var sqliteSnapshot = try await semanticSnapshot(sqlite)
        XCTAssertEqual(sqliteSnapshot, memorySnapshot)

        for index in stride(from: 0, to: 24, by: 3) {
            let id = fixedID(900 + index)
            var memoryRecipe = try XCTUnwrap(memoryRecipes[id])
            var sqliteRecipe = try XCTUnwrap(sqliteRecipes[id])
            memoryRecipe.name += " updated"
            sqliteRecipe.name += " updated"
            memoryRecipes[id] = try await memory.saveRecipe(memoryRecipe, expectedRevision: memoryRecipe.revisionID)
            sqliteRecipes[id] = try await sqlite.saveRecipe(sqliteRecipe, expectedRevision: sqliteRecipe.revisionID)
        }
        for index in stride(from: 1, to: 24, by: 4) {
            let id = fixedID(900 + index)
            try await memory.deleteRecipe(id: id)
            try await sqlite.deleteRecipe(id: id)
            if index % 8 == 1 {
                memoryRecipes[id] = try await memory.restoreRecipe(id: id)
                sqliteRecipes[id] = try await sqlite.restoreRecipe(id: id)
            }
        }
        memorySnapshot = try await semanticSnapshot(memory)
        sqliteSnapshot = try await semanticSnapshot(sqlite)
        XCTAssertEqual(sqliteSnapshot, memorySnapshot)
        for probe in ["saffron", "updated", "ingredient-1", "fold", "pep"] {
            try await assertSearchEquivalent(probe, memory: memory, sqlite: sqlite)
        }

        for index in 0..<31 {
            let day = 1 + index % 28
            let meal = MealEntry(
                id: fixedID(1_000 + index), householdID: household.id,
                date: try LocalDate(year: 2030, month: index < 28 ? 1 : 2, day: day),
                slot: index.isMultiple(of: 2) ? .breakfast : .dinner,
                position: Int64((index % 5) - 2),
                recipeID: fixedID(900 + index % 24), recipeTitleSnapshot: "Recipe \(index % 24)",
                multiplier: Decimal(index + 1) / 10
            )
            _ = try await memory.saveMeal(meal, expectedRevision: nil)
            _ = try await sqlite.saveMeal(meal, expectedRevision: nil)
        }
        for index in 0..<30 {
            var item = ShoppingItem(
                id: fixedID(1_100 + index), householdID: household.id,
                listID: index.isMultiple(of: 7) ? fixedID(9_999) : household.defaultListID,
                rawText: "\(index) item", displayText: "Item \(index)",
                multiplier: Decimal(index + 1) / 7,
                aisle: Aisle.defaultOrder[index % Aisle.defaultOrder.count]
            )
            item.purchased = index.isMultiple(of: 3)
            _ = try await memory.saveShoppingItem(item)
            _ = try await sqlite.saveShoppingItem(item)
            if index.isMultiple(of: 11) {
                try await memory.deleteShoppingItem(id: item.id)
                try await sqlite.deleteShoppingItem(id: item.id)
            }
        }

        let expectedCurrentListIDs = (0..<30).filter {
            !$0.isMultiple(of: 7) && !$0.isMultiple(of: 11)
        }.map { fixedID(1_100 + $0) }.sorted { $0.uuidString < $1.uuidString }
        let memoryShoppingIDs = try await memory.fetchShoppingItems().map(\.id).sorted { $0.uuidString < $1.uuidString }
        let sqliteShoppingIDs = try await sqlite.fetchShoppingItems().map(\.id).sorted { $0.uuidString < $1.uuidString }
        XCTAssertEqual(memoryShoppingIDs, expectedCurrentListIDs, "In-memory repository leaked items from another shopping list")
        XCTAssertEqual(sqliteShoppingIDs, expectedCurrentListIDs, "SQLite repository leaked items from another shopping list")

        let januaryStart = try LocalDate(year: 2030, month: 1, day: 7)
        let januaryEnd = try LocalDate(year: 2030, month: 1, day: 19)
        let memoryMealIDs = try await memory.fetchMeals(from: januaryStart, through: januaryEnd).map(\.id)
        let sqliteMealIDs = try await sqlite.fetchMeals(from: januaryStart, through: januaryEnd).map(\.id)
        XCTAssertEqual(sqliteMealIDs, memoryMealIDs, "Meal range filtering or stable ordering diverged")
        memorySnapshot = try await semanticSnapshot(memory)
        sqliteSnapshot = try await semanticSnapshot(sqlite)
        XCTAssertEqual(sqliteSnapshot.household, memorySnapshot.household)
        XCTAssertEqual(sqliteSnapshot.recipes, memorySnapshot.recipes)
        XCTAssertEqual(sqliteSnapshot.deletedRecipes, memorySnapshot.deletedRecipes)
        XCTAssertEqual(sqliteSnapshot.categories, memorySnapshot.categories)
        XCTAssertEqual(sqliteSnapshot.shoppingItems, memorySnapshot.shoppingItems)
        XCTAssertEqual(sqliteSnapshot.meals, memorySnapshot.meals)
        XCTAssertEqual(sqliteSnapshot.aisleOrder, memorySnapshot.aisleOrder)
        XCTAssertEqual(sqliteSnapshot.decisions, memorySnapshot.decisions)
        let integrity = try await sqlite.sqliteIntegrityCheck()
        XCTAssertTrue(integrity)
        await sqlite.closeSQLiteForTesting()
    }

    func testTwoSQLiteDevicesConvergeWithConcurrentEditsDuplicatesAndRestart() async throws {
        let firstDirectory = temporaryDirectory("sync-a")
        let secondDirectory = temporaryDirectory("sync-b")
        try FileManager.default.createDirectory(at: firstDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: secondDirectory, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: firstDirectory)
            try? FileManager.default.removeItem(at: secondDirectory)
        }
        let firstURL = firstDirectory.appendingPathComponent("store.sqlite")
        let secondURL = secondDirectory.appendingPathComponent("store.sqlite")
        var first: LocalRepository? = try LocalRepository(fileURL: firstURL)
        var second: LocalRepository? = try LocalRepository(fileURL: secondURL)

        let household = try await first!.createHousehold(name: "Convergence")
        let bootstrap = try await first!.pendingMutations()
        try await second!.applyRemoteMutations(bootstrap + Array(bootstrap.reversed()))
        try await first!.acknowledgeMutations(Set(bootstrap.map(\.id)))

        let base = try await first!.saveRecipe(
            Recipe(id: fixedID(400), householdID: household.id, name: "Base", rawIngredients: "Salt"),
            expectedRevision: nil
        )
        let baseMutations = try await first!.pendingMutations()
        try await second!.applyRemoteMutations(baseMutations + baseMutations)
        try await first!.acknowledgeMutations(Set(baseMutations.map(\.id)))

        var firstEdit = base
        firstEdit.name = "Edit from A"
        _ = try await first!.saveRecipe(firstEdit, expectedRevision: firstEdit.revisionID)
        let secondBase = try await second!.recipe(id: base.id)
        var secondEdit = try XCTUnwrap(secondBase)
        secondEdit.name = "Edit from B"
        _ = try await second!.saveRecipe(secondEdit, expectedRevision: secondEdit.revisionID)
        let firstConcurrent = try await first!.pendingMutations()
        let secondConcurrent = try await second!.pendingMutations()

        try await first!.applyRemoteMutations(Array((secondConcurrent + secondConcurrent).reversed()))
        try await second!.applyRemoteMutations(firstConcurrent + Array(firstConcurrent.reversed()))
        let firstWinnerValue = try await first!.recipe(id: base.id)
        let secondWinnerValue = try await second!.recipe(id: base.id)
        let firstWinner = try XCTUnwrap(firstWinnerValue)
        let secondWinner = try XCTUnwrap(secondWinnerValue)
        XCTAssertEqual(firstWinner.name, secondWinner.name)
        XCTAssertEqual(firstWinner.revisionID, secondWinner.revisionID)
        let firstConflicts = try await first!.fetchConflictingRecipes()
        let secondConflicts = try await second!.fetchConflictingRecipes()
        XCTAssertFalse(firstConflicts.isEmpty && secondConflicts.isEmpty)

        let firstRevisionCount = try await first!.recipeRevisions(id: base.id).count
        let secondRevisionCount = try await second!.recipeRevisions(id: base.id).count
        try await first!.applyRemoteMutations(secondConcurrent + firstConcurrent + secondConcurrent)
        try await second!.applyRemoteMutations(firstConcurrent + secondConcurrent + firstConcurrent)
        let firstRevisionCountAfterDuplicates = try await first!.recipeRevisions(id: base.id).count
        let secondRevisionCountAfterDuplicates = try await second!.recipeRevisions(id: base.id).count
        XCTAssertEqual(firstRevisionCountAfterDuplicates, firstRevisionCount)
        XCTAssertEqual(secondRevisionCountAfterDuplicates, secondRevisionCount)

        await first!.closeSQLiteForTesting()
        await second!.closeSQLiteForTesting()
        first = nil
        second = nil
        let reopenedFirst = try LocalRepository(fileURL: firstURL)
        let reopenedSecond = try LocalRepository(fileURL: secondURL)
        let reopenedFirstRecipe = try await reopenedFirst.recipe(id: base.id)
        let reopenedSecondRecipe = try await reopenedSecond.recipe(id: base.id)
        let reopenedFirstIntegrity = try await reopenedFirst.sqliteIntegrityCheck()
        let reopenedSecondIntegrity = try await reopenedSecond.sqliteIntegrityCheck()
        XCTAssertEqual(reopenedFirstRecipe?.revisionID, reopenedSecondRecipe?.revisionID)
        XCTAssertEqual(reopenedFirstRecipe?.name, reopenedSecondRecipe?.name)
        XCTAssertTrue(reopenedFirstIntegrity)
        XCTAssertTrue(reopenedSecondIntegrity)
        await reopenedFirst.closeSQLiteForTesting()
        await reopenedSecond.closeSQLiteForTesting()
    }

    func testFailedImportRollsBackRunCategoryOutboxAndCanRetryAfterRestart() async throws {
        let directory = temporaryDirectory("import-atomic")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let databaseURL = directory.appendingPathComponent("store.sqlite")
        var repository: LocalRepository? = try LocalRepository(fileURL: databaseURL)
        let household = try await repository!.createHousehold(name: "Import")
        let initialMutationSummary = try await mutationSummary(repository!)
        let runID = fixedID(500)
        let category = RecipeCategory(id: fixedID(501), householdID: household.id, name: "Imported")
        let invalidRecipe = Recipe(
            id: fixedID(502), householdID: fixedID(999), name: "Wrong household",
            categoryIDs: [category.id], externalID: "external-502"
        )
        do {
            _ = try await repository!.importLibrary(
                recipes: [invalidRecipe], categories: [category], runID: runID
            )
            XCTFail("A foreign recipe should abort the complete import transaction")
        } catch { }
        let categoriesAfterFailure = try await repository!.fetchCategories()
        let recipesAfterFailure = try await repository!.fetchRecipes(query: RecipeQuery())
        let mutationsAfterFailure = try await mutationSummary(repository!)
        XCTAssertTrue(categoriesAfterFailure.isEmpty)
        XCTAssertTrue(recipesAfterFailure.isEmpty)
        XCTAssertEqual(mutationsAfterFailure, initialMutationSummary)

        await repository!.closeSQLiteForTesting()
        repository = nil
        let reopened = try LocalRepository(fileURL: databaseURL)
        let validRecipe = Recipe(
            id: invalidRecipe.id, householdID: household.id, name: "Valid retry",
            categoryIDs: [category.id], externalID: invalidRecipe.externalID
        )
        let committed = try await reopened.importLibrary(
            recipes: [validRecipe], categories: [category], runID: runID
        )
        XCTAssertEqual(committed, ImportCommitResult(created: 1))
        let duplicate = try await reopened.importLibrary(
            recipes: [validRecipe], categories: [category], runID: runID
        )
        XCTAssertEqual(duplicate, ImportCommitResult(skipped: 1))
        let importedCategoryIDs = try await reopened.fetchCategories().map(\.id)
        let importedRecipeIDs = try await reopened.fetchRecipes(query: RecipeQuery()).map(\.id)
        let integrityAfterImport = try await reopened.sqliteIntegrityCheck()
        XCTAssertEqual(importedCategoryIDs, [category.id])
        XCTAssertEqual(importedRecipeIDs, [validRecipe.id])
        XCTAssertTrue(integrityAfterImport)
        await reopened.closeSQLiteForTesting()
    }

    func testSamePathLegacyJSONIsDiscardedAndObsoleteSidecarRemoved() async throws {
        let directory = temporaryDirectory("legacy-discard")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("store-v1.json")
        var state = StoreState.empty(deviceID: fixedID(600))
        let household = try state.createHousehold(name: "Must not migrate")
        _ = try state.saveRecipe(
            Recipe(householdID: household.id, name: "Legacy recipe"), expectedRevision: nil
        )
        try JSONEncoder.storage.encode(state).write(to: storeURL, options: .atomic)
        let sidecar = directory.appendingPathComponent("store-v1-originals", isDirectory: true)
        try FileManager.default.createDirectory(at: sidecar, withIntermediateDirectories: true)
        try Data("obsolete".utf8).write(to: sidecar.appendingPathComponent("sentinel.json"))

        let repository = try LocalRepository(fileURL: storeURL)
        let currentHousehold = try await repository.currentHousehold()
        let recipes = try await repository.fetchRecipes(query: RecipeQuery())
        let integrity = try await repository.sqliteIntegrityCheck()
        XCTAssertNil(currentHousehold)
        XCTAssertTrue(recipes.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: sidecar.path))
        XCTAssertEqual(Data(try Data(contentsOf: storeURL).prefix(16)), Data("SQLite format 3\0".utf8))
        XCTAssertTrue(integrity)
        await repository.closeSQLiteForTesting()
    }

    func testApplicationStoreDiscardsSeparateLegacyJSONAndStartsFresh() async throws {
        let storeIdentifier = "sqlite-adversarial-\(UUID().uuidString)"
        let root = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("Romanesco/UITests/\(storeIdentifier)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let legacyURL = root.appendingPathComponent("store-v1.json")
        let originalsURL = root.appendingPathComponent("store-v1-originals", isDirectory: true)
        var state = StoreState.empty(deviceID: fixedID(700))
        _ = try state.createHousehold(name: "Separate legacy")
        try JSONEncoder.storage.encode(state).write(to: legacyURL, options: .atomic)
        try FileManager.default.createDirectory(at: originalsURL, withIntermediateDirectories: true)
        try Data("obsolete".utf8).write(to: originalsURL.appendingPathComponent("sentinel.json"))

        let repository = try LocalRepository.applicationRepository(storeIdentifier: storeIdentifier)
        let currentHousehold = try await repository.currentHousehold()
        let integrity = try await repository.sqliteIntegrityCheck()
        XCTAssertNil(currentHousehold)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: originalsURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("store-v2.sqlite").path))
        XCTAssertTrue(integrity)
        await repository.closeSQLiteForTesting()
    }

    // MARK: - Workloads and semantic oracles

    private func exerciseRichSequence(
        _ repository: any RecipeRepository,
        household: Household
    ) async throws -> [String] {
        let parent = RecipeCategory(
            id: fixedID(10), householdID: household.id, name: "Parent", sortPosition: 2
        )
        let child = RecipeCategory(
            id: fixedID(11), householdID: household.id, name: "Child",
            parentID: parent.id, sortPosition: -3
        )
        _ = try await repository.saveCategory(child)
        _ = try await repository.saveCategory(parent)
        var recipe = try await repository.saveRecipe(
            Recipe(
                id: fixedID(12), householdID: household.id, name: "Crème & spice",
                rawIngredients: "⅓ cup flour\n1 jalapeño", directions: "Fold\nBake",
                notes: "private note", servingsText: "2½", rating: 4,
                categoryIDs: [parent.id, child.id],
                photos: [
                    PhotoReference(assetHash: String(repeating: "a", count: 64), caption: "Primary", role: .primary),
                    PhotoReference(assetHash: String(repeating: "b", count: 64), caption: "Extra", originalFilename: "é.jpg")
                ],
                createdAt: Date(timeIntervalSince1970: 1_700_002_000),
                updatedAt: Date(timeIntervalSince1970: 1_700_002_000),
                externalID: "external-rich",
                originalJSON: Data("{\"source\":\"paprika\"}".utf8)
            ),
            expectedRevision: nil
        )
        recipe.name = "Crème & saffron"
        recipe.directions = "Fold\nBake\nRest"
        recipe = try await repository.saveRecipe(recipe, expectedRevision: recipe.revisionID)
        try await repository.deleteCategory(id: parent.id)

        var item = ShoppingItem(
            id: fixedID(13), householdID: household.id, listID: household.defaultListID,
            batchID: fixedID(14), recipeID: recipe.id, recipeNameSnapshot: recipe.name,
            rawText: "⅓ kg tomatoes", displayText: "Tomatoes", sourceLineIndex: 7,
            multiplier: try XCTUnwrap(Decimal(string: "0.333333333333333333")), aisle: .produce,
            createdAt: Date(timeIntervalSince1970: 1_700_002_100),
            updatedAt: Date(timeIntervalSince1970: 1_700_002_100)
        )
        item = try await repository.saveShoppingItem(item)
        item.purchased = true
        _ = try await repository.saveShoppingItem(item)

        var meal = try await repository.saveMeal(
            MealEntry(
                id: fixedID(15), householdID: household.id,
                date: try LocalDate(year: 2028, month: 2, day: 29), slot: .breakfast,
                position: -5, recipeID: recipe.id, recipeTitleSnapshot: recipe.name,
                multiplier: try XCTUnwrap(Decimal(string: "1.25")), notes: "first",
                createdAt: Date(timeIntervalSince1970: 1_700_002_200),
                updatedAt: Date(timeIntervalSince1970: 1_700_002_200)
            ),
            expectedRevision: nil
        )
        meal.notes = "edited"
        meal.multiplier = 2.5
        _ = try await repository.saveMeal(meal, expectedRevision: meal.revisionID)

        _ = try await repository.saveAisleOrder(Array(Aisle.defaultOrder.reversed()))
        _ = try await repository.saveMeasurementDecision(CupWeightDecision(
            ingredientIdentity: "saffron milk", kind: .corrected,
            gramsPerCup: try XCTUnwrap(Decimal(string: "123.456789")), profileID: "adversarial"
        ))

        let imported = Recipe(
            id: fixedID(16), householdID: household.id, name: "Imported",
            rawIngredients: "Miso", externalID: "import-16",
            originalJSON: Data("{\"uid\":\"16\"}".utf8)
        )
        let firstImport = try await repository.importRecipes([imported], runID: fixedID(17))
        let retryImport = try await repository.importRecipes([imported], runID: fixedID(17))
        try await repository.deleteRecipe(id: imported.id)
        _ = try await repository.restoreRecipe(id: imported.id)
        return [
            "first=\(firstImport.created),\(firstImport.updated),\(firstImport.skipped)",
            "retry=\(retryImport.created),\(retryImport.updated),\(retryImport.skipped)"
        ]
    }

    private struct SemanticSnapshot: Equatable {
        var household: String
        var recipes: [String]
        var deletedRecipes: [String]
        var categories: [String]
        var shoppingItems: [String]
        var meals: [String]
        var aisleOrder: [String]
        var decisions: [String]
    }

    private func semanticSnapshot(_ repository: any RecipeRepository) async throws -> SemanticSnapshot {
        let household = try await repository.currentHousehold()
        let visibleRows = try await repository.fetchRecipes(query: RecipeQuery())
        var visible: [Recipe] = []
        visible.reserveCapacity(visibleRows.count)
        for row in visibleRows {
            visible.append(try await repository.recipe(id: row.id) ?? row)
        }
        let deleted = try await repository.fetchDeletedRecipes()
        let categories = try await repository.fetchCategories()
        let shopping = try await repository.fetchShoppingItems().filter {
            $0.listID == household?.defaultListID
        }
        let start = try LocalDate(year: 2000, month: 1, day: 1)
        let end = try LocalDate(year: 2100, month: 12, day: 31)
        let meals = try await repository.fetchMeals(from: start, through: end)
        let decisions = try await repository.fetchMeasurementDecisions()
        return SemanticSnapshot(
            household: household.map { "\($0.id)|\($0.name)|\($0.defaultListID)" } ?? "nil",
            recipes: visible.map(recipeSummary).sorted(),
            deletedRecipes: deleted.map(recipeSummary).sorted(),
            categories: categories.map {
                "\($0.id)|\($0.name)|\($0.parentID?.uuidString ?? "nil")|\($0.sortPosition)|\($0.isDeleted)"
            }.sorted(),
            shoppingItems: shopping.map {
                "\($0.id)|\($0.listID)|\($0.batchID)|\($0.recipeID?.uuidString ?? "nil")|\($0.rawText)|\($0.displayText)|\($0.sourceLineIndex.map(String.init) ?? "nil")|\($0.multiplier)|\($0.aisle.rawValue)|\($0.purchased)|\($0.isDeleted)"
            }.sorted(),
            meals: meals.map {
                "\($0.id)|\($0.date)|\($0.slot.rawValue)|\($0.position)|\($0.recipeID?.uuidString ?? "nil")|\($0.recipeTitleSnapshot)|\($0.multiplier)|\($0.notes)|\($0.isDeleted)"
            }.sorted(),
            aisleOrder: try await repository.fetchAisleOrder().map(\.rawValue),
            decisions: decisions.values.map {
                "\($0.ingredientIdentity)|\($0.kind.rawValue)|\($0.gramsPerCup.map(String.init(describing:)) ?? "nil")|\($0.conversionKind?.rawValue ?? "nil")|\($0.millilitersPerCup.map(String.init(describing:)) ?? "nil")|\($0.profileID ?? "nil")"
            }.sorted()
        )
    }

    private func recipeSummary(_ recipe: Recipe) -> String {
        let photos = recipe.photos.map {
            "\($0.assetHash),\($0.caption),\($0.originalFilename ?? "nil"),\($0.role.rawValue)"
        }.joined(separator: ";")
        return "\(recipe.id)|\(recipe.name)|\(recipe.rawIngredients)|\(recipe.directions)|\(recipe.notes)|\(recipe.servingsText)|\(recipe.rating)|\(recipe.categoryIDs.map(\.uuidString).joined(separator: ","))|\(photos)|\(recipe.isDeleted)|\(recipe.externalID ?? "nil")|\(recipe.originalJSON?.base64EncodedString() ?? "nil")"
    }

    private func mutationSummary(_ repository: any RecipeRepository) async throws -> [String] {
        try await repository.pendingMutations().map {
            "\($0.entityKind.rawValue)|\($0.entityID)|\($0.fieldGroup)|\($0.logicalCounter)|\($0.schemaVersion)"
        }
    }

    private func assertSearchEquivalent(
        _ text: String,
        memory: InMemoryRepository,
        sqlite: LocalRepository,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        var query = RecipeQuery()
        query.text = text
        let expected = try await memory.fetchRecipes(query: query).map(\.id)
        let actual = try await sqlite.fetchRecipes(query: query).map(\.id)
        XCTAssertEqual(actual, expected, "Search mismatch for \(text.debugDescription)", file: file, line: line)
    }

    private func fixedID(_ value: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", value))!
    }

    private func temporaryDirectory(_ label: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("RomanescoSQLiteIntegration-\(label)-\(UUID().uuidString)", isDirectory: true)
    }
}
