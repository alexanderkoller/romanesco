import Foundation
import XCTest
@testable import RomanescoKit

final class ReleaseRepositoryAdversarialTests: XCTestCase {
    func testInMemoryCorruptRemoteBatchRollsBackEveryMutationAndCanRetry() async throws {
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

        let target = InMemoryRepository()
        await XCTAssertThrowsErrorAsync {
            try await target.applyRemoteMutations([householdMutation, corruptRecipeMutation])
        }
        let householdAfterFailure = try await target.currentHousehold()
        let recipesAfterFailure = try await target.fetchRecipes(query: RecipeQuery())
        XCTAssertNil(householdAfterFailure, "A failed batch must not publish its valid prefix")
        XCTAssertTrue(recipesAfterFailure.isEmpty)

        try await target.applyRemoteMutations([householdMutation, recipeMutation])
        let appliedHousehold = try await target.currentHousehold()
        let appliedRecipes = try await target.fetchRecipes(query: RecipeQuery())
        XCTAssertEqual(appliedHousehold?.id, household.id)
        XCTAssertEqual(appliedRecipes.map(\.name), ["Remote recipe"])
    }

    func testRemoteRecipePayloadCannotEscapeEnvelopeEntityIdentity() async throws {
        let target = InMemoryRepository()
        let household = try await target.createHousehold(name: "Local")
        let envelopeID = UUID()
        let hiddenPayloadID = UUID()
        let payload = Recipe(id: hiddenPayloadID, householdID: household.id, name: "Mismatched")
        let mutation = try makeMutation(
            value: payload,
            householdID: household.id,
            kind: .recipe,
            entityID: envelopeID,
            counter: 100
        )

        await XCTAssertThrowsErrorAsync {
            try await target.applyRemoteMutations([mutation])
        }
        let envelopeRecipe = try await target.recipe(id: envelopeID)
        let hiddenRecipe = try await target.recipe(id: hiddenPayloadID)
        XCTAssertNil(envelopeRecipe)
        XCTAssertNil(hiddenRecipe)
    }

    func testRemoteRecipePayloadCannotSmuggleForeignHouseholdOwnership() async throws {
        let target = InMemoryRepository()
        let household = try await target.createHousehold(name: "Local")
        let recipeID = UUID()
        let payload = Recipe(id: recipeID, householdID: UUID(), name: "Foreign payload")
        let mutation = try makeMutation(
            value: payload,
            householdID: household.id,
            kind: .recipe,
            entityID: recipeID,
            counter: 100
        )

        await XCTAssertThrowsErrorAsync {
            try await target.applyRemoteMutations([mutation])
        }
        let smuggledRecipe = try await target.recipe(id: recipeID)
        XCTAssertNil(smuggledRecipe)
    }

    func testSQLiteRemoteRecipePayloadCannotEscapeEnvelopeEntityIdentity() async throws {
        let directory = temporaryDirectory("remote-envelope")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let target = try LocalRepository(fileURL: directory.appendingPathComponent("store.sqlite"))
        let household = try await target.createHousehold(name: "Local")
        let envelopeID = UUID()
        let hiddenPayloadID = UUID()
        let payload = Recipe(id: hiddenPayloadID, householdID: household.id, name: "Mismatched")
        let mutation = try makeMutation(
            value: payload,
            householdID: household.id,
            kind: .recipe,
            entityID: envelopeID,
            counter: 100
        )

        await XCTAssertThrowsErrorAsync {
            try await target.applyRemoteMutations([mutation])
        }
        let envelopeRecipe = try await target.recipe(id: envelopeID)
        let hiddenRecipe = try await target.recipe(id: hiddenPayloadID)
        let integrity = try await target.sqliteIntegrityCheck()
        XCTAssertNil(envelopeRecipe)
        XCTAssertNil(hiddenRecipe)
        XCTAssertTrue(integrity)
        await target.closeSQLiteForTesting()
    }

    func testStaleMealUpdateIsSideEffectFreeInMemoryAndSQLite() async throws {
        let memory = InMemoryRepository()
        try await assertStaleMealUpdateIsSideEffectFree(memory)

        let directory = temporaryDirectory("stale-meal")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let sqlite = try LocalRepository(fileURL: directory.appendingPathComponent("store.sqlite"))
        try await assertStaleMealUpdateIsSideEffectFree(sqlite)
        let integrity = try await sqlite.sqliteIntegrityCheck()
        XCTAssertTrue(integrity)
        await sqlite.closeSQLiteForTesting()
    }

