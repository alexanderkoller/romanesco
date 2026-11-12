import XCTest
@testable import RomanescoKit

final class M4IntegrationTests: XCTestCase {
    func testLegacyStoreWithoutM3CollectionsMigratesToEmptyCollections() throws {
        let encoded = try JSONEncoder.storage.encode(StoreState.empty(deviceID: UUID()))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "meals")
        object.removeValue(forKey: "recipeRevisions")
        object.removeValue(forKey: "conflictingRecipeIDs")

        let legacy = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        let restored = try JSONDecoder.storage.decode(StoreState.self, from: legacy)
        XCTAssertTrue(restored.meals.isEmpty)
        XCTAssertTrue(restored.recipeRevisions.isEmpty)
        XCTAssertTrue(restored.conflictingRecipeIDs.isEmpty)
    }

    func testLocalDateSurvivesDSTAndTimeZoneChanges() throws {
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        let springDST = try XCTUnwrap(berlin.date(from: DateComponents(year: 2026, month: 3, day: 29, hour: 12)))
        let stored = LocalDate(springDST, calendar: berlin)
        let roundTrip = try JSONDecoder.storage.decode(LocalDate.self, from: JSONEncoder.storage.encode(stored))
        XCTAssertEqual(roundTrip, try LocalDate(year: 2026, month: 3, day: 29))

        var losAngeles = Calendar(identifier: .gregorian)
        losAngeles.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let sameLocalDayWhileTravelling = try XCTUnwrap(losAngeles.date(from: DateComponents(year: 2026, month: 3, day: 29, hour: 12)))
        XCTAssertEqual(roundTrip, LocalDate(sameLocalDayWhileTravelling, calendar: losAngeles))
    }

    func testMealMutationConvergesWithoutCreatingShoppingItems() async throws {
        let transport = InMemoryMutationTransport()
        let first = InMemoryRepository()
        let second = InMemoryRepository()
        let household = try await first.createHousehold(name: "Familie")
        _ = try await transport.upload(try await first.pendingMutations(), householdID: household.id)
        try await second.applyRemoteMutations(try await transport.fetch(householdID: household.id))

        let date = try LocalDate(year: 2026, month: 12, day: 31)
        _ = try await first.saveMeal(MealEntry(householdID: household.id, date: date, recipeTitleSnapshot: "Fondue"), expectedRevision: nil)
        _ = try await transport.upload(try await first.pendingMutations(), householdID: household.id)
        try await second.applyRemoteMutations(try await transport.fetch(householdID: household.id).reversed())

        let meals = try await second.fetchMeals(from: date, through: date)
        let shoppingItems = try await second.fetchShoppingItems()
        XCTAssertEqual(meals.map(\.recipeTitleSnapshot), ["Fondue"])
        XCTAssertTrue(shoppingItems.isEmpty)
    }
}
