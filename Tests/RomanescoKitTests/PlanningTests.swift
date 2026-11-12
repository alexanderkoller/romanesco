import XCTest
@testable import RomanescoKit

final class PlanningTests: XCTestCase {
    func testReorderedMealPositionsPersistAcrossRestartWithoutShoppingSideEffects() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RomanescoPlanning-\(UUID().uuidString)", isDirectory: true)
        let file = directory.appendingPathComponent("store.json")
        defer { try? FileManager.default.removeItem(at: directory) }

        let repository = try LocalRepository(fileURL: file)
        let household = try await repository.createHousehold(name: "Plan")
        let day = try LocalDate(year: 2026, month: 11, day: 9)
        var first = try await repository.saveMeal(
            MealEntry(householdID: household.id, date: day, slot: .dinner,
                      position: 0, recipeTitleSnapshot: "First"),
            expectedRevision: nil
        )
        var second = try await repository.saveMeal(
            MealEntry(householdID: household.id, date: day, slot: .dinner,
                      position: 1_024, recipeTitleSnapshot: "Second"),
            expectedRevision: nil
        )

        first.position = 1_024
        second.position = 0
        first = try await repository.saveMeal(first, expectedRevision: first.revisionID)
        second = try await repository.saveMeal(second, expectedRevision: second.revisionID)

        let reopened = try LocalRepository(fileURL: file)
        let ordered = try await reopened.fetchMeals(from: day, through: day)
        let shoppingItems = try await reopened.fetchShoppingItems()
        XCTAssertEqual(ordered.map(\.recipeTitleSnapshot), ["Second", "First"])
        XCTAssertTrue(shoppingItems.isEmpty)
    }

    func testMealLifecycleAndRevisionConflict() async throws {
        let repository = InMemoryRepository()
        let household = try await repository.createHousehold(name: "Plan")
        let day = try LocalDate(year: 2026, month: 11, day: 8)
        let created = try await repository.saveMeal(
            MealEntry(householdID: household.id, date: day, recipeTitleSnapshot: "Suppe"),
            expectedRevision: nil
        )
        XCTAssertNotEqual(created.revisionID, UUID())

        var edited = created
        edited.notes = "Gäste"
        edited.multiplier = 2
        let saved = try await repository.saveMeal(edited, expectedRevision: created.revisionID)
        XCTAssertEqual(saved.notes, "Gäste")
        XCTAssertNotEqual(saved.revisionID, created.revisionID)

        do {
            _ = try await repository.saveMeal(edited, expectedRevision: created.revisionID)
            XCTFail("A stale edit must be rejected")
        } catch DomainError.conflict {}

        try await repository.deleteMeal(id: saved.id)
        let remaining = try await repository.fetchMeals(from: day, through: day)
        XCTAssertTrue(remaining.isEmpty)
    }

    func testMealFetchIncludesBoundariesAndUsesSlotThenPositionOrder() async throws {
        let repository = InMemoryRepository()
        let household = try await repository.createHousehold(name: "Plan")
        let before = try LocalDate(year: 2026, month: 11, day: 1)
        let first = try LocalDate(year: 2026, month: 11, day: 2)
        let last = try LocalDate(year: 2026, month: 11, day: 8)
        let after = try LocalDate(year: 2026, month: 11, day: 9)
        let values = [
            MealEntry(householdID: household.id, date: before, recipeTitleSnapshot: "Before"),
            MealEntry(householdID: household.id, date: first, slot: .dinner, position: 1, recipeTitleSnapshot: "Dinner 2"),
            MealEntry(householdID: household.id, date: first, slot: .breakfast, position: 0, recipeTitleSnapshot: "Breakfast"),
            MealEntry(householdID: household.id, date: first, slot: .dinner, position: 0, recipeTitleSnapshot: "Dinner 1"),
            MealEntry(householdID: household.id, date: last, slot: .lunch, recipeTitleSnapshot: "Last"),
            MealEntry(householdID: household.id, date: after, recipeTitleSnapshot: "After")
        ]
        for value in values { _ = try await repository.saveMeal(value, expectedRevision: nil) }

        let result = try await repository.fetchMeals(from: first, through: last)
        XCTAssertEqual(result.map(\.recipeTitleSnapshot), ["Breakfast", "Dinner 1", "Dinner 2", "Last"])
    }

    func testInvalidCalendarDateIsRejected() {
        XCTAssertThrowsError(try LocalDate(year: 2026, month: 2, day: 30))
    }
}
