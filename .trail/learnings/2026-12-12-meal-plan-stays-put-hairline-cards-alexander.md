---
title: "Meal plan stays put: hairline cards aligned with day names, spacing fixed by screen height, release anywhere over a highlighted day drops"
author: Alexander
date: 2026-12-12
branch: main
cost: { minutes: 3, tokens: 27376 }
id: l-5525fb46
scope: repo
status: active
replaces: l-0aab1d93
src: agent
touches:
  - Sources/RomanescoApp/PlanningViews.swift
  - Sources/RomanescoApp/WeeklyMealDrag.swift
  - UITests/RomanescoUITests.swift
---

## Decided
- iOS planner look: week navigator is plain chrome; one hairline card (Divider token) per meal, 4 pt apart; card edges align with the day name and date; no dividers between days. Tap opens the recipe (chevron stays); long-press drags, no grip, no photos.
- Empty day, the gap a lifted meal leaves, and the drop target share one dashed card shape: "Keine Mahlzeit", blank, then wash + dashed accent "Hier ablegen".
- The display must stay stable: font size never changes and the top of the week never moves. Day spacing depends on screen height only, never on how many meals there are; a week with extra meals scrolls.
- Whenever a day shows its green drop zone, releasing anywhere over that day (header, its meals, the zone) drops there. Only releasing over no day (outside the list, back over the meal's own slot) cancels. The user found exact-zone dropping too demanding.

## Tried and ruled out
- Shrinking day spacing when a day has extra meals so busier weeks fit: rejected, it moved the whole week (the user read it as resizing). A UI test now asserts the first header stays put after appending.
- Photo thumbnails and a trailing drag grip: clutter / hid tap-to-open.
- Requiring release inside the drop zone itself: too strict.

## Watch out
- The drag snapshot is cut at the content's height; keep the gap between cards in listRowInsets, not in the content. Card and snapshot share one corner-radius constant.

In the code:
- Sources/RomanescoApp/PlanningViews.swift sparePerDay, weekList, mealRow, emptySlot(topGap:), dayHeader insets, PlannerDropIndicator
- Sources/RomanescoApp/WeeklyMealDrag.swift track(_:) .ended drops on hoveredDay; cardCornerRadius
- UITests testMealDragToEmptyDayPreservesLayoutAndPersists, testMealDragAppendsAnywhereOverOccupiedDay
