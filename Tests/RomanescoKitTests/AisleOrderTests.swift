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

    func testCustomOrderPersistsAcrossLocalRepositoryRestart() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RomanescoAisleOrder-\(UUID().uuidString)", isDirectory: true)
        let file = directory.appendingPathComponent("store.json")
        defer { try? FileManager.default.removeItem(at: directory) }

        let first = try LocalRepository(fileURL: file)
        _ = try await first.createHousehold(name: "Familie")
        let custom = Array(Aisle.defaultOrder.reversed())
        let saved = try await first.saveAisleOrder(custom)
        XCTAssertEqual(saved, custom)

        let reopened = try LocalRepository(fileURL: file)
        let reopenedOrder = try await reopened.fetchAisleOrder()
        XCTAssertEqual(reopenedOrder, custom)
    }

    func testLegacyStoreWithoutAisleOrderUsesDeterministicDefault() throws {
        let encoded = try JSONEncoder.storage.encode(StoreState.empty(deviceID: UUID()))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "aisleOrder")

        let legacy = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        let restored = try JSONDecoder.storage.decode(StoreState.self, from: legacy)

        XCTAssertEqual(restored.aisleOrder, Aisle.defaultOrder)
    }

    func testPortableExportAndRestoreRetainCustomOrder() async throws {
        let source = InMemoryRepository()
        _ = try await source.createHousehold(name: "Familie")
        let custom: [Aisle] = [.pantry, .produce, .dairy, .bakery, .meatFish, .chilled,
                               .frozen, .beverages, .drugstore, .household, .other]
        _ = try await source.saveAisleOrder(custom)

        let encoded = try PortableHouseholdCodec.encode(try await source.exportHousehold())
        let portable = try PortableHouseholdCodec.decode(encoded)
        let target = InMemoryRepository()
        try await target.restoreHousehold(portable)
        let restoredOrder = try await target.fetchAisleOrder()

        XCTAssertEqual(portable.aisleOrder, custom)
        XCTAssertEqual(restoredOrder, custom)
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
        _ = try await first.saveAisleOrder(firstOrder)
        _ = try await second.saveAisleOrder(secondOrder)
        let firstMutations = try await first.pendingMutations()
        let secondMutations = try await second.pendingMutations()

        try await first.applyRemoteMutations(secondMutations.reversed())
        try await second.applyRemoteMutations(firstMutations.reversed())

        let firstResult = try await first.fetchAisleOrder()
        let secondResult = try await second.fetchAisleOrder()
        let secondHousehold = try await second.currentHousehold()
        XCTAssertEqual(firstResult, secondResult)
        XCTAssertEqual(firstResult, secondOrder, "Higher device ID wins equal logical counters deterministically")
        XCTAssertEqual(Set(firstResult), Set(Aisle.allCases))
        XCTAssertEqual(household.id, secondHousehold?.id)
    }
}
