import XCTest
@testable import RomanescoKit

final class PlanningTests: XCTestCase {
    func testReorderedMealPositionsPersistAcrossRestartWithoutShoppingSideEffects() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RomanescoPlanning-\(UUID().uuidString)", isDirectory: true)
        let file = directory.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: directory) }

        let repository = try LocalRepository(fileURL: file)
        let household = try await repository.createHousehold(name: "Plan")
        let day = try LocalDate(year: 2026, month: 11, day: 9)
        let first = try await repository.saveMeal(
            MealEntry(householdID: household.id, date: day, slot: .dinner,
                      position: 0, recipeTitleSnapshot: "First"),
            expectedRevision: nil
        )
        let second = try await repository.saveMeal(
            MealEntry(householdID: household.id, date: day, slot: .dinner,
                      position: 1_024, recipeTitleSnapshot: "Second"),
            expectedRevision: nil
        )

        try await repository.reorderMeals([second, first])

        let reopened = try LocalRepository(fileURL: file)
        let ordered = try await reopened.fetchMeals(from: day, through: day)
        let shoppingItems = try await reopened.fetchShoppingItems()
        XCTAssertEqual(ordered.map(\.recipeTitleSnapshot), ["Second", "First"])
        XCTAssertTrue(shoppingItems.isEmpty)
    }

    func testMoveAppendsAcrossSlotsAndStaleDayReorderIsAtomic() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: file) }
        let sqlite = try LocalRepository(fileURL: file.appendingPathComponent("plan.sqlite"))
        for repository: any RecipeRepository in [InMemoryRepository() as any RecipeRepository, sqlite] {
            let household = try await repository.createHousehold(name: "Plan")
            let origin = try LocalDate(year: 2026, month: 11, day: 13)
            let destination = try LocalDate(year: 2026, month: 11, day: 14)
            let existing = try await repository.appendMeal(
                MealEntry(householdID: household.id, date: destination, slot: .dinner, recipeTitleSnapshot: "Dinner"),
                expectedRevision: nil
            )
            var moving = try await repository.appendMeal(
                MealEntry(householdID: household.id, date: origin, slot: .breakfast, recipeTitleSnapshot: "Breakfast"),
                expectedRevision: nil
            )
            moving.date = destination
            let moved = try await repository.appendMeal(moving, expectedRevision: moving.revisionID)
            XCTAssertGreaterThan(moved.position, existing.position)

            var edited = existing
            edited.notes = "newer edit"
            _ = try await repository.saveMeal(edited, expectedRevision: existing.revisionID)
            let before = try await repository.pendingMutations()
            do {
                try await repository.reorderMeals([moved, existing])
                XCTFail("A stale sibling must invalidate the whole reordering")
            } catch DomainError.conflict {}
            let after = try await repository.pendingMutations()
            XCTAssertEqual(after.map(\.id), before.map(\.id))
            let persisted = try await repository.fetchMeals(from: destination, through: destination)
            XCTAssertEqual(persisted.sorted(by: MealEntry.precedesInDay).map(\.id), [existing.id, moved.id])
        }
    }

    func testShoppingEditsPreserveOtherFieldsAndRejectDeletedOrConflictingItems() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: file) }
        let sqlite = try LocalRepository(fileURL: file.appendingPathComponent("shopping.sqlite"))
        for repository: any RecipeRepository in [InMemoryRepository() as any RecipeRepository, sqlite] {
            _ = try await repository.createHousehold(name: "Shopping")
            let original = try await repository.addManualShoppingItem("Milk")
            try await repository.editShoppingItems([ShoppingItemEdit(original, purchased: true)])
            try await repository.editShoppingItems([ShoppingItemEdit(original, text: "Oat milk")])
            let items = try await repository.fetchShoppingItems()
            let updated = try XCTUnwrap(items.first)
            XCTAssertEqual(updated.displayText, "Oat milk")
            XCTAssertEqual(updated.rawText, "Oat milk")
            XCTAssertTrue(updated.purchased)
            do {
                try await repository.editShoppingItems([ShoppingItemEdit(original, text: "Soy milk")])
                XCTFail("A concurrent rename must produce a conflict")
            } catch DomainError.conflict {}
            let deleted = try await repository.addManualShoppingItem("Bread")
            try await repository.deleteShoppingItem(id: deleted.id)
            do {
                try await repository.editShoppingItems([
                    ShoppingItemEdit(updated, purchased: false), ShoppingItemEdit(deleted, text: "Toast")
                ])
                XCTFail("A stale edit must not resurrect a deleted item")
            } catch DomainError.notFound {}
            let remaining = try await repository.fetchShoppingItems()
            XCTAssertEqual(remaining.map(\.id), [updated.id])
            XCTAssertTrue(try XCTUnwrap(remaining.first).purchased)
        }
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
