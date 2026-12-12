---
title: Two buttons in one List or Form row cancel each other out on iOS unless each gets its own button style
author: Alexander
date: 2026-12-12
branch: main
cost: { minutes: 67, tokens: 445785 }
id: l-53ddb8ff
scope: repo
status: active
replaces: l-e3cf8d51
src: agent
touches:
  - Sources/RomanescoApp/ShoppingViews.swift
  - Sources/RomanescoKit/ShoppingAisleSuggestions.swift
  - Sources/RomanescoKit/Repository.swift
  - Sources/RomanescoKit/SQLiteRepository.swift
  - Tests/RomanescoKitTests/ShoppingAisleSuggestionTests.swift
  - Tests/RomanescoKitTests/DomainRepositoryTests.swift
  - Sources/RomanescoApp/PlanningViews.swift
  - UITests/RomanescoUITests.swift
  - Sources/RomanescoApp/RecipeViews.swift
  - Sources/RomanescoApp/RomanescoTheme.swift
---

## Decided
Confirmed cause of "week paging doesn't work" (#7) and "can't page months in the add-to-plan calendar" (#9): the prev/next buttons sat in one List/Form row with the default button style, so iOS fired both actions per tap (net zero). Fixed with `.buttonStyle(.borderless)` on each arrow. Verified: with the style removed, the new paging UI tests fail exactly as reported.
Shopping category suggestion: an exact remembered category wins, except a remembered "Verschiedenes"/other (that is also the automatic fallback) never hides a keyword default; a shared head noun ("rote Zwiebel" ~ "Zwiebel") is used only when no keyword matches, so "Kokosmilch" does not inherit dairy from "Milch". Longest keyword wins ("Kaffeefilter" household, not drinks).
Recipe cooking scale is device-local, 12 h lifetime, never synced; opening a planned meal sets it to the meal's planned multiplier.
- Every UI test launches with ROMANESCO_DISABLE_APPLE_INTELLIGENCE=1 unless it passes `appleIntelligence: true` to `launch(...)`. With the env var set, AppModel uses `UnavailableCupWeightInferrer`, so cup conversions come only from the curated table and the default fallback.
- A test that wants the real model opts in, reads the AI Integration status first, and throws XCTSkip unless it says "Apple Intelligence verfügbar". It asserts only what holds with or without a model match (the cup becomes grams), never an exact gram value.
- The user asked for this: no test may depend unconditionally on Apple Intelligence.
- Meal plan rows show the title (and notes) only, never "× 2" or any multiplier, and VoiceOver reads just the title. The user ruled this out explicitly.
- The planned multiplier is still stored on the meal. Opening the meal pre-sets the recipe's cooking scale from it, so scaling stays visible in the recipe and nowhere in the plan.

## Tried and ruled out
Shrinking idle empty planner days to 32 pt for issue #2: rejected. The planner deliberately keeps an empty day exactly as tall as a one-line meal row so dragging a meal between days does not shift the week (a UI test asserts it).
- Leaving the model on: testMeasurementConversionAndAisleOrderingControls expected "80 g … Greek yogurt" (the 240 g fallback) but got 82 g on a machine with Apple Intelligence on, because the model matched the reference-only Greek yogurt profile (245 g/cup).

## Watch out
- Several UI tests fail on unchanged main (category rename, English chrome, cup fallback, invitation revoke, sharing participants); the collection-replacement test is timing-flaky. Compare against a baseline before blaming a change.
- In XCUITest, tap a Stepper's decrement via `stepper.buttons.element(boundBy: 0)`; a coordinate tap at the left edge hits the label.

In the code:
- Sources/RomanescoApp/PlanningViews.swift weekNavigator, MealPlanCalendarView.monthButton, emptySlot minHeight
- Sources/RomanescoKit/ShoppingAisleSuggestions.swift; Sources/RomanescoKit/Domain.swift RecipeCookingScaleMemory
- UITests/RomanescoUITests.swift testWeekNavigatorPagesForwardAndBack, testMealDragToEmptyDayPreservesLayoutAndPersists
- Four other UI tests had been failing since mid-November for reasons that had nothing to do with AI. The aisle sheet was renamed to "Kategorien"/"Categories". The current user's row is plain text, not a button. With the keyboard up, swipes did not scroll the recipe editor. The participant rows lacked a contentShape, so taps in the row's middle did nothing (a real app bug, now fixed).
- A planned meal has no visible scale, so UI tests identify it by title and position. The demo seed itself plans a Test-Pasta for the launch day.
- In the code: PlanningViews.swift meal row; the planning.mealAccessibility string was removed from Generated.xcstrings.
