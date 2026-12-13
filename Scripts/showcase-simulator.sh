#!/bin/bash
# Resets the iOS Simulator app to the showcase sample library (recipes with
# Unsplash photos, this week's meal plan, a shopping list) for UI testing and
# screenshots. The content lives in Showcase/ (recipes.json, Photos/); the host-side
# tool in Showcase/Generator writes it into a store that is copied into the
# simulator. Nothing showcase-related is compiled into the app.
#
# WARNING: uninstalls Romanesco from the simulator first, which deletes all of its
# data there. Afterwards, running the "Romanesco" scheme from Xcode on the same
# simulator shows the showcase; it stays until the app is deleted again.
#
# Usage: Scripts/showcase-simulator.sh [--language en|de] ["simulator name"]
#        default: the booted simulator, else "iPhone 17"
#        --language sets the whole simulator's language and region (en: English,
#        US region; de: German, German region) before the app's first launch, so
#        the app also picks its first-launch cup display from that region. The
#        showcase recipes stay English either way: they are recipe data.
set -euo pipefail

cd "$(dirname "$0")/.."
BUNDLE_ID="de.akoller.romanesco"
DERIVED="${TMPDIR:-/tmp}/romanesco-showcase-build"
STORE="${TMPDIR:-/tmp}/romanesco-showcase-store"

LANGUAGE=""
if [[ "${1:-}" == "--language" ]]; then
    LANGUAGE="${2:-}"
    shift 2 || { echo "--language needs en or de." >&2; exit 2; }
    case "$LANGUAGE" in
        en) LOCALE="en_US" ;;
        de) LOCALE="de_DE" ;;
        *) echo "--language needs en or de." >&2; exit 2 ;;
    esac
fi

if [[ -n "${1:-}" ]]; then
    UDID=$(xcrun simctl list devices available | grep -F "$1 (" | grep -oE '[0-9A-F-]{36}' | head -1)
else
    UDID=$(xcrun simctl list devices booted | grep -oE '[0-9A-F-]{36}' | head -1 || true)
    [[ -n "$UDID" ]] || UDID=$(xcrun simctl list devices available | grep -F "iPhone 17 (" | grep -oE '[0-9A-F-]{36}' | head -1)
fi
[[ -n "${UDID:-}" ]] || { echo "No matching simulator found." >&2; exit 1; }
xcrun simctl boot "$UDID" 2>/dev/null || true
open "$(xcode-select -p)/Applications/Simulator.app" 2>/dev/null || true
if [[ -n "$LANGUAGE" ]]; then
    xcrun simctl spawn "$UDID" defaults write -g AppleLanguages -array "$LANGUAGE"
    xcrun simctl spawn "$UDID" defaults write -g AppleLocale -string "$LOCALE"
fi

# The meal plan fills the current week, starting on the app's default week start
# (Saturday).
WEEKDAY=$(date +%u)   # Monday = 1 … Sunday = 7
WEEK_START=$(date -v-"$(( (WEEKDAY - 6 + 7) % 7 ))"d +%Y-%m-%d)

echo "Writing the showcase store…"
swift run -q --package-path Showcase/Generator ShowcaseGenerator \
    Showcase/recipes.json Showcase/Photos "$STORE" "$WEEK_START"

echo "Building Romanesco for the simulator…"
xcodebuild build -quiet -project Romanesco.xcodeproj -scheme Romanesco \
    -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath "$DERIVED"
APP="$DERIVED/Build/Products/Debug-iphonesimulator/Romanesco.app"

echo "Replacing the app and its data on the simulator…"
xcrun simctl terminate "$UDID" "$BUNDLE_ID" 2>/dev/null || true
xcrun simctl uninstall "$UDID" "$BUNDLE_ID"
xcrun simctl install "$UDID" "$APP"

# Before the first launch, put the store where a fresh install looks for it. A fresh
# install has no iCloud route, so nothing is uploaded unless sync is turned on.
DATA=$(xcrun simctl get_app_container "$UDID" "$BUNDLE_ID" data)
mkdir -p "$DATA/Library/Application Support/Romanesco"
cp -R "$STORE/Ensembles" "$DATA/Library/Application Support/Romanesco/"
xcrun simctl launch "$UDID" "$BUNDLE_ID" >/dev/null

echo "Done. The simulator now shows the showcase library."
