import XCTest
@testable import RomanescoKit

final class AisleOrderTests: XCTestCase {
    func testNormalizationRemovesDuplicatesAndAppendsMissingAisles() {
        let normalized = Aisle.normalizedOrder([.frozen, .produce, .frozen])

        XCTAssertEqual(Array(normalized.prefix(2)), [.frozen, .produce])
        XCTAssertEqual(Set(normalized), Set(Aisle.allCases))
        XCTAssertEqual(normalized.count, Aisle.allCases.count)
        XCTAssertEqual(Aisle.normalizedOrder([]), Aisle.defaultOrder)
    }

    func testCustomAisleSettingsPersistAcrossLocalRepositoryRestart() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RomanescoAisleOrder-\(UUID().uuidString)", isDirectory: true)
        let file = directory.appendingPathComponent("store.json")
        defer { try? FileManager.default.removeItem(at: directory) }

        let first = try LocalRepository(fileURL: file)
        _ = try await first.createHousehold(name: "Familie")
        let custom = Array(Aisle.defaultOrder.reversed())
        let customizations: [Aisle: AisleCustomization] = [
            .produce: AisleCustomization(customName: "Marktstand", color: .violet),
            .frozen: AisleCustomization(color: .coral)
        ]
        let saved = try await first.saveShoppingListSettings(ShoppingListSettings(
            aisleOrder: custom,
            aisleCustomizations: customizations
        ))
        XCTAssertEqual(saved.aisleOrder, custom)
        XCTAssertEqual(saved.aisleCustomizations, customizations)

        let reopened = try LocalRepository(fileURL: file)
        let reopenedSettings = try await reopened.fetchShoppingListSettings()
        XCTAssertEqual(reopenedSettings.aisleOrder, custom)
        XCTAssertEqual(reopenedSettings.aisleCustomizations, customizations)
    }

    func testLegacyStoreWithoutAisleOrderUsesDeterministicDefault() throws {
        let encoded = try JSONEncoder.storage.encode(StoreState.empty(deviceID: UUID()))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "aisleOrder")

        let legacy = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        let restored = try JSONDecoder.storage.decode(StoreState.self, from: legacy)

        XCTAssertEqual(restored.aisleOrder, Aisle.defaultOrder)
        XCTAssertTrue(restored.aisleCustomizations.isEmpty)
    }

    func testPortableExportAndRestoreRetainCustomAisleSettings() async throws {
        let source = InMemoryRepository()
        _ = try await source.createHousehold(name: "Familie")
        let custom: [Aisle] = [.pantry, .produce, .dairy, .bakery, .meatFish, .chilled,
                               .frozen, .beverages, .drugstore, .household, .other]
        let customizations: [Aisle: AisleCustomization] = [
            .pantry: AisleCustomization(customName: "Trockenvorrat", color: .ice)
        ]
        _ = try await source.saveShoppingListSettings(ShoppingListSettings(
            aisleOrder: custom,
            aisleCustomizations: customizations
        ))

        let encoded = try PortableHouseholdCodec.encode(try await source.exportHousehold())
        let portable = try PortableHouseholdCodec.decode(encoded)
        let target = InMemoryRepository()
        try await target.restoreHousehold(portable)
        let restoredSettings = try await target.fetchShoppingListSettings()

        XCTAssertEqual(portable.aisleOrder, custom)
        XCTAssertEqual(portable.aisleCustomizations, customizations)
        XCTAssertEqual(restoredSettings.aisleOrder, custom)
        XCTAssertEqual(restoredSettings.aisleCustomizations, customizations)
    }

    func testLegacyPortableBackupUsesDefaultOrder() throws {
        let household = Household(name: "Alt")
        let data = try JSONSerialization.data(withJSONObject: [
            "formatVersion": 1,
            "exportedAt": 0,
            "household": try JSONSerialization.jsonObject(with: JSONEncoder.portable.encode(household)),
            "recipes": [], "categories": [], "shoppingItems": [], "meals": [], "assets": [:]
        ])

        let decoded = try PortableHouseholdCodec.decode(data)

        XCTAssertEqual(decoded.aisleOrder, Aisle.defaultOrder)
        XCTAssertTrue(decoded.aisleCustomizations.isEmpty)
    }

    func testConcurrentOrdersConvergeUsingMutationTotalOrder() async throws {
        let first = InMemoryRepository(seed: .empty(deviceID: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!))
        let second = InMemoryRepository(seed: .empty(deviceID: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!))
        let household = try await first.createHousehold(name: "Familie")
        let bootstrap = try await first.pendingMutations()
        try await second.applyRemoteMutations(bootstrap)
        try await first.acknowledgeMutations(Set(bootstrap.map(\.id)))

        let firstOrder = Array(Aisle.defaultOrder.reversed())
        let secondOrder = Array(Aisle.defaultOrder.dropFirst()) + [Aisle.defaultOrder[0]]
        _ = try await first.saveShoppingListSettings(ShoppingListSettings(
            aisleOrder: firstOrder,
            aisleCustomizations: [.produce: AisleCustomization(customName: "First", color: .clay)]
        ))
        _ = try await second.saveShoppingListSettings(ShoppingListSettings(
            aisleOrder: secondOrder,
            aisleCustomizations: [.produce: AisleCustomization(customName: "Second", color: .blue)]
        ))
        let firstMutations = try await first.pendingMutations()
        let secondMutations = try await second.pendingMutations()

        try await first.applyRemoteMutations(secondMutations.reversed())
        try await second.applyRemoteMutations(firstMutations.reversed())

        let firstResult = try await first.fetchShoppingListSettings()
        let secondResult = try await second.fetchShoppingListSettings()
        let secondHousehold = try await second.currentHousehold()
        XCTAssertEqual(firstResult, secondResult)
        XCTAssertEqual(firstResult.aisleOrder, secondOrder, "Higher device ID wins equal logical counters deterministically")
        XCTAssertEqual(firstResult.aisleCustomizations[.produce]?.customName, "Second")
        XCTAssertEqual(firstResult.aisleCustomizations[.produce]?.color, .blue)
        XCTAssertEqual(Set(firstResult.aisleOrder), Set(Aisle.allCases))
        XCTAssertEqual(household.id, secondHousehold?.id)
    }

    func testInvalidCustomNameDoesNotPublishSettingsOrMutation() async throws {
        let repository = InMemoryRepository()
        _ = try await repository.createHousehold(name: "Familie")
        let before = try await repository.pendingMutations()
        let invalid = AisleCustomization(customName: String(repeating: "x", count: 81), color: .leaf)

        do {
            _ = try await repository.saveShoppingListSettings(ShoppingListSettings(
                aisleCustomizations: [.produce: invalid]
            ))
            XCTFail("An overlong shopping category name must be rejected")
        } catch let error as DomainError {
            guard case .validation = error else { return XCTFail("Expected validation error, got \(error)") }
        }

        let settingsAfterFailure = try await repository.fetchShoppingListSettings()
        let mutationsAfterFailure = try await repository.pendingMutations()
        XCTAssertEqual(settingsAfterFailure, ShoppingListSettings())
        XCTAssertEqual(mutationsAfterFailure, before)
    }
}
