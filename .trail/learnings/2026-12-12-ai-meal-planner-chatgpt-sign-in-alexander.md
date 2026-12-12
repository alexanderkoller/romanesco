---
title: "AI meal planner, ChatGPT sign-in and recipe time estimates are parked outside the build; imperfect shopping keyword defaults are accepted"
author: Alexander
date: 2026-12-12
branch: main
cost: { minutes: 21, tokens: 276269 }
id: l-b7aba621
scope: repo
status: active
src: agent
touches:
  - AGENTS.md
  - GEMINI.md
  - Romanesco.xcodeproj/project.pbxproj
  - Sources/RomanescoApp/CupWeightInference.swift
  - Sources/RomanescoApp/HouseholdViews.swift
  - Sources/RomanescoApp/Localizable.xcstrings
  - Sources/RomanescoApp/MacAIPlannerView.swift
  - Sources/RomanescoApp/PlanningViews.swift
  - Sources/RomanescoApp/RecipeViews.swift
  - Sources/RomanescoApp/RomanescoApp.swift
---

## Decided
- For release 1.0 the Mac AI meal planner (ChatGPT and Apple Intelligence) and the Apple Intelligence recipe time/dinner analysis were moved out of the build into Parked/AIMealPlanner/, with a README listing every hook to restore. The owner wanted the Mac `network.server` entitlement gone: only the ChatGPT OAuth loopback listener needed it.
- Recipe detail shows only the recipe's own times; estimates are no longer displayed.
- Stored RecipePlanningAnalysis records and their repository API stay in RomanescoKit: dropping them would be a schema change needing a migration.
- Shopping keyword defaults that pick the wrong aisle for some compounds ("TK-Spinat" → produce, "peanut butter" → dairy) are accepted as fine; the remembered user choice corrects them after one move.
- Appearance defaults to System (was forced Light); UI tests still pin light explicitly.

## Watch out
- MacEntitlementsTests fails on purpose if network.server returns; bring it back only together with the planner, and add the OpenAI data flow to LEGAL.md and the README then.
- The planner's strings remain in the string catalogs and will show as stale; don't remove stale strings if the planner may return (commit 90e82b6 has them).

In the code: Parked/AIMealPlanner/README.md, Sources/RomanescoMac/RomanescoMac.entitlements, Tests/RomanescoKitTests/MacEntitlementsTests.swift, Sources/RomanescoKit/MealPlanningWeekStart.swift, Sources/RomanescoApp/RecipeViews.swift (metadata), Sources/RomanescoKit/ShoppingAisleSuggestions.swift
