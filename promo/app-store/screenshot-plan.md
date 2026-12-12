# Screenshot plan (iPhone and Mac)

For the App Store (iPhone 6.9", 1320 × 2868) and the README. Light mode,
English UI, US region (dates read "Dec 12"), showcase library from
`Scripts/showcase-simulator.sh` on the iPhone 18 Pro Max simulator.

The order follows the README: a recipe to cook, then shop, plan, the shared
collection, and the details (scaling, picking ingredients, store order,
honest conversions). The first three appear in search results.

Paths below are relative to `promo/app-store/`.

**Captions are yours to edit.** Edit them in `ios/captions-en.json` and
`ios/captions-de.json`, then run from the repository root:

    swift ~/Documents/workspace/app-store-style/tools/frame/frame.swift \
      promo/app-store/ios/captions-en.json promo/app-store/ios/captures promo/app-store/ios/framed-en
    swift ~/Documents/workspace/app-store-style/tools/frame/frame.swift \
      promo/app-store/ios/captions-de.json promo/app-store/ios/captures promo/app-store/ios/framed-de

Captures: `ios/captures/`. Framed upload images: `ios/framed-en/` and
`ios/framed-de/` (German captions over the same English captures).

Alternate (not in `promo/`, kept in the private `Design/AppStore/ios-en/`):
`alt-cup-review-apple-intelligence.png` shows Apple
Intelligence's suggestion for blueberries. It suggests "Dried Cranberries" at
114 g per cup, which is wrong for fresh blueberries, so it isn't in the set.

## Dropped from the earlier plan

- **Web import.** The review sheet shows the source website's host and its
  photo. A recipe site's photo isn't ours to use, and a local test page would
  show "localhost". Possible later: import from a recipe page we publish
  ourselves with a licensed photo.
- **Sync and sharing.** Simulator builds have no iCloud, so the settings
  screen can't show a real shared household. Capture it on a phone with the
  CloudKit build if wanted.

## Language

App Store Connect keeps screenshots per localization; a localization without
its own screenshots uses the primary language's. Plan: primary language
English (U.S.) with these screenshots; German localization with German text and
the same English captures under German captions (`framed-de/`) until German captures are made (German UI needs
German recipe content, which the showcase doesn't have yet).

## Mac

Window captures from `Scripts/showcase-mac.sh --snapshot planning,recipes,shopping
--appearance light` (1440 × 900 pt window, 2880 × 1800 px, opaque),
showcase library, English UI. The script writes to `screenshots/mac`; the chosen
captures were copied to `mac/captures/`.

The Mac App Store needs 16:10 images without alpha (1280 × 800, 1440 × 900,
2560 × 1600 or 2880 × 1800). The captures already meet that and can be uploaded
as they are. For the headline style, the framer puts each window on a
2880 × 1800 canvas:

    swift ~/Documents/workspace/app-store-style/tools/frame/frame.swift \
      promo/app-store/mac/captions-en.json promo/app-store/mac/captures \
      promo/app-store/mac/framed-en --size 2880x1800
    swift ~/Documents/workspace/app-store-style/tools/frame/frame.swift \
      promo/app-store/mac/captions-de.json promo/app-store/mac/captures \
      promo/app-store/mac/framed-de --size 2880x1800

Light mode only; dark-mode screenshots were dropped from the set.

Visible in the Mac captures: "0.5 lemon" (recipe), "2 lemon", "2 onion",
"0.5 gallon oat milk" and three conversion warnings (shopping). The week
header shows "12 – 18 Dec 2026", the date format of the Mac's own region.

## Checks before upload

- Every caption is true of the build being submitted.
- No private recipes, names or iCloud addresses visible (showcase data only).
- Nothing truncated at default Dynamic Type size.
- Framed PNGs have no alpha channel (the framer flattens them).
- Mac: the window captures come from the current code (the script rebuilds
  the app when sources are newer).
