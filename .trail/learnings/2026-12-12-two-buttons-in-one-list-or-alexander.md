---
title: Two buttons in one List or Form row cancel each other out on iOS unless each gets its own button style
author: Alexander
date: 2026-12-12
branch: main
cost: { minutes: 4, tokens: 157027 }
id: l-e3cf8d51
scope: repo
status: active
src: agent
touches:
  - Sources/RomanescoApp/PlanningViews.swift
  - UITests/RomanescoUITests.swift
  - Sources/RomanescoKit/Repository.swift
  - Sources/RomanescoKit/SQLiteRepository.swift
  - Sources/RomanescoApp/RomanescoApp.swift
---

## Decided
Likely root cause of "week paging doesn't work" (#7) and "can't page months in the add-to-plan calendar" (#9): the prev/next buttons sit together in a single List/Form row with the default button style. On iOS the whole row then acts as one button and fires both actions, so back+forward nets to no change. Fix direction: `.buttonStyle(.borderless)` (or `.plain`) on each button, or move the control out of the List/Form. Not yet verified in the simulator when written.

## Watch out
- The existing UI test only taps `planning.nextWeek` and asserts nothing about the visible week, so it passes even when paging is broken. Assert the range/month title actually changes.
- Shopping-category memory already exists: the newest item with the same normalized ingredient identity (deleted/tombstoned items included) supplies the aisle; otherwise only a short dairy list, then "other". It has no tests; failures are most likely identity mismatches (plural, adjectives, English vs German).
- Category pickers sort aisles alphabetically on purpose (`aislePickerOrder`), not by the user's drag order — issue #8 asks to change that.

In the code:
- Sources/RomanescoApp/PlanningViews.swift weekNavigator (inside weekList List section), MealPlanCalendarView.monthButton (inside a Form row)
- UITests/RomanescoUITests.swift ~L433 taps planning.nextWeek without assertion
- Sources/RomanescoKit/Repository.swift preferredAisle(for:), Sources/RomanescoKit/SQLiteRepository.swift preferredAisle(for:)
- Sources/RomanescoApp/RomanescoApp.swift aislePickerOrder
