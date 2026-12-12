import Foundation
import RomanescoKit

// Removed from AppModel (Sources/RomanescoApp/RomanescoApp.swift) when the AI meal
// planner was parked. `acceptMealPlanningDraft` calls AppModel's private
// `show(_:)` and `scheduleBackgroundRefresh()`: either paste these members back into
// the AppModel class body, or relax those two methods to internal.
extension AppModel {
    var mealPlanningProvider: MealPlanningAIProvider {
        get {
            guard let raw = UserDefaults.standard.string(forKey: MealPlanningPreferenceKeys.provider),
                  let value = MealPlanningAIProvider(rawValue: raw) else { return .none }
            return value
        }
        set {
            objectWillChange.send()
            UserDefaults.standard.set(newValue.rawValue, forKey: MealPlanningPreferenceKeys.provider)
        }
    }

    @discardableResult
    func acceptMealPlanningDraft(_ draft: MealPlanDraft) async -> Bool {
        guard let household else { return false }
        do {
            let items = draft.assignments.map { assignment in
                MealPlanCommitItem(
                    meal: MealEntry(
                        householdID: household.id,
                        date: assignment.date,
                        slot: assignment.slot,
                        recipeID: assignment.recipeID,
                        recipeTitleSnapshot: assignment.recipeTitle,
                        multiplier: assignment.multiplier
                    ),
                    expectedRecipeRevision: assignment.recipeRevisionID
                )
            }
            _ = try await repository.saveMealPlan(items)
            if let first = draft.assignments.map(\.date).min(),
               let last = draft.assignments.map(\.date).max() {
                await refreshMeals(from: first, through: last)
            }
            scheduleBackgroundRefresh()
            return true
        } catch {
            show(error)
            return false
        }
    }
}
