---
title: "The Mac showcase runs as a second app instance on its own store, selected explicitly so it never adopts the real iCloud route"
author: Alexander
date: 2026-12-12
branch: main
cost: { minutes: 1, tokens: 2591 }
id: l-88f39155
scope: repo
status: active
src: agent
---

## Decided
Mac screenshots use the showcase library in a separate store, because the user must keep the real library available. Scripts/showcase-mac.sh generates the store with Showcase/Generator, copies it into the sandbox container under Application Support/Romanesco/UITests/showcase, and opens a second instance with `open -n --env ROMANESCO_UI_TEST_STORE_ID=showcase`. A store identifier disables iCloud for that process, so nothing is uploaded. A normal launch still opens the real library, and both can run at once.

## Watch out
The script also writes `active-store-<RomanescoCloudEnvironment>.json` = {"format":"coreData"} next to the store. Otherwise the first launch would read the saved iCloud route from UserDefaults, which the real library shares, and attach it to the showcase selection.
Don't pass ROMANESCO_UI_TEST_RESET, because it deletes the seeded store and resets the shared real preferences (appearance, week start, units).
The showcase meal plan assumes the Saturday week start, because preferences are shared with the real app.
