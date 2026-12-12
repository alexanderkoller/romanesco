import XCTest
import EnsemblesLocalFile
import os
@testable import RomanescoKit

private actor TestRecoveryWitness {
    var count: Int?
    func check(_ local: Int, publish: Bool) throws {
        if try EnsemblesRecoveryWitness.needsPublication(knownCount: count, localCount: local, canPublish: publish) {
            count = local
        }
    }
}

final class EnsemblesReplicationTests: XCTestCase {
    func testIndependentEditsPhotoAndFreshReplicaWithPrivateAnalysis() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cloud = root.appendingPathComponent("cloud")
        try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
        func repository(_ device: String) throws -> CoreDataRecipeRepository {
            let directory = root.appendingPathComponent(device)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return try CoreDataRecipeRepository(storeURL: directory.appendingPathComponent("library.sqlite"))
        }
        let a = try repository("a"), b = try repository("b")
        let household = try await a.createHousehold(name: "Test collection")
        let route = HouseholdCloudRoute(householdID: household.id, role: .owner, database: .privateDatabase, zoneName: "test")
        func engine(_ repo: CoreDataRecipeRepository) throws -> EnsemblesReplication {
            try EnsemblesReplication(repository: repo, route: route, environment: "test",
                                     backend: LocalCloudFileSystem(rootDirectory: cloud.path))
        }
        let bytes = try makeTestJPEG()
        let hash = try await a.saveJPEG(bytes)
        let recipe = try await a.saveRecipe(Recipe(householdID: household.id, name: "Soup", directions: "Stir",
            photos: [PhotoReference(assetHash: hash, role: .primary)]), expectedRevision: nil)
        _ = try await a.saveRecipePlanningAnalysis(RecipePlanningAnalysis(
            householdID: household.id, recipeID: recipe.id, inputFingerprint: recipe.planningAnalysisInputFingerprint,
            preparationMinutes: 3, cookingMinutes: 20, rationale: "Local estimate"
        ), expectedRevision: nil)
        let owner = try engine(a), partner = try engine(b)
        try await owner.synchronize()
        let activity = OSAllocatedUnfairLock(initialState: (attaching: false, synchronizing: false))
        try await partner.synchronize { progress in
            activity.withLock { received in
                switch progress {
                case .attaching(let fraction): received.attaching = received.attaching || (0 < fraction && fraction < 1)
                case .synchronizing(let fraction): received.synchronizing = received.synchronizing || (0 < fraction && fraction < 1)
                }
            }
        }
        let received = activity.withLock { $0 }
        XCTAssertTrue(received.attaching, "The initial attachment must report intermediate progress")
        XCTAssertTrue(received.synchronizing, "Synchronization must report intermediate progress")
        let baseline = try await b.recipe(id: recipe.id)
        var partnerEdit = try XCTUnwrap(baseline)
        partnerEdit.directions = "Simmer"
        let partnerVersion = try await b.saveRecipe(partnerEdit, expectedRevision: partnerEdit.revisionID)
        _ = try await b.addManualShoppingItem("1 cup milk")
        var ownerEdit = recipe
        ownerEdit.name = "Bean soup"
        let ownerVersion = try await a.saveRecipe(ownerEdit, expectedRevision: ownerEdit.revisionID)
        _ = try await a.addManualShoppingItem("2 cups milk")
        try await partner.synchronize()
        try await owner.synchronize()
        try await partner.synchronize()
        let fresh = try repository("fresh")
        try await engine(fresh).synchronize()
        let merged = try await fresh.recipe(id: recipe.id)
        let revision = try XCTUnwrap(merged?.revisionID)
        for peer in [a, b, fresh] {
            let result = try await peer.recipe(id: recipe.id)
            XCTAssertEqual(result?.name, ownerEdit.name)
            XCTAssertEqual(result?.directions, partnerEdit.directions)
            XCTAssertEqual(result?.revisionID, revision)
            for stale in [ownerVersion, partnerVersion] {
                do {
                    _ = try await peer.saveRecipe(stale, expectedRevision: stale.revisionID)
                    XCTFail("A stale revision overwrote the merged recipe")
                } catch DomainError.conflict { }
            }
            let items = try await peer.fetchShoppingItems()
            XCTAssertEqual(Set(items.map(\.rawText)), ["1 cup milk", "2 cups milk"])
            let recovered = try await peer.data(for: hash)
            XCTAssertEqual(recovered, bytes)
        }
        let analyses = try await fresh.fetchRecipePlanningAnalyses()
        XCTAssertTrue(analyses.isEmpty)
    }

    func testFreshReplicaRetriesAnUnavailablePhotoEvent() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cloud = root.appendingPathComponent("cloud")
        try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
        let a = try CoreDataRecipeRepository(storeURL: root.appendingPathComponent("a/store.sqlite"))
        let b = try CoreDataRecipeRepository(storeURL: root.appendingPathComponent("b/store.sqlite"))
        let household = try await a.createHousehold(name: "Recipes")
        let route = HouseholdCloudRoute(householdID: household.id, role: .owner, database: .privateDatabase, zoneName: "test")
        let witness = TestRecoveryWitness()
        func engine(_ repository: CoreDataRecipeRepository) throws -> EnsemblesReplication {
            try EnsemblesReplication(repository: repository, route: route, environment: "test",
                                     backend: LocalCloudFileSystem(rootDirectory: cloud.path),
                                     recoveryWitness: { try await witness.check($0, publish: $1) })
        }
        let owner = try engine(a)
        try await owner.synchronize()
        var photo = try makeTestJPEG()
        // Valid, ignorable JPEG comment segments push the fixture above the external-asset threshold.
        let comment = Data([0xff, 0xfe, 0xff, 0xff]) + Data(repeating: 0x41, count: 65533)
        photo.insert(contentsOf: comment + comment, at: 2)
        let hash = try await a.saveJPEG(photo)
        let recipe = try await a.saveRecipe(Recipe(householdID: household.id, name: "With photo",
            photos: [PhotoReference(assetHash: hash, role: .primary)]), expectedRevision: nil)
        try await owner.synchronize()

        let assets = cloud.appendingPathComponent(household.id.uuidString).appendingPathComponent("data")
        let files = try FileManager.default.contentsOfDirectory(at: assets, includingPropertiesForKeys: nil,
                                                              options: .skipsHiddenFiles)
        let source = try XCTUnwrap(files.first)
        let held = root.appendingPathComponent("withheld")
        try FileManager.default.moveItem(at: source, to: held)
        let published = await witness.count
        XCTAssertEqual(published, 1)
        do {
            let receiver = try engine(b)
            do {
                try await receiver.synchronize()
                XCTFail("An incomplete collection was ready to replace the user's local library")
            } catch DomainError.cloudBootstrapUnavailable { }
        }
        let before = try await b.currentHousehold()
        XCTAssertEqual(before?.id, household.id, "This case requires an otherwise valid earlier baseline")
        let restarted = try engine(b)
        do {
            try await restarted.synchronize()
            XCTFail("Relaunch must preserve the pending collection readiness check")
        } catch DomainError.cloudBootstrapUnavailable { }
        try FileManager.default.moveItem(at: held, to: source)
        try await restarted.synchronize()
        let restored = try await b.recipe(id: recipe.id)
        let bytes = try await b.data(for: hash)
        XCTAssertEqual(restored?.name, recipe.name)
        XCTAssertEqual(bytes, photo)
    }

    /// A deletion received from another device must stay a deletion after the receiver's own
    /// later saves, restarts and syncs, and must not take unrelated or concurrently added rows with it.
    func testReceivedDeletionsStayDeletedAcrossLaterSavesAndRestart() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cloud = root.appendingPathComponent("cloud")
        try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
        let a = try CoreDataRecipeRepository(storeURL: root.appendingPathComponent("a/store.sqlite"))
        let b = try CoreDataRecipeRepository(storeURL: root.appendingPathComponent("b/store.sqlite"))
        let household = try await a.createHousehold(name: "Household")
        let route = HouseholdCloudRoute(householdID: household.id, role: .owner, database: .privateDatabase, zoneName: "test")
        func engine(_ repository: CoreDataRecipeRepository) throws -> EnsemblesReplication {
            try EnsemblesReplication(repository: repository, route: route, environment: "test",
                                     backend: LocalCloudFileSystem(rootDirectory: cloud.path))
        }
        let removed = try await a.addManualShoppingItem("Eggs")
        let purchased = try await a.addManualShoppingItem("Butter")
        let kept = try await a.addManualShoppingItem("Flour")
        let today = try LocalDate(year: 2026, month: 12, day: 12)
        let meal = try await a.saveMeal(MealEntry(householdID: household.id, date: today, recipeTitleSnapshot: "Soup"), expectedRevision: nil)
        let owner = try engine(a)
        var partner: EnsemblesReplication? = try engine(b)
        try await owner.synchronize()
        try await partner?.synchronize()
        let initial = try await b.fetchShoppingItems().filter { !$0.isDeleted }
        XCTAssertEqual(Set(initial.map(\.id)), [removed.id, purchased.id, kept.id])

        try await a.deleteShoppingItem(id: removed.id)
        var bought = purchased
        bought.purchased = true
        _ = try await a.saveShoppingItem(bought)
        try await a.clearPurchased(itemIDs: [purchased.id])
        try await a.deleteMeal(id: meal.id)
        // Concurrently, the receiver adds an item of its own before it has seen the deletions.
        let concurrent = try await b.addManualShoppingItem("Milk")
        try await owner.synchronize()
        try await partner?.synchronize()

        // The receiver's next ordinary save, a restart and further passes must not undo
        // or re-record the deletions against anything else.
        _ = try await b.addManualShoppingItem("Salt")
        partner = nil // Release the event store before reopening it, as a relaunch would.
        partner = try engine(b)
        try await partner?.synchronize()
        try await owner.synchronize()
        try await partner?.synchronize()

        let fresh = try CoreDataRecipeRepository(storeURL: root.appendingPathComponent("fresh/store.sqlite"))
        try await engine(fresh).synchronize()
        for peer in [a, b, fresh] {
            let items = try await peer.fetchShoppingItems().filter { !$0.isDeleted }
            XCTAssertEqual(Set(items.map(\.rawText)), ["Flour", "Milk", "Salt"])
            XCTAssertTrue(items.contains { $0.id == concurrent.id })
            XCTAssertFalse(items.contains { $0.id == removed.id || $0.id == purchased.id })
            let meals = try await peer.fetchMeals(from: today, through: today)
            XCTAssertTrue(meals.allSatisfy { $0.id != meal.id || $0.isDeleted })
        }
    }

    func testForeignHouseholdUpdateNeverCommitsOnReceiver() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cloud = root.appendingPathComponent("cloud")
        try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
        let a = try CoreDataRecipeRepository(storeURL: root.appendingPathComponent("a/store.sqlite"))
        let b = try CoreDataRecipeRepository(storeURL: root.appendingPathComponent("b/store.sqlite"))
        let household = try await a.createHousehold(name: "Household")
        let route = HouseholdCloudRoute(householdID: household.id, role: .owner, database: .privateDatabase, zoneName: "test")
        let owner = try EnsemblesReplication(repository: a, route: route, environment: "test",
                                             backend: LocalCloudFileSystem(rootDirectory: cloud.path))
        let receiver = try EnsemblesReplication(repository: b, route: route, environment: "test",
                                                backend: LocalCloudFileSystem(rootDirectory: cloud.path))
        let recipe = try await a.saveRecipe(Recipe(householdID: household.id, name: "Original recipe"), expectedRevision: nil)
        try await owner.synchronize()
        try await receiver.synchronize()

        // Bypass the repository's writer checks to simulate a malformed event from another client.
        try a.storage.transaction {
            let row = try XCTUnwrap(a.storage.find(.recipe, recipe.id.uuidString))
            row.setValue(UUID().uuidString, forKey: CollectionEntity.recipe.field("householdID"))
            row.setValue("Invalid update", forKey: CollectionEntity.recipe.field("name"))
        }
        _ = try? await owner.synchronize()
        do {
            try await receiver.synchronize()
            XCTFail("Sync reported success for a foreign collection edit")
        } catch { }
        let retained = try await b.recipe(id: recipe.id)
        XCTAssertEqual(retained?.householdID, household.id)
        XCTAssertEqual(retained?.name, recipe.name)
    }
}
