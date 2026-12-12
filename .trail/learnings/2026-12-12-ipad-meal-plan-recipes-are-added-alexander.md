---
title: "iPad meal plan: recipes are added as in the other versions, cards carry photos like the Mac, drop zones look like the iPhone's"
author: Alexander
date: 2026-12-12
branch: main
cost: { minutes: 1, tokens: 12159 }
id: l-f1cd070c
scope: repo
status: active
replaces: l-e165de6b
src: agent
touches:
  - Sources/RomanescoApp/PlanningViews.swift
  - Sources/RomanescoApp/WeeklyMealDrag.swift
---

## Decided
- For the planned iPad app, recipes get into the meal plan only the way they do on iPhone and Mac: from the recipe's "Add to meal plan" button. Dragging is only for moving meals between days.
- The iPad week view is a seven-column grid in the Mac style.
  - Its meal cards are the Mac's: a 4:3 photo on top, then the title in medium weight.
  - Its slots look like the iPhone planner's: an empty day is a thin dashed grey (Divider) outline with "No meal"; the gap a lifted meal leaves is the same outline, blank; the drop zone is a Wash fill with a 1.5 pt dashed Accent border, a filled down-arrow and "Drop here"; 10 pt corners.
  - The gap and the drop zone take the lifted card's height, as on both platforms.
- iPad direction so far (mockups only, no code): Mac-style split layout; the native top tab bar that turns into a sidebar, not a custom bottom tab bar; a cooking view with ingredients and directions side by side and a cooking bar at the bottom (steps, servings, timer).

## Tried and ruled out
- A "drag a recipe onto a day" shelf of recipe photos under the week grid: the user rejected it outright as a feature none of the versions have.
- iPhone-style plain cards without photos on the iPad grid: the user wants the Mac's photo cards there. The iPhone list keeps its plain cards.

## Watch out
- The Mac's own drop slot (8 pt corners, a 6/4 dash, no label) is not the one to copy for iPad. Use the iPhone's indicator.

In the code:
- Sources/RomanescoApp/PlanningViews.swift macCardFace (card face to reuse), emptySlot(on:row:target:topGap:), PlannerDropIndicator, macDropSlot (Mac variant, not for iPad)
- Sources/RomanescoApp/WeeklyMealDrag.swift cardCornerRadius = 10
