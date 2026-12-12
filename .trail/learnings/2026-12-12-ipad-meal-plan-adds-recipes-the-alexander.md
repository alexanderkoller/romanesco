---
title: "iPad meal plan adds recipes the same way as the other versions, with no drag-from-a-recipe-list, and uses the iPhone's drop zones"
author: Alexander
date: 2026-12-12
branch: main
cost: { minutes: 2, tokens: 30797 }
id: l-e165de6b
scope: repo
status: active
src: agent
touches:
  - ".github/readme/library.png"
  - ".github/readme/plan.png"
  - ".github/readme/recipe.png"
  - ".github/readme/shopping.png"
  - README.md
  - Scripts/showcase-mac.sh
  - Sources/RomanescoApp/Localizable.xcstrings
  - Sources/RomanescoApp/MacWindowSnapshot.swift
  - Sources/RomanescoApp/PhotoCookingViews.swift
  - Sources/RomanescoApp/PlanningViews.swift
---

## Decided
- For the planned iPad app, recipes get into the meal plan only the way they do on iPhone and Mac: from the recipe's "Add to meal plan" button. Dragging is only for moving meals between days.
- The iPad week view is a seven-column grid in the Mac style, but its slots must look like the iPhone planner's:
  - empty day: a thin dashed grey (Divider) outline with "No meal";
  - the gap a lifted meal leaves: the same outline, blank;
  - drop zone: Wash fill, a 1.5 pt dashed Accent border, a filled down-arrow and "Drop here";
  - cards: 10 pt corners and a 44 pt minimum height.
- iPad direction so far (mockups only, no code): Mac-style split layout; the native top tab bar that turns into a sidebar, not a custom bottom tab bar; a cooking view with ingredients and directions side by side and a cooking bar at the bottom (steps, servings, timer).

## Tried and ruled out
- A "drag a recipe onto a day" shelf of recipe photos under the week grid: the user rejected it outright as a feature none of the versions have.

## Watch out
- The Mac calendar uses its own drop-slot style (8 pt corners, a different dash, photo cards). The user wants the iPhone's style on iPad, not the Mac's.

In the code:
- Sources/RomanescoApp/PlanningViews.swift emptySlot(on:row:target:topGap:), PlannerDropIndicator, macDropSlot (Mac variant, not for iPad)
- Sources/RomanescoApp/WeeklyMealDrag.swift cardCornerRadius = 10
