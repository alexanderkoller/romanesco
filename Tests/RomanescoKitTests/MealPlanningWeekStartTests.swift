import XCTest
@testable import RomanescoKit

final class MealPlanningWeekStartTests: XCTestCase {
    func testConfigurableMealPlanningWeekStartHandlesSaturdayAndMondayBoundaries() throws {
        let friday = try LocalDate(year: 2026, month: 11, day: 13)
        let saturday = try LocalDate(year: 2026, month: 11, day: 14)

        XCTAssertEqual(
            MealPlanningWeekStart.saturday.startOfWeek(containing: friday),
            try LocalDate(year: 2026, month: 11, day: 7)
        )
        XCTAssertEqual(MealPlanningWeekStart.saturday.startOfWeek(containing: saturday), saturday)
        XCTAssertEqual(
            MealPlanningWeekStart.monday.startOfWeek(containing: friday),
            try LocalDate(year: 2026, month: 11, day: 9)
        )
        XCTAssertEqual(
            MealPlanningWeekStart.monday.reanchoredWeekStart(from: saturday),
            try LocalDate(year: 2026, month: 11, day: 16)
        )
    }

    func testEveryConfiguredWeekStartContainsEveryCivilDateForExactlySevenDays() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let sunday = try LocalDate(year: 2028, month: 2, day: 27)

        for preference in MealPlanningWeekStart.allCases {
            for offset in 0..<7 {
                let instant = calendar.date(
                    byAdding: .day,
                    value: offset,
                    to: sunday.date(in: calendar)
                )!
                let date = LocalDate(instant, calendar: calendar)
                let start = preference.startOfWeek(containing: date)
                let startInstant = start.date(in: calendar)
                let distance = calendar.dateComponents([.day], from: startInstant, to: instant).day
                XCTAssertEqual(calendar.component(.weekday, from: startInstant), preference.rawValue)
                XCTAssertTrue((0..<7).contains(distance ?? -1))
            }
        }
    }
}
