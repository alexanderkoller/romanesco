---
title: "Marketing site is a bilingual (EN+DE) one-pager for a household of any size, naming Paprika only in the import section"
author: Alexander
date: 2026-11-10
branch: main
cost: { minutes: 20, tokens: 157534 }
id: l-b29e9a1a
scope: repo
status: active
replaces: l-9ae536ad
src: agent
touches:
  - site/tola.toml
  - site/assets/style.css
  - site/lib/copy.typ
  - site/lib/page.typ
  - ".github/workflows/pages.yml"
  - site/README.md
---

## Decided
- Saffron marketing page lives in site/ (Tola 0.7.1), English at / and German at /de/, deployed by .github/workflows/pages.yml.
- Page copy speaks of a household of any size, not two people or a partner.
- Paprika is named only in the "Coming from Paprika?" import section; the footer carries no independence disclaimer, because the owner does not want to foreground how much Paprika inspired the app.
- Headings use Source Serif 4; Fraunces was dropped because its leaning "f" looked crooked to the owner.
- Saffron is not a company: no copyright line naming "Saffron"; the owner publishes under their own name on the App Store.
- Highlights: shared household library, shopping list that merges quantities and can be reordered to match the owner's store, cup/unit conversion as one feature among equals, Paprika import, local-first privacy; the price is "free, no ads, no subscription".

## Tried and ruled out
- Making cup conversion the headline feature: the owner said it must be one prominent feature among others.
- A feature-by-feature Paprika comparison table: ages quickly and foregrounds the inspiration.

## Watch out
- After editing files in site/lib, run tola build --clean; incremental builds miss them.
- The files in screenshots/ are Paprika screenshots, not Saffron; real Saffron screenshots go in site/assets/shots/.

In the code: site/lib/copy.typ (text), site/lib/page.typ (layout, store-url, shots-ready), site/assets/style.css.
