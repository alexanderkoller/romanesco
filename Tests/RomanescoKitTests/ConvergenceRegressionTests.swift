import XCTest
@testable import RomanescoKit

final class ConvergenceRegressionTests: XCTestCase {
    func testLegacyPerFieldWinnerKeysCollapseToNewestEntityWinner() throws {
        let device = UUID()
        let entity = UUID()
        let household = UUID()
        let older = MutationVersion(Mutation(id: UUID(), householdID: household, entityKind: .recipe,
                                             entityID: entity, fieldGroup: "content", payload: Data(),
                                             logicalCounter: 2, deviceID: device, createdAt: .distantPast, schemaVersion: 1))
        let newer = MutationVersion(Mutation(id: UUID(), householdID: household, entityKind: .recipe,
                                             entityID: entity, fieldGroup: "deleted", payload: Data(),
                                             logicalCounter: 3, deviceID: device, createdAt: .distantPast, schemaVersion: 1))
        var state = StoreState.empty(deviceID: device)
        state.winningVersions = [
            "recipe:\(entity.uuidString):content": older,
            "recipe:\(entity.uuidString):deleted": newer
        ]
        let decoded = try JSONDecoder.storage.decode(StoreState.self, from: JSONEncoder.storage.encode(state))
        XCTAssertEqual(decoded.winningVersions, ["recipe:\(entity.uuidString)": newer])
    }

    func testCategoryDeletionConvergesRecipeMembership() async throws {
        let transport = InMemoryMutationTransport()
        let source = InMemoryRepository()
        let target = InMemoryRepository()
        let household = try await source.createHousehold(name: "Familie")
        _ = try await transport.upload(try await source.pendingMutations(), householdID: household.id)
        try await target.applyRemoteMutations(try await transport.fetch(householdID: household.id))
        try await source.acknowledgeMutations(Set(try await source.pendingMutations().map(\.id)))

        let category = try await source.saveCategory(RecipeCategory(householdID: household.id, name: "Alt"))
        let recipe = try await source.saveRecipe(Recipe(householdID: household.id, name: "Suppe", categoryIDs: [category.id]), expectedRevision: nil)
        _ = try await transport.upload(try await source.pendingMutations(), householdID: household.id)
        try await target.applyRemoteMutations(try await transport.fetch(householdID: household.id))
        try await source.acknowledgeMutations(Set(try await source.pendingMutations().map(\.id)))

        try await source.deleteCategory(id: category.id)
        _ = try await transport.upload(try await source.pendingMutations(), householdID: household.id)
        try await target.applyRemoteMutations(try await transport.fetch(householdID: household.id).reversed())

        let sourceCategories = try await source.recipe(id: recipe.id)?.categoryIDs
        let targetCategories = try await target.recipe(id: recipe.id)?.categoryIDs
        XCTAssertEqual(sourceCategories, [])
        XCTAssertEqual(targetCategories, [])
    }
}
