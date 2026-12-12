---
title: "Meal plan cards: one hairline card per meal, aligned with the day name, tap to open, long-press to drag, no photos or grip"
author: Alexander
date: 2026-12-12
branch: main
cost: { minutes: 19, tokens: 189846 }
id: l-0aab1d93
scope: repo
status: active
src: agent
touches:
  - Sources/RomanescoApp/PlanningViews.swift
  - Sources/RomanescoApp/WeeklyMealDrag.swift
---

## Decided
- The user asked for a UI critique because meal cards looked like the week picker and overpowered the day names. Outcome:
  - Week navigator is plain chrome on the canvas (no capsule surface), so it never reads as a meal.
  - Meal cards use the Divider token as a hairline (secondaryInk only under Increase Contrast); the old 50% secondaryInk stroke was the heaviest thing on screen.
  - No divider lines between days: spacing separates them.
  - Card left/right edges align with the day name and date (user preference: "cleaner"), not the card text.
  - One separate card per meal (4 pt gap) instead of one grouped box per day, so a lifted meal is always a whole card and leaves a card-shaped gap.
  - Empty day, the slot a lifted meal leaves, and the drop target are one dashed card shape in three states: neutral "Keine Mahlzeit", blank, and wash fill + dashed accent with "Hier ablegen".
- Opening the recipe stays the primary affordance: the chevron stays, dragging stays a long-press with no handle.
- The whole week must fit on one iPhone screen with one meal per day; day spacing now also subtracts the height of extra meals so busier weeks still fit where possible.

## Tried and ruled out
- Recipe photo thumbnails in planner rows: user rejected as clutter that threatens the one-screen week.
- A trailing drag grip replacing the chevron: hides the primary tap-to-open affordance.
- Solid accent drop block: too much green; replaced by wash + dashed accent.

## Watch out
- The drag snapshot is cut from the cell at the content's height (the gap above a later meal lives in the row inset); keep gaps in listRowInsets, not inside the content, or the lifted card will include the gap.
- Snapshot corner radius and card radius share one constant; change them together.

In the code:
- Sources/RomanescoApp/PlanningViews.swift: weekList, mealRow (listRowInsets/listRowBackground), plannerSurface, emptySlot(topGap:), dayHeader insets, PlannerDropIndicator, sparePerDay calc
- Sources/RomanescoApp/WeeklyMealDrag.swift: cardCornerRadius, resizableSnapshotView crop in track(_:)
