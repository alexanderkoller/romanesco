#!/bin/bash
# Opens the Mac app on the showcase sample library (recipes with Unsplash photos,
# this week's meal plan, a shopping list) for screenshots, without touching the
# real library.
#
# The showcase lives in its own store inside the app's sandbox container
# (Application Support/Romanesco/UITests/showcase), selected at launch through
# ROMANESCO_UI_TEST_STORE_ID. A store identifier turns iCloud off for that
# process, so nothing is uploaded. Launching Romanesco normally (Dock, Finder,
# Xcode) still opens the real library; both can run side by side.
#
# Each run rewrites the showcase store, so the meal plan always covers the current
# week. Device-local preferences (appearance, week start, units) are shared with
# the real app; the meal plan assumes the default week start (Saturday).
#
# With --snapshot, the app renders its own window to PNG files for each listed
# screen and quits; no Screen Recording or Accessibility permission is involved.
#
# Usage: Scripts/showcase-mac.sh [--app path/to/Romanesco.app]
#            [--snapshot planning,recipes,shopping,recipe] [--appearance light,dark]
#            [--size 1440x900] [--out screenshots/mac] [--language en|de]
#        --language opens the app in English (US region) or German (German
#        region) for this run only; default: the Mac's own language and region.
#        --size is the window in points; 1440x900 renders 2880x1800 px on a Retina
#        display, the largest 16:10 size the Mac App Store accepts.
#        default app: the signed handoff build in
#        /private/tmp/romanesco-mac-production-final, rebuilt when the code is newer.
set -euo pipefail

cd "$(dirname "$0")/.."
BUNDLE_ID="de.akoller.romanesco"
STORE_ID="showcase"
HANDOFF="/private/tmp/romanesco-mac-production-final"
APP=""
SNAPSHOT=""
APPEARANCE="light"
SIZE="1440x900"
OUT="screenshots/mac"
LANGUAGE_ARGS=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --app) APP="$2"; shift 2 ;;
        --snapshot) SNAPSHOT="$2"; shift 2 ;;
        --appearance) APPEARANCE="$2"; shift 2 ;;
        --size) SIZE="$2"; shift 2 ;;
        --out) OUT="$2"; shift 2 ;;
        --language)
            case "$2" in
                en) LANGUAGE_ARGS=(--args -AppleLanguages "(en)" -AppleLocale en_US) ;;
                de) LANGUAGE_ARGS=(--args -AppleLanguages "(de)" -AppleLocale de_DE) ;;
                *) echo "--language needs en or de." >&2; exit 2 ;;
            esac
            shift 2 ;;
        *) echo "Unknown option: $1" >&2; exit 2 ;;
    esac
done
EXPLICIT_APP="$APP"
# Snapshot runs get a store of their own, so they never rewrite the library under a
# showcase window someone is using.
[[ -n "$SNAPSHOT" ]] && STORE_ID="showcase-snapshot"
APP="${APP:-$HANDOFF/Build/Products/Release/Romanesco.app}"
STORE="${TMPDIR:-/tmp}/romanesco-showcase-store-mac"

if [[ -n "$EXPLICIT_APP" ]]; then
    [[ -d "$APP" ]] || { echo "No app at $APP" >&2; exit 1; }
else
    # The default app is (re)built whenever any source or project file is newer than it,
    # so the showcase always shows the code in the working tree. xcodebuild is incremental.
    BINARY="$APP/Contents/MacOS/Romanesco"
    if [[ ! -x "$BINARY" ]] || [[ -n "$(find Sources project.yml Romanesco.xcodeproj -newer "$BINARY" -print -quit)" ]]; then
        if pgrep -f "^$BINARY" >/dev/null; then
            echo "The code changed, but $APP is running. Quit it, then run this again." >&2
            exit 1
        fi
        # Another build (for example one started from Xcode or by an agent) may already be
        # writing to this folder; xcodebuild would fail on its locked build database.
        if pgrep -f "xcodebuild.*-derivedDataPath $HANDOFF" >/dev/null; then
            echo "Waiting for the build that is already running in $HANDOFF…"
            while pgrep -f "xcodebuild.*-derivedDataPath $HANDOFF" >/dev/null; do sleep 2; done
        fi
        echo "Building the signed Mac app from the current code…"
        # The Ensembles3 binaries were built with -gmodules on their author's machine, so the
        # linker warns about that machine's missing module cache. The warnings are harmless and
        # can't be fixed on our side; drop them so real warnings and errors stay visible.
        BUILD_STATUS=0
        xcodebuild build -quiet -project Romanesco.xcodeproj -scheme "Romanesco Mac Production" \
            -configuration Release -destination "platform=macOS,arch=$(uname -m)" \
            -derivedDataPath "$HANDOFF" > "$HANDOFF-build.log" 2>&1 || BUILD_STATUS=$?
        grep -v -e 'ModuleCache.noindex/' -e 'built with -gmodules, but the module cache' \
            "$HANDOFF-build.log" || true
        [[ $BUILD_STATUS -eq 0 ]] || { echo "The Mac build failed (full log: $HANDOFF-build.log)." >&2; exit 1; }
    fi
