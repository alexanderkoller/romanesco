---
title: Website copy must only claim what the app verifiably does; the owner caught repeated overclaims
author: Alexander
date: 2026-11-10
branch: main
cost: { minutes: 9, tokens: 137230 }
id: l-04496999
scope: repo
status: active
replaces: l-b29e9a1a
src: agent
touches:
  - site/lib/copy.typ
  - site/assets/style.css
  - site/README.md
  - site/lib/page.typ
  - site/assets/aisles.js
  - site/tola.toml
  - Sources/SaffronKit/Measurements.swift
  - Sources/SaffronApp/ShoppingViews.swift
  - Sources/SaffronApp/SaffronTheme.swift
  - Sources/SaffronApp/HouseholdViews.swift
---

## Decided
- Every claim on the Saffron marketing page (site/lib/copy.typ) is verified against the Swift code before it is written. The owner repeatedly caught invented functionality: a "cooking mode", a "preview" on Paprika file import, "left as written" for unknown cup ingredients, and wrong numbers.
- Verified facts: the app's cup is 240 ml; flour is 120 g per cup (King Arthur-style chart); unknown ingredients get an Apple Intelligence estimate (on-device, supported iPhones) that the user confirms, corrects, or rejects by keeping the original; Paprika file import imports directly and shows an imported/updated/skipped summary; URL and text imports have a review screen and read the clipboard only on tap; the shopping aisle order is user-draggable (Settings sheet "Reihenfolge im Supermarkt") and saved.
- The aisle reordering is shown as a live draggable demo (site/assets/aisles.js), because the owner said it is a standout feature.
- Page copy speaks of a household of any size; Paprika is named only as one import source in the "Coming from another recipe app?" section; no company copyright line, since Saffron is not a company.
- Headings use Source Serif 4 (Fraunces' leaning "f" was disliked). Cup conversion stays one feature among equals.

## Tried and ruled out
- Advertising a "cooking mode": the owner says the app has no separate cooking mode, even though CookingModeView exists as a full-screen cover from recipe detail.
- A Paprika independence disclaimer in the footer and "Paprika" in a heading: the owner does not want to foreground the inspiration.

## Watch out
- Run tola build --clean after editing site/lib; incremental builds miss it.
- The files in screenshots/ are Paprika screenshots, not Saffron; real ones go in site/assets/shots/ (recipe, sharing, library, plan, history).

In the code: site/lib/copy.typ, site/lib/page.typ, site/assets/style.css, site/assets/aisles.js, Sources/SaffronKit/Measurements.swift (cup values), Sources/SaffronApp/ShoppingViews.swift (aisle order sheet).
