import XCTest
@testable import SaffronKit

final class PlanningTests: XCTestCase {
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
