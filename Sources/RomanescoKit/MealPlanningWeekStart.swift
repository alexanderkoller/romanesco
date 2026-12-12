import Foundation

/// Preference keys of the weekly planner. The planner and any future AI planner must
/// share `weekStart`, so both show the same week.
public enum MealPlanningPreferenceKeys {
    public static let weekStart = "mealPlanning.weekStart"
}

public enum MealPlanningWeekStart: Int, Codable, CaseIterable, Sendable {
    case sunday = 1
    case monday = 2
    case tuesday = 3
    case wednesday = 4
    case thursday = 5
    case friday = 6
    case saturday = 7

    public static let defaultValue: Self = .saturday

    public static func stored(in defaults: UserDefaults = .standard) -> Self {
        guard defaults.object(forKey: MealPlanningPreferenceKeys.weekStart) != nil,
              let value = Self(rawValue: defaults.integer(forKey: MealPlanningPreferenceKeys.weekStart)) else {
            return defaultValue
        }
        return value
    }

    public func startOfWeek(containing date: LocalDate) -> LocalDate {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let instant = date.date(in: calendar)
        let weekday = calendar.component(.weekday, from: instant)
        let daysSinceStart = (weekday - rawValue + 7) % 7
        let start = calendar.date(byAdding: .day, value: -daysSinceStart, to: instant) ?? instant
        return LocalDate(start, calendar: calendar)
    }

    /// Keeps the same conceptual seven-day interval when its first weekday changes.
    public func reanchoredWeekStart(from visibleWeekStart: LocalDate) -> LocalDate {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let start = visibleWeekStart.date(in: calendar)
        let midpoint = calendar.date(byAdding: .day, value: 3, to: start) ?? start
        return startOfWeek(containing: LocalDate(midpoint, calendar: calendar))
    }
}
