import Foundation
import XCTest
@testable import RomanescoKit

final class SQLiteRepositoryTests: XCTestCase {
    func testHouseholdReplacementResetClearsDurableDataAndSyncStateAcrossRestart() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let databaseURL = directory.appendingPathComponent("replacement.sqlite")

        var repository: LocalRepository? = try LocalRepository(fileURL: databaseURL)
        try await exerciseAdversarialHouseholdReplacementReset(repository!)
        await repository!.closeSQLiteForTesting()
        repository = nil

        let reopened = try LocalRepository(fileURL: databaseURL)
        let reopenedHousehold = try await reopened.currentHousehold()
        let reopenedRecipes = try await reopened.fetchRecipes(query: RecipeQuery())
        let reopenedMutations = try await reopened.pendingMutations()
        XCTAssertNil(reopenedHousehold)
        XCTAssertTrue(reopenedRecipes.isEmpty)
        XCTAssertTrue(reopenedMutations.isEmpty)
        try await assertIntegrity(reopened)
        await reopened.closeSQLiteForTesting()
    }

    func testInMemoryHouseholdReplacementResetMatchesSQLiteSemantics() async throws {
        let repository = InMemoryRepository(seed: .empty(deviceID: UUID()))
        try await exerciseAdversarialHouseholdReplacementReset(repository)

        let household = try await repository.currentHousehold()
        let mutations = try await repository.pendingMutations()
        XCTAssertNil(household)
        XCTAssertTrue(mutations.isEmpty)
    }

    func testRecipeSearchTargetsOnlyNameWithUnicodeSubstringsAndShortQueries() async throws {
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
        try await assertNames([], matching: "tahini", in: repository)
        try await assertNames([], matching: "ramell", in: repository)
        try await assertNames(["Kurzzeichen xy"], matching: "xy", in: repository)
        try await assertNames(["Kurzzeichen xy"], matching: "x", in: repository)
        try await assertNames([], matching: "%_", in: repository)
        try await assertNames(["Crème brûlée \"Spezial\""], matching: "\"", in: repository)
        let noteMatches = try await names(matching: "notizsignal", in: repository)
        XCTAssertTrue(noteMatches.isEmpty,
                      "Notes are not part of the documented recipe keyword index")
        await repository.closeSQLiteForTesting()
    }

    func testVersionOneSearchIndexIsRebuiltForRecipeNamesOnly() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let databaseURL = directory.appendingPathComponent("store.sqlite")
        var repository: LocalRepository? = try LocalRepository(fileURL: databaseURL)
        let household = try await repository!.createHousehold(name: "Search migration")
        _ = try await repository!.saveRecipe(
            Recipe(householdID: household.id, name: "Visible title", rawIngredients: "hidden ingredient"),
            expectedRevision: nil
        )
        await repository!.closeSQLiteForTesting()
        repository = nil

        let database = try SQLiteDatabase(url: databaseURL)
        try database.transaction {
            try database.execute("DROP TABLE recipe_search")
            try database.execute(
                "CREATE VIRTUAL TABLE recipe_search USING fts5(recipe_id UNINDEXED, name, ingredients, directions, tokenize='trigram remove_diacritics 1')"
            )
            try database.execute(
                "INSERT INTO recipe_search(recipe_id, name, ingredients, directions) SELECT id, name, raw_ingredients, directions FROM recipes WHERE is_deleted = 0"
            )
            try database.execute("UPDATE metadata SET schema_version = 1")
            try database.setUserVersion(1)
        }
        database.close()

        let migrated = try LocalRepository(fileURL: databaseURL)
        try await assertNames(["Visible title"], matching: "visible", in: migrated)
        try await assertNames([], matching: "hidden", in: migrated)
        try await assertIntegrity(migrated)
        await migrated.closeSQLiteForTesting()
    }

    func testVersionFiveStoreAddsAisleCustomizationsWithoutChangingOrder() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let databaseURL = directory.appendingPathComponent("store.sqlite")
        var repository: LocalRepository? = try LocalRepository(fileURL: databaseURL)
        _ = try await repository!.createHousehold(name: "Aisle migration")
        let customOrder = Array(Aisle.defaultOrder.reversed())
        _ = try await repository!.saveAisleOrder(customOrder)
        await repository!.closeSQLiteForTesting()
        repository = nil

        let database = try SQLiteDatabase(url: databaseURL)
        try database.transaction {
            try database.execute("DROP TABLE aisle_customizations")
            try database.execute("UPDATE metadata SET schema_version = 5")
            try database.setUserVersion(5)
        }
        database.close()

        var migrated: LocalRepository? = try LocalRepository(fileURL: databaseURL)
        let settings = try await migrated!.fetchShoppingListSettings()
        XCTAssertEqual(settings.aisleOrder, customOrder)
        XCTAssertTrue(settings.aisleCustomizations.isEmpty)
        _ = try await migrated!.saveShoppingListSettings(ShoppingListSettings(
            aisleOrder: customOrder,
            aisleCustomizations: [.produce: AisleCustomization(customName: "Markt", color: .violet)]
        ))
        await migrated!.closeSQLiteForTesting()
        migrated = nil

        let reopened = try LocalRepository(fileURL: databaseURL)
        let reopenedSettings = try await reopened.fetchShoppingListSettings()
        XCTAssertEqual(reopenedSettings.aisleCustomizations[.produce]?.customName, "Markt")
        XCTAssertEqual(reopenedSettings.aisleCustomizations[.produce]?.color, .violet)
        await reopened.closeSQLiteForTesting()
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

    func testRecipePlanningAnalysisIsLocalOnlyAndPersistsAcrossRestart() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let databaseURL = directory.appendingPathComponent("analysis.sqlite")
        var repository: LocalRepository? = try LocalRepository(fileURL: databaseURL)
        let household = try await repository!.createHousehold(name: "Local analysis")
        let recipe = try await repository!.saveRecipe(
            Recipe(
                householdID: household.id,
                name: "Soup",
                rawIngredients: "1 onion",
                directions: "Chop and simmer.",
                prepTimeText: "PT5M",
                cookTimeText: "PT10M"
            ),
            expectedRevision: nil
        )
        let mutationsBeforeAnalysis = try await repository!.pendingMutations()
        let saved = try await repository!.saveRecipePlanningAnalysis(
            RecipePlanningAnalysis(
                householdID: household.id,
                recipeID: recipe.id,
                inputFingerprint: recipe.planningAnalysisInputFingerprint,
                preparationMinutes: 12,
                cookingMinutes: 25,
                rationale: "Estimated from the recipe steps.",
                dinnerSuitability: .unsuitable,
                dinnerSuitabilityRationale: "This is a dessert, not a main meal."
            ),
            expectedRevision: nil
        )
        var recipeWithChangedAuthoredTime = recipe
        recipeWithChangedAuthoredTime.prepTimeText = "PT20M"
        XCTAssertFalse(saved.isFresh(for: recipeWithChangedAuthoredTime))

        let mutationsAfterAnalysis = try await repository!.pendingMutations()
        let analysesAfterSave = try await repository!.fetchRecipePlanningAnalyses()
        XCTAssertEqual(mutationsAfterAnalysis, mutationsBeforeAnalysis)
        let afterSave = try XCTUnwrap(analysesAfterSave.first)
        XCTAssertEqual(afterSave.id, saved.id)
        XCTAssertEqual(afterSave.analysisRevisionID, saved.analysisRevisionID)
        XCTAssertEqual(afterSave.inputFingerprint, saved.inputFingerprint)
        XCTAssertEqual(afterSave.preparationMinutes, saved.preparationMinutes)
        XCTAssertEqual(afterSave.cookingMinutes, saved.cookingMinutes)
        XCTAssertEqual(afterSave.dinnerSuitability, .unsuitable)
        XCTAssertEqual(afterSave.dinnerSuitabilityRationale, saved.dinnerSuitabilityRationale)
        XCTAssertEqual(afterSave.analyzedAt.timeIntervalSince1970, saved.analyzedAt.timeIntervalSince1970, accuracy: 0.001)
        let exportedData = try PortableHouseholdCodec.encode(try await repository!.exportHousehold())
        XCTAssertFalse(String(decoding: exportedData, as: UTF8.self).contains("recipePlanningAnalyses"))
        let recipeAfterAnalysis = try await repository!.recipe(id: recipe.id)
        XCTAssertEqual(recipeAfterAnalysis?.prepTimeText, "PT5M")
        XCTAssertEqual(recipeAfterAnalysis?.cookTimeText, "PT10M")

        await repository!.closeSQLiteForTesting()
        repository = nil
        let reopened = try LocalRepository(fileURL: databaseURL)
        let analysesAfterRestart = try await reopened.fetchRecipePlanningAnalyses()
        let afterRestart = try XCTUnwrap(analysesAfterRestart.first)
        XCTAssertEqual(afterRestart.id, saved.id)
        XCTAssertEqual(afterRestart.analysisRevisionID, saved.analysisRevisionID)
        XCTAssertEqual(afterRestart.dinnerSuitability, .unsuitable)
        XCTAssertEqual(afterRestart.dinnerSuitabilityRationale, saved.dinnerSuitabilityRationale)
        XCTAssertEqual(afterRestart.analyzedAt.timeIntervalSince1970, saved.analyzedAt.timeIntervalSince1970, accuracy: 0.001)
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
            .appendingPathComponent("Romanesco", isDirectory: true)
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

    func testHouseholdMemberNamePersistsAcrossRestartAndPortableExport() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let databaseURL = directory.appendingPathComponent("members.sqlite")

        var repository: LocalRepository? = try LocalRepository(fileURL: databaseURL)
        let household = try await repository!.createHousehold(name: "Shared")
        let saved = try await repository!.saveHouseholdMember(
            HouseholdMember(householdID: household.id, cloudIdentity: "cloud-user-record-2", name: "Mara")
        )
        XCTAssertEqual(saved.id, HouseholdMember.stableID(for: "cloud-user-record-2"))
        let portable = try await repository!.exportHousehold()
        XCTAssertEqual(portable.members.map(\.name), ["Mara"])
        XCTAssertEqual(try PortableHouseholdCodec.decode(PortableHouseholdCodec.encode(portable)).members, portable.members)
        await repository!.closeSQLiteForTesting()
        repository = nil

        let reopened = try LocalRepository(fileURL: databaseURL)
        let names = try await reopened.fetchHouseholdMembers().map(\.name)
        let mutations = try await reopened.pendingMutations()
        XCTAssertEqual(names, ["Mara"])
        XCTAssertTrue(mutations.contains { $0.entityKind == .householdMember })
        try await assertIntegrity(reopened)
        await reopened.closeSQLiteForTesting()
    }

    private func exerciseAdversarialHouseholdReplacementReset(
        _ repository: any RecipeRepository,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        let household = try await repository.createHousehold(name: "Old collection")
        _ = try await repository.saveHouseholdMember(
            HouseholdMember(
                householdID: household.id,
                cloudIdentity: "old-cloud-identity",
                name: "Old member"
            )
        )
        _ = try await repository.saveCategory(
            RecipeCategory(householdID: household.id, name: "Old category")
        )
        let activeRecipe = try await repository.saveRecipe(
            Recipe(householdID: household.id, name: "Old recipe", rawIngredients: "1 kg flour"),
            expectedRevision: nil
        )
        let deletedRecipe = try await repository.saveRecipe(
            Recipe(householdID: household.id, name: "Deleted recipe"),
            expectedRevision: nil
        )
        try await repository.deleteRecipe(id: deletedRecipe.id)
        _ = try await repository.addManualShoppingItem("Old shopping item")

        let batchID = UUID()
        let selections = activeRecipe.ingredientLines.map { IngredientSelection(line: $0) }
        let batchedItems = try await repository.addIngredients(
            recipe: activeRecipe,
            selections: selections,
            multiplier: 1,
            batchID: batchID
        )
        XCTAssertFalse(batchedItems.isEmpty, file: file, line: line)

        let customAisleOrder = Array(Aisle.defaultOrder.reversed())
        _ = try await repository.saveAisleOrder(customAisleOrder)
        let decision = CupWeightDecision(
            ingredientIdentity: "old flour",
            kind: .confirmed,
            gramsPerCup: 120,
            profileID: "old-profile"
        )
        _ = try await repository.saveMeasurementDecision(decision)
        let mealDate = try LocalDate(year: 2026, month: 11, day: 12)
        _ = try await repository.saveMeal(
            MealEntry(
                householdID: household.id,
                date: mealDate,
                recipeID: activeRecipe.id,
                recipeTitleSnapshot: activeRecipe.name
            ),
            expectedRevision: nil
        )

        let importRunID = UUID()
        let imported = Recipe(householdID: household.id, name: "Imported old recipe")
        let initialImport = try await repository.importRecipes([imported], runID: importRunID)
        XCTAssertEqual(initialImport.created, 1, file: file, line: line)

        // Create applied-mutation IDs, winning versions, a revision, and a
        // conflict marker. Replaying these exact mutations after reset proves
        // that the hidden synchronization tables were cleared as well.
        let localMutations = try await repository.pendingMutations()
        let oldDeviceID = try XCTUnwrap(localMutations.first?.deviceID, file: file, line: line)
        let remote = InMemoryRepository(seed: .empty(deviceID: UUID()))
        try await remote.applyRemoteMutations(localMutations)
        let receivedRemoteRecipe = try await remote.recipe(id: activeRecipe.id)
        var remoteRecipe = try XCTUnwrap(
            receivedRemoteRecipe,
            file: file,
            line: line
        )
        remoteRecipe.name = "Remote replacement winner"
        _ = try await remote.saveRecipe(remoteRecipe, expectedRevision: remoteRecipe.revisionID)
        let remoteMutations = try await remote.pendingMutations()
        try await repository.applyRemoteMutations(remoteMutations)

        let membersBeforeReset = try await repository.fetchHouseholdMembers()
        let recipesBeforeReset = try await repository.fetchRecipes(query: RecipeQuery())
        let deletedBeforeReset = try await repository.fetchDeletedRecipes()
        let revisionsBeforeReset = try await repository.recipeRevisions(id: activeRecipe.id)
        let conflictsBeforeReset = try await repository.fetchConflictingRecipes()
        let categoriesBeforeReset = try await repository.fetchCategories()
        let shoppingBeforeReset = try await repository.fetchShoppingItems()
        let aisleOrderBeforeReset = try await repository.fetchAisleOrder()
        let decisionsBeforeReset = try await repository.fetchMeasurementDecisions()
        let mealsBeforeReset = try await repository.fetchMeals(from: mealDate, through: mealDate)
        XCTAssertEqual(membersBeforeReset.count, 1, file: file, line: line)
        XCTAssertFalse(recipesBeforeReset.isEmpty, file: file, line: line)
        XCTAssertEqual(deletedBeforeReset.map(\.id), [deletedRecipe.id], file: file, line: line)
        XCTAssertFalse(revisionsBeforeReset.isEmpty, file: file, line: line)
        XCTAssertEqual(conflictsBeforeReset.map(\.id), [activeRecipe.id], file: file, line: line)
        XCTAssertFalse(categoriesBeforeReset.isEmpty, file: file, line: line)
        XCTAssertFalse(shoppingBeforeReset.isEmpty, file: file, line: line)
        XCTAssertEqual(aisleOrderBeforeReset, customAisleOrder, file: file, line: line)
        XCTAssertEqual(decisionsBeforeReset[decision.ingredientIdentity], decision, file: file, line: line)
        XCTAssertEqual(
            mealsBeforeReset.count,
            1,
            file: file,
            line: line
        )

        try await repository.resetForHouseholdReplacement()
        // A second reset models duplicate confirmation/retry and must remain safe.
        try await repository.resetForHouseholdReplacement()

        try await assertRepositoryIsEmptyAfterReplacement(
            repository,
            oldRecipeIDs: [activeRecipe.id, deletedRecipe.id],
            mealDate: mealDate,
            file: file,
            line: line
        )

        // Device identity is intentionally device-local and must survive the
        // destructive household replacement.
        let replacementHousehold = try await repository.createHousehold(name: "Replacement")
        let replacementMutations = try await repository.pendingMutations()
        XCTAssertEqual(replacementMutations.first?.deviceID, oldDeviceID, file: file, line: line)

        // Global idempotency registries must not suppress operations in the
        // replacement household when an old run or batch identifier is reused.
        let replacementRecipe = try await repository.saveRecipe(
            Recipe(
                householdID: replacementHousehold.id,
                name: "Replacement recipe",
                rawIngredients: "1 kg flour"
            ),
            expectedRevision: nil
        )
        let replacementBatch = try await repository.addIngredients(
            recipe: replacementRecipe,
            selections: replacementRecipe.ingredientLines.map { IngredientSelection(line: $0) },
            multiplier: 1,
            batchID: batchID
        )
        XCTAssertFalse(replacementBatch.isEmpty, file: file, line: line)
        let replacementImport = try await repository.importRecipes(
            [Recipe(householdID: replacementHousehold.id, name: "Replacement import")],
            runID: importRunID
        )
        XCTAssertEqual(replacementImport.created, 1, file: file, line: line)

        try await repository.resetForHouseholdReplacement()
        let replay = localMutations + remoteMutations
        try await repository.applyRemoteMutations(replay)
        let replayedHousehold = try await repository.currentHousehold()
        let replayedRecipe = try await repository.recipe(id: activeRecipe.id)
        XCTAssertEqual(replayedHousehold?.id, household.id, file: file, line: line)
        XCTAssertEqual(
            replayedRecipe?.name,
            "Remote replacement winner",
            file: file,
            line: line
        )

        // Leave the store empty so the caller can close and reopen it to check
        // that no old rows resurrect across a process restart.
        try await repository.resetForHouseholdReplacement()
        try await assertRepositoryIsEmptyAfterReplacement(
            repository,
            oldRecipeIDs: [activeRecipe.id, deletedRecipe.id],
            mealDate: mealDate,
            file: file,
            line: line
        )
    }

    private func assertRepositoryIsEmptyAfterReplacement(
        _ repository: any RecipeRepository,
        oldRecipeIDs: [EntityID],
        mealDate: LocalDate,
        file: StaticString,
        line: UInt
    ) async throws {
        let household = try await repository.currentHousehold()
        let members = try await repository.fetchHouseholdMembers()
        let recipes = try await repository.fetchRecipes(query: RecipeQuery())
        let deletedRecipes = try await repository.fetchDeletedRecipes()
        XCTAssertNil(household, file: file, line: line)
        XCTAssertTrue(members.isEmpty, file: file, line: line)
        XCTAssertTrue(recipes.isEmpty, file: file, line: line)
        XCTAssertTrue(deletedRecipes.isEmpty, file: file, line: line)
        for recipeID in oldRecipeIDs {
            let revisions = try await repository.recipeRevisions(id: recipeID)
            XCTAssertTrue(revisions.isEmpty, file: file, line: line)
        }
        let conflicts = try await repository.fetchConflictingRecipes()
        let categories = try await repository.fetchCategories()
        let shopping = try await repository.fetchShoppingItems()
        let aisleOrder = try await repository.fetchAisleOrder()
        let decisions = try await repository.fetchMeasurementDecisions()
        let meals = try await repository.fetchMeals(from: mealDate, through: mealDate)
        let mutations = try await repository.pendingMutations()
        XCTAssertTrue(conflicts.isEmpty, file: file, line: line)
        XCTAssertTrue(categories.isEmpty, file: file, line: line)
        XCTAssertTrue(shopping.isEmpty, file: file, line: line)
        XCTAssertEqual(aisleOrder, Aisle.defaultOrder, file: file, line: line)
        XCTAssertTrue(decisions.isEmpty, file: file, line: line)
        XCTAssertTrue(meals.isEmpty, file: file, line: line)
        XCTAssertTrue(mutations.isEmpty, file: file, line: line)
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
            .appendingPathComponent("RomanescoSQLiteTests-\(UUID().uuidString)", isDirectory: true)
    }

}