    func testSQLiteDeleteRestoreHistoryAndOutboxSurviveRestart() async throws {
        let directory = temporaryDirectory("delete-restore")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let databaseURL = directory.appendingPathComponent("store.sqlite")
        var repository: LocalRepository? = try LocalRepository(fileURL: databaseURL)
        let household = try await repository!.createHousehold(name: "History")
        let saved = try await repository!.saveRecipe(
            Recipe(householdID: household.id, name: "Keep history"),
            expectedRevision: nil
        )
        try await repository!.deleteRecipe(id: saved.id)
        _ = try await repository!.restoreRecipe(id: saved.id)

        let expectedMutationIDs = try await repository!.pendingMutations().map(\.id)
        let expectedSources = try await repository!.recipeRevisions(id: saved.id).map(\.source)
        XCTAssertEqual(Array(expectedSources.suffix(2)), ["local-delete", "local-restore"])
        await repository!.closeSQLiteForTesting()
        repository = nil

        let reopened = try LocalRepository(fileURL: databaseURL)
        let reopenedRecipe = try await reopened.recipe(id: saved.id)
        let reopenedSources = try await reopened.recipeRevisions(id: saved.id).map(\.source)
        let reopenedMutationIDs = try await reopened.pendingMutations().map(\.id)
        var query = RecipeQuery()
        query.text = "Keep history"
        let searchIDs = try await reopened.fetchRecipes(query: query).map(\.id)
        let integrity = try await reopened.sqliteIntegrityCheck()
        XCTAssertEqual(reopenedRecipe?.name, "Keep history")
        XCTAssertEqual(reopenedSources, expectedSources)
        XCTAssertEqual(reopenedMutationIDs, expectedMutationIDs)
        XCTAssertEqual(searchIDs, [saved.id])
        XCTAssertTrue(integrity)
        await reopened.closeSQLiteForTesting()
    }

    private func assertStaleMealUpdateIsSideEffectFree(
        _ repository: any RecipeRepository,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        let household = try await repository.createHousehold(name: "Meals")
        let date = try LocalDate(year: 2028, month: 2, day: 29)
        let saved = try await repository.saveMeal(
            MealEntry(householdID: household.id, date: date, recipeTitleSnapshot: "Dinner"),
            expectedRevision: nil
        )
        let mutationsBefore = try await repository.pendingMutations()
        var stale = saved
        stale.recipeTitleSnapshot = "Stale overwrite"

        do {
            _ = try await repository.saveMeal(stale, expectedRevision: UUID())
            XCTFail("A stale meal revision must be rejected", file: file, line: line)
        } catch let error as DomainError {
            XCTAssertEqual(error, .conflict, file: file, line: line)
        }

        let meals = try await repository.fetchMeals(from: date, through: date)
        XCTAssertEqual(meals.map(\.recipeTitleSnapshot), ["Dinner"], file: file, line: line)
        let mutationsAfter = try await repository.pendingMutations()
        XCTAssertEqual(mutationsAfter, mutationsBefore, file: file, line: line)
    }

    private func makeMutation<T: Encodable>(
        value: T,
        householdID: UUID,
        kind: Mutation.EntityKind,
        entityID: UUID,
        counter: Int64
    ) throws -> Mutation {
        Mutation(
            id: UUID(), householdID: householdID, entityKind: kind, entityID: entityID,
            fieldGroup: "content", payload: try JSONEncoder.storage.encode(value),
            logicalCounter: counter, deviceID: UUID(), createdAt: .now, schemaVersion: 1
        )
    }

    private func temporaryDirectory(_ label: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("romanesco-release-\(label)-\(UUID().uuidString)", isDirectory: true)
    }
}

private func XCTAssertThrowsErrorAsync(
    _ expression: () async throws -> Void,
    file: StaticString = #filePath,
    line: UInt = #line
) async {
    do {
        try await expression()
        XCTFail("Expected operation to throw", file: file, line: line)
    } catch { }
}
