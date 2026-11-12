import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import XCTest
@testable import RomanescoKit

final class IntegrityRegressionTests: XCTestCase {
    func testRemoteRecipeEditPreservesArchivalOriginalJSONInImmediateExport() async throws {
        let repository = InMemoryRepository(seed: .empty(deviceID: UUID()))
        let household = try await repository.createHousehold(name: "Home")
        let original = Data(#"{"uid":"paprika-1","future_field":{"nested":42}}"#.utf8)
        var recipe = Recipe(householdID: household.id, name: "Imported", externalID: "paprika-1", originalJSON: original)
        recipe = try await repository.saveRecipe(recipe, expectedRevision: nil)

        var remote = recipe
        remote.name = "Edited by partner"
        remote.revisionID = UUID()
        remote.originalJSON = nil
        let mutation = Mutation(
            id: UUID(), householdID: household.id, entityKind: .recipe, entityID: recipe.id,
            fieldGroup: "content", payload: try JSONEncoder.storage.encode(remote), logicalCounter: 100,
            deviceID: UUID(), createdAt: .now, schemaVersion: 1
        )

        try await repository.applyRemoteMutations([mutation])
        let received = try await repository.recipe(id: recipe.id)
        let exported = try await repository.exportHousehold()

        XCTAssertEqual(received?.name, "Edited by partner")
        XCTAssertEqual(exported.recipes.first?.originalJSON, original)
    }

    func testSequentialRemoteRecipeEditsDoNotCreateFalseConflict() async throws {
        let source = InMemoryRepository(seed: .empty(deviceID: UUID()))
        let target = InMemoryRepository(seed: .empty(deviceID: UUID()))
        let household = try await source.createHousehold(name: "Home")
        var recipe = try await source.saveRecipe(Recipe(householdID: household.id, name: "Soup"), expectedRevision: nil)

        let initial = try await source.pendingMutations()
        try await target.applyRemoteMutations(initial)
        try await source.acknowledgeMutations(Set(initial.map(\.id)))

        recipe.name = "Tomato soup"
        recipe = try await source.saveRecipe(recipe, expectedRevision: recipe.revisionID)
        let update = try await source.pendingMutations()
        try await target.applyRemoteMutations(update)

        let received = try await target.recipe(id: recipe.id)
        let conflicts = try await target.fetchConflictingRecipes()
        XCTAssertEqual(received?.name, "Tomato soup")
        XCTAssertTrue(conflicts.isEmpty)
    }

    func testPendingLocalRecipeEditCreatesGenuineConflictOnNewerRemoteEdit() async throws {
        let source = InMemoryRepository(seed: .empty(deviceID: UUID()))
        let target = InMemoryRepository(seed: .empty(deviceID: UUID()))
        let household = try await source.createHousehold(name: "Home")
        var sourceRecipe = try await source.saveRecipe(Recipe(householdID: household.id, name: "Soup"), expectedRevision: nil)
        let initial = try await source.pendingMutations()
        try await target.applyRemoteMutations(initial)
        try await source.acknowledgeMutations(Set(initial.map(\.id)))

        sourceRecipe.name = "First remote"
        sourceRecipe = try await source.saveRecipe(sourceRecipe, expectedRevision: sourceRecipe.revisionID)
        let firstRemote = try await source.pendingMutations()
        try await target.applyRemoteMutations(firstRemote)
        try await source.acknowledgeMutations(Set(firstRemote.map(\.id)))

        let received = try await target.recipe(id: sourceRecipe.id)
        var targetRecipe = try XCTUnwrap(received)
        targetRecipe.name = "Unsynced local"
        _ = try await target.saveRecipe(targetRecipe, expectedRevision: targetRecipe.revisionID)

        sourceRecipe.name = "Newer remote"
        sourceRecipe = try await source.saveRecipe(sourceRecipe, expectedRevision: sourceRecipe.revisionID)
        sourceRecipe.name = "Newest remote"
        _ = try await source.saveRecipe(sourceRecipe, expectedRevision: sourceRecipe.revisionID)
        try await target.applyRemoteMutations(try await source.pendingMutations())

        let conflicts = try await target.fetchConflictingRecipes()
        let revisions = try await target.recipeRevisions(id: sourceRecipe.id)
        XCTAssertEqual(conflicts.map(\.id), [sourceRecipe.id])
        XCTAssertTrue(revisions.contains { $0.source == "local-before-remote" })
    }

    func testInMemoryImportFailureIsAtomicAndSameRunIDCanRetry() async throws {
        let repository = InMemoryRepository()
        let household = try await repository.createHousehold(name: "Home")
        let runID = UUID()
        let valid = Recipe(householdID: household.id, name: "Valid")
        let invalid = Recipe(householdID: household.id, name: "   ")

        do {
            _ = try await repository.importRecipes([valid, invalid], runID: runID)
            XCTFail("Expected validation failure")
        } catch let error as DomainError {
            guard case .validation = error else { return XCTFail("Unexpected error: \(error)") }
        }
        let afterFailure = try await repository.fetchRecipes(query: RecipeQuery())
        XCTAssertTrue(afterFailure.isEmpty)

        let retried = try await repository.importRecipes([valid], runID: runID)
        let afterRetry = try await repository.fetchRecipes(query: RecipeQuery())
        XCTAssertEqual(retried, ImportCommitResult(created: 1))
        XCTAssertEqual(afterRetry.map(\.name), ["Valid"])
    }

    func testEmptyRepositoryRestorePreservesEveryEntityBit() async throws {
        let created = Date(timeIntervalSinceReferenceDate: 123_456.789)
        let updated = Date(timeIntervalSinceReferenceDate: 234_567.891)
        let household = Household(id: UUID(), name: "Original", defaultListID: UUID(), createdAt: created)
        let category = RecipeCategory(id: UUID(), householdID: household.id, revisionID: UUID(), name: "Deleted category",
                                      parentID: nil, sortPosition: 8, createdAt: created, updatedAt: updated, isDeleted: true)
        let recipe = Recipe(id: UUID(), householdID: household.id, revisionID: UUID(), name: "Deleted recipe",
                            rawIngredients: "1 egg", categoryIDs: [category.id], createdAt: created, updatedAt: updated,
                            isDeleted: true)
        let item = ShoppingItem(id: UUID(), householdID: household.id, listID: household.defaultListID, batchID: UUID(),
                                recipeID: recipe.id, recipeNameSnapshot: recipe.name, rawText: "1 egg", displayText: "Egg",
                                sourceLineIndex: 2, multiplier: 2, aisle: .chilled, purchased: true,
                                createdAt: created, updatedAt: updated, isDeleted: true)
        let meal = MealEntry(id: UUID(), householdID: household.id, revisionID: UUID(),
                             date: try LocalDate(year: 2026, month: 11, day: 8), slot: .lunch, position: 3,
                             recipeID: recipe.id, recipeTitleSnapshot: recipe.name, multiplier: 1.5, notes: "note",
                             createdAt: created, updatedAt: updated, isDeleted: true)
        let portable = PortableHousehold(exportedAt: updated, household: household, recipes: [recipe], categories: [category],
                                         shoppingItems: [item], meals: [meal])
        let repository = InMemoryRepository()

        try await repository.restoreHousehold(portable)
        let restored = try await repository.exportHousehold()

        XCTAssertEqual(restored.household, household)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: restored.recipes.map { ($0.id, $0) }), [recipe.id: recipe])
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: restored.categories.map { ($0.id, $0) }), [category.id: category])
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: restored.shoppingItems.map { ($0.id, $0) }), [item.id: item])
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: restored.meals.map { ($0.id, $0) }), [meal.id: meal])
    }

    func testLegacyJSONAtRepositoryPathIsDeletedAndReplacedBySQLite() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("store-v1.json")
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(StoreState.empty())) as? [String: Any])
        object["schemaVersion"] = StoreState.currentSchemaVersion + 1
        let bytes = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        try bytes.write(to: file)

        let repository = try LocalRepository(fileURL: file)
        let household = try await repository.currentHousehold()
        XCTAssertNil(household)
        let replacement = try Data(contentsOf: file)
        XCTAssertTrue(replacement.starts(with: Data("SQLite format 3\0".utf8)))
        XCTAssertNotEqual(replacement, bytes)
        await repository.closeSQLiteForTesting()
    }

    func testLocalDateDatePickerBridgePreservesCivilDateAcrossExtremeTimeZones() throws {
        let local = try LocalDate(year: 2026, month: 3, day: 29)
        for identifier in ["Pacific/Honolulu", "America/Los_Angeles", "Europe/Berlin", "Pacific/Kiritimati"] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try XCTUnwrap(TimeZone(identifier: identifier))
            XCTAssertEqual(LocalDate(local.date(in: calendar), calendar: calendar), local, identifier)
        }
    }

    func testJPEGValidationRejectsMagicOnlyAndTruncatedData() throws {
        XCTAssertNoThrow(try validateJPEGData(try validJPEG()))
        for bytes in [Data([0xff, 0xd8, 0xff]), Data([0xff, 0xd8, 0xff, 0xe0, 0, 16]), Data([0xff, 0xd8, 0xff, 0xd9])] {
            XCTAssertThrowsError(try validateJPEGData(bytes))
        }
    }

    func testPhotoBatchValidationIsAllOrNothingInMemoryAndOnDisk() async throws {
        let valid = try validJPEG()
        let hash = sha256(valid)
        let invalid = Data([0xff, 0xd8, 0xff])
        let memory = InMemoryPhotoAssetStore()
        do { try await memory.saveJPEGBatch([hash: valid, sha256(invalid): invalid]); XCTFail("Expected failure") } catch {}
        let memoryValue = try await memory.data(for: hash)
        XCTAssertNil(memoryValue)

        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileStore = try FilePhotoAssetStore(directory: directory)
        do { try await fileStore.saveJPEGBatch([hash: valid, sha256(invalid): invalid]); XCTFail("Expected failure") } catch {}
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    func testPortablePreflightValidatesOwnershipReferencesDecisionsAndPhotos() throws {
        let household = Household(name: "Backup")
        let category = RecipeCategory(householdID: household.id, name: "Dinner")
        let jpeg = try validJPEG()
        let hash = sha256(jpeg)
        let recipe = Recipe(
            householdID: household.id,
            name: "Soup",
            categoryIDs: [category.id],
            photos: [PhotoReference(assetHash: hash, role: .primary)]
        )
        let item = ShoppingItem(
            householdID: household.id,
            listID: household.defaultListID,
            recipeID: recipe.id,
            rawText: "Salt"
        )
        let decision = CupWeightDecision(
            ingredientIdentity: "flour",
            kind: .confirmed,
            gramsPerCup: 120
        )
        let baseline = PortableHousehold(
            household: household,
            recipes: [recipe],
            categories: [category],
            shoppingItems: [item],
            meals: [],
            measurementDecisions: ["flour": decision],
            assets: [hash: jpeg]
        )
        XCTAssertNoThrow(try PortableHouseholdCodec.encode(baseline))

        var duplicate = baseline
        duplicate.recipes.append(recipe)
        XCTAssertThrowsError(try PortableHouseholdCodec.encode(duplicate))

        var foreignOwned = baseline
        foreignOwned.recipes[0].householdID = UUID()
        XCTAssertThrowsError(try PortableHouseholdCodec.encode(foreignOwned))

        var wrongList = baseline
        wrongList.shoppingItems[0].listID = UUID()
        XCTAssertThrowsError(try PortableHouseholdCodec.encode(wrongList))

        var missingCategory = baseline
        missingCategory.recipes[0].categoryIDs = [UUID()]
        XCTAssertThrowsError(try PortableHouseholdCodec.encode(missingCategory))

        var inconsistentDecision = baseline
        inconsistentDecision.measurementDecisions = ["different-key": decision]
        XCTAssertThrowsError(try PortableHouseholdCodec.encode(inconsistentDecision))

        var missingPhoto = baseline
        missingPhoto.assets = [:]
        XCTAssertThrowsError(try PortableHouseholdCodec.encode(missingPhoto))

        var invalidHash = baseline
        invalidHash.assets = [String(repeating: "A", count: 64): jpeg]
        XCTAssertThrowsError(try PortableHouseholdCodec.encode(invalidHash))

        let invalidJPEG = Data([0xff, 0xd8, 0xff])
        var invalidPhoto = baseline
        invalidPhoto.recipes[0].photos[0].assetHash = sha256(invalidJPEG)
        invalidPhoto.assets = [sha256(invalidJPEG): invalidJPEG]
        XCTAssertThrowsError(try PortableHouseholdCodec.encode(invalidPhoto))
    }

    func testInMemoryPortableRestoreFailureLeavesExistingStateUnchanged() async throws {
        let repository = InMemoryRepository()
        let currentHousehold = try await repository.createHousehold(name: "Current")
        _ = try await repository.saveRecipe(
            Recipe(householdID: currentHousehold.id, name: "Keep me"),
            expectedRevision: nil
        )

        let sourceHousehold = Household(name: "Source")
        let invalid = PortableHousehold(
            household: sourceHousehold,
            recipes: [Recipe(householdID: sourceHousehold.id, name: "Invalid", categoryIDs: [UUID()])],
            categories: [],
            shoppingItems: [],
            meals: []
        )
        do {
            try await repository.restoreHousehold(invalid)
            XCTFail("Expected portable preflight to reject the restore")
        } catch { }

        let restoredHouseholdID = try await repository.currentHousehold()?.id
        let restoredNames = try await repository.fetchRecipes(query: RecipeQuery()).map(\.name)
        XCTAssertEqual(restoredHouseholdID, currentHousehold.id)
        XCTAssertEqual(restoredNames, ["Keep me"])
    }

    func testCorruptStoreRecoveryPreservesOriginalAndCreatesFreshDurableStore() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("store-v1.json")
        let corrupt = Data("{ definitely not a store".utf8)
        try corrupt.write(to: file)

        let recovery = try LocalRepository.recover(fileURL: file)
        let backup = try XCTUnwrap(recovery.backupURL)
        XCTAssertEqual(try Data(contentsOf: backup), corrupt)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        let recoveredHousehold = try await recovery.repository.currentHousehold()
        XCTAssertNil(recoveredHousehold)
        XCTAssertNoThrow(try LocalRepository(fileURL: file))
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Romanesco-\(UUID().uuidString)", isDirectory: true)
    }

    private func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func validJPEG() throws -> Data {
        let pixels = Data([255, 0, 0, 255])
        let provider = try XCTUnwrap(CGDataProvider(data: pixels as CFData))
        let image = try XCTUnwrap(CGImage(width: 1, height: 1, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                                          provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let output = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(output, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return output as Data
    }
}
