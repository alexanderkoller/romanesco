---
title: Marketing site is a bilingual (EN+DE) one-pager that names Paprika openly as a migration path
author: Alexander
date: 2026-11-10
branch: main
cost: { minutes: 1, tokens: 0 }
id: l-9ae536ad
scope: repo
status: active
src: agent
---

## Decided
- The Saffron marketing page is a single page in English and German, built with Tola and deployed to GitHub Pages by a GitHub Action.
- Download button is a placeholder until an App Store or TestFlight URL exists; page is served from the repo's Pages URL.
- Paprika is mentioned openly in a "Coming from Paprika?" import section, with a not-affiliated disclaimer.
- Highlights besides unit conversion: shared household library, Paprika import, local-first privacy, scaling plus smart shopping list.
- Wording for price: "Free, no ads, no subscription".

## Tried and ruled out
- English only or German only: the user wanted both languages.
- Not naming Paprika: the user preferred being explicit about the migration path.
- A feature-by-feature comparison table versus Paprika: riskier and ages quickly.

## Watch out
- The files in screenshots/ are Paprika screenshots, not Saffron, so real Saffron screenshots are needed for the page.

In the code: planned site/ directory (Tola project) and .github/workflows/pages.yml, not yet created.