fi

CONTAINER="$HOME/Library/Containers/$BUNDLE_ID/Data"
if [[ ! -d "$CONTAINER" ]]; then
    echo "Romanesco has no sandbox container yet. Open the app once, quit it, and run this again." >&2
    exit 1
fi
ENVIRONMENT=$(/usr/libexec/PlistBuddy -c "Print :RomanescoCloudEnvironment" "$APP/Contents/Info.plist")
TARGET="$CONTAINER/Library/Application Support/Romanesco/UITests/$STORE_ID"

# The meal plan fills the current week, starting on the app's default week start
# (Saturday).
WEEKDAY=$(date +%u)   # Monday = 1 … Sunday = 7
WEEK_START=$(date -v-"$(( (WEEKDAY - 6 + 7) % 7 ))"d +%Y-%m-%d)
# SHOWCASE_WEEK_START=YYYY-MM-DD shifts the plan, e.g. to leave some visible days empty.
WEEK_START="${SHOWCASE_WEEK_START:-$WEEK_START}"

echo "Writing the showcase store…"
rm -rf "$STORE"
swift run -q --package-path Showcase/Generator ShowcaseGenerator \
    Showcase/recipes.json Showcase/Photos "$STORE" "$WEEK_START"

# Replacing the store under a running instance on it breaks that instance (its photos
# stop loading), so refuse while one is open. Instances on the real library are unaffected.
for pid in $(pgrep -f "Romanesco.app/Contents/MacOS/Romanesco" || true); do
    if ps eww -p "$pid" | tr ' ' '\n' | grep -qx "ROMANESCO_UI_TEST_STORE_ID=$STORE_ID"; then
        echo "A Romanesco window on the '$STORE_ID' store is open (process $pid). Quit it, then run this again." >&2
        exit 1
    fi
done
echo "Replacing the showcase store in the app container…"
rm -rf "$TARGET"
mkdir -p "$TARGET"
cp -R "$STORE/Ensembles" "$TARGET/"
# Select the store explicitly. Without this pointer, the first launch would adopt
# the real library's saved iCloud route from the shared preferences.
printf '{"format":"coreData"}' > "$TARGET/active-store-$ENVIRONMENT.json"

if [[ -n "$SNAPSHOT" ]]; then
    echo "Rendering $SNAPSHOT ($APPEARANCE)…"
    SHOTS="$CONTAINER/Library/Application Support/Romanesco/Snapshots"
    rm -rf "$SHOTS"
    # -W waits until the app has written the snapshots and quit.
    open -n -W -a "$APP" --env "ROMANESCO_UI_TEST_STORE_ID=$STORE_ID" --env "ROMANESCO_DISABLE_CLOUD=1" \
        --env "ROMANESCO_SNAPSHOT=$SNAPSHOT" --env "ROMANESCO_SNAPSHOT_APPEARANCE=$APPEARANCE" \
        --env "ROMANESCO_SNAPSHOT_SIZE=$SIZE" --env "ROMANESCO_SNAPSHOT_PLANNER_POSE=${PLANNER_POSE:-}" \
        ${LANGUAGE_ARGS[@]+"${LANGUAGE_ARGS[@]}"}
    [[ -d "$SHOTS" ]] && compgen -G "$SHOTS/*.png" >/dev/null || { echo "The app wrote no snapshots." >&2; exit 1; }
    mkdir -p "$OUT"
    cp "$SHOTS"/*.png "$OUT/"
    if [[ -f "$SHOTS/notes.txt" ]]; then cp "$SHOTS/notes.txt" "$OUT/"; cat "$SHOTS/notes.txt"; fi
    echo "Done. Snapshots are in $OUT:"
    ls -1 "$SHOTS"
    exit 0
fi

echo "Opening the showcase…"
open -n -a "$APP" --env "ROMANESCO_UI_TEST_STORE_ID=$STORE_ID" --env "ROMANESCO_DISABLE_CLOUD=1" \
    ${LANGUAGE_ARGS[@]+"${LANGUAGE_ARGS[@]}"}
echo "Done. This window shows the showcase; open Romanesco normally for your library."
