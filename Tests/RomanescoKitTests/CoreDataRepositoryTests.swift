import Foundation
import XCTest
@testable import RomanescoKit

final class CoreDataRepositoryTests: XCTestCase {
    func testFailedPhotoMigrationCanRetryWithoutChangingLegacyAndRestartsFromVerifiedStore() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let oldURL = root.appendingPathComponent("store-v2.sqlite")
        let newURL = root.appendingPathComponent("Ensembles/collection.sqlite")
        let old = try LocalRepository(fileURL: oldURL)
        let oldPhotos = try FilePhotoAssetStore(directory: root.appendingPathComponent("Assets"))
        let household = try await old.createHousehold(name: "Library")
        let image = try makeTestJPEG()
        let hash = sha256(image)
        let draft = Recipe(householdID: household.id, name: "Süße Suppe", rawIngredients: "Invisible coriander",
                           photos: [PhotoReference(assetHash: hash)], originalJSON: Data("archive".utf8))
        let saved = try await old.saveRecipe(draft, expectedRevision: nil)
        let oldPending = try await old.pendingMutations()
        let history = try await old.recipeRevisions(id: saved.id)
        let sourceRecipe = try await old.recipe(id: saved.id)
        XCTAssertThrowsError(try CoreDataRecipeRepository(storeURL: newURL, legacyURL: oldURL))
        let oldAfterFailure = try await old.recipe(id: saved.id)
        XCTAssertEqual(oldAfterFailure, sourceRecipe)
        _ = try await oldPhotos.saveJPEG(image)
        let current = try CoreDataRecipeRepository(storeURL: newURL, legacyURL: oldURL)
        let migrated = try await current.recipe(id: saved.id)
        XCTAssertEqual(migrated, sourceRecipe)
        let copiedPending = try await current.pendingMutations()
        let copiedHistory = try await current.recipeRevisions(id: saved.id)
        XCTAssertEqual(copiedPending, oldPending)
        XCTAssertEqual(copiedHistory, history)
        try current.verifySynchronizedCollection(householdID: household.id)
        var query = RecipeQuery()
        query.text = "susse"
        let projected = try await current.fetchRecipes(query: query)
        XCTAssertEqual(projected.map(\.id), [saved.id])
        XCTAssertNil(projected.first?.originalJSON)
        query.text = "coriander"
        let ingredientsOnly = try await current.fetchRecipes(query: query)
        XCTAssertTrue(ingredientsOnly.isEmpty)
        var edit = try XCTUnwrap(projected.first)
        edit.name = "New title"
        _ = try await current.saveRecipe(edit, expectedRevision: saved.revisionID)
        let reopened = try CoreDataRecipeRepository(storeURL: newURL, legacyURL: oldURL)
        let stored = try await reopened.recipe(id: saved.id)
        XCTAssertEqual(stored?.name, "New title")
        XCTAssertEqual(stored?.originalJSON, draft.originalJSON)
        let after = try await reopened.pendingMutations()
        XCTAssertEqual(after, oldPending)
        let asset = try await reopened.data(for: hash)
        XCTAssertEqual(asset, image)
    }

    func testLegacyAndCoreDataCutoverGatesAllowReadingAndRejectCompetingWrites() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let legacyURL = root.appendingPathComponent("legacy.sqlite")
        let old = try LocalRepository(fileURL: legacyURL)
        let household = try await old.createHousehold(name: "Family")
        let seed = try await old.saveRecipe(.init(householdID: household.id, name: "Soup"), expectedRevision: nil)
        try await old.setReadOnlyForCutover(true)
        do {
            _ = try await old.saveRecipe(seed, expectedRevision: seed.revisionID)
            XCTFail("Legacy write passed the cutover gate")
        } catch {}
        let exported = try await old.exportHousehold()
        let pending = try await old.pendingMutations()
        let hashes = try await old.fetchPhotoHashes(householdID: household.id)
        let family = try await old.currentHousehold()
        XCTAssertEqual(exported.recipes.map(\.id), [seed.id])
        XCTAssertFalse(pending.isEmpty)
        XCTAssertTrue(hashes.isEmpty)
        XCTAssertEqual(family?.id, household.id)
        let current = try CoreDataRecipeRepository(storeURL: root.appendingPathComponent("core.sqlite"), legacyURL: legacyURL)
        current.setReadOnlyForCutover(true)
        do {
            _ = try await current.saveRecipe(seed, expectedRevision: seed.revisionID)
            XCTFail("Core Data write passed the cutover gate")
        } catch {}
        let copy = try await current.recipe(id: seed.id)
        XCTAssertEqual(copy?.revisionID, seed.revisionID)
        current.setReadOnlyForCutover(false)
        _ = try await current.saveRecipe(seed, expectedRevision: seed.revisionID)
        try await old.setReadOnlyForCutover(false)
        _ = try await old.saveRecipe(seed, expectedRevision: seed.revisionID)
    }

    func testJoiningMigratedHouseholdPreservesPrivateHistoryWithoutOverwritingSharedFields() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("old.sqlite")
        let old = try LocalRepository(fileURL: url)
        let family = try await old.createHousehold(name: "Family")
        let archive = Data("private migration archive".utf8)
        let saved = try await old.saveRecipe(.init(householdID: family.id, name: "Original", originalJSON: archive), expectedRevision: nil)
        let analysis = RecipePlanningAnalysis(householdID: family.id, recipeID: saved.id,
            inputFingerprint: saved.planningAnalysisInputFingerprint, preparationMinutes: 10, cookingMinutes: 20)
        _ = try await old.saveRecipePlanningAnalysis(analysis, expectedRevision: nil)
        let persistedAnalyses = try await old.fetchRecipePlanningAnalyses()
        let history = try await old.recipeRevisions(id: saved.id)
        let target = try CoreDataRecipeRepository(storeURL: root.appendingPathComponent("new.sqlite"))
        var remote = try await old.exportHousehold()
        remote.recipes[0].originalJSON = nil
        remote.recipes[0].name = "Updated by the owner"
        remote.recipes[0].revisionID = UUID()
        try await target.restoreHousehold(remote)
        try target.preserveLocalHistory(fromLegacyURL: url)
        try target.preserveLocalHistory(fromLegacyURL: url)
        let sourceCore = try CoreDataRecipeRepository(storeURL: root.appendingPathComponent("source.sqlite"), legacyURL: url)
        let fromCore = try CoreDataRecipeRepository(storeURL: root.appendingPathComponent("joined.sqlite"))
        try await fromCore.restoreHousehold(remote)
        try fromCore.preserveLocalHistory(from: sourceCore)
        try fromCore.preserveLocalHistory(from: sourceCore)
        let fromCoreRecipe = try await fromCore.recipe(id: saved.id)
        let fromCoreAnalyses = try await fromCore.fetchRecipePlanningAnalyses()
        let fromCoreHistory = try await fromCore.recipeRevisions(id: saved.id)
        XCTAssertEqual(fromCoreRecipe?.name, remote.recipes[0].name)
        XCTAssertEqual(fromCoreRecipe?.originalJSON, archive)
        XCTAssertEqual(fromCoreAnalyses, persistedAnalyses)
        XCTAssertEqual(fromCoreHistory.filter { $0.id == saved.revisionID }, history)
        let recipe = try await target.recipe(id: saved.id)
        XCTAssertEqual(recipe?.name, remote.recipes[0].name)
        XCTAssertEqual(recipe?.revisionID, remote.recipes[0].revisionID)
        XCTAssertEqual(recipe?.originalJSON, archive)
        let analyses = try await target.fetchRecipePlanningAnalyses()
        XCTAssertEqual(analyses, persistedAnalyses)
        let combined = try await target.recipeRevisions(id: saved.id)
        XCTAssertEqual(combined.filter { $0.id == saved.revisionID }, history)
    }

    func testSelectedStoreCannotBeSilentlyRecreated() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("chosen.sqlite")
        let oldURL = root.appendingPathComponent("old.sqlite")
        let old = try LocalRepository(fileURL: oldURL)
        _ = try await old.createHousehold(name: "Outdated source")
        XCTAssertThrowsError(try CoreDataRecipeRepository(storeURL: url, legacyURL: oldURL, mustExist: true))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        // A valid SQLite file without a successful import marker is also incomplete.
        _ = try CoreDataCollectionStorage(url: url)
        XCTAssertThrowsError(try CoreDataRecipeRepository(storeURL: url, legacyURL: oldURL, mustExist: true))
        let migrated = try CoreDataRecipeRepository(storeURL: url, legacyURL: oldURL)
        let owner = try await migrated.currentHousehold()
        let reopened = try CoreDataRecipeRepository(storeURL: url, mustExist: true)
        let recovered = try await reopened.currentHousehold()
        XCTAssertEqual(owner, recovered)
    }

    func testMissingAssetAndWrongHouseholdCannotPassReadiness() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try CoreDataRecipeRepository(storeURL: root.appendingPathComponent("test.sqlite"))
        let household = try await repository.createHousehold(name: "Library")
        let hash = sha256(try makeTestJPEG())
        _ = try await repository.saveRecipe(.init(householdID: household.id, name: "Soup",
            photos: [.init(assetHash: hash)]), expectedRevision: nil)
        XCTAssertThrowsError(try repository.verifySynchronizedCollection(householdID: UUID()))
        XCTAssertThrowsError(try repository.verifySynchronizedCollection(householdID: household.id))
    }
}
