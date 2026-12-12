#!/bin/bash
# Resets the iOS Simulator app to the showcase sample library (invented recipes,
# this week's meal plan, a shopping list) for UI testing and screenshots.
#
# WARNING: uninstalls Romanesco from the simulator first, which deletes all of its
# data there. Afterwards, running the "Romanesco" scheme from Xcode on the same
# simulator shows the showcase; it stays until the app is deleted again.
#
# Usage: Scripts/showcase-simulator.sh ["simulator name"]
#        default: the booted simulator, else "iPhone 17"
set -euo pipefail

cd "$(dirname "$0")/.."
BUNDLE_ID="de.akoller.romanesco"
DERIVED="${TMPDIR:-/tmp}/romanesco-showcase-build"

if [[ -n "${1:-}" ]]; then
    UDID=$(xcrun simctl list devices available | grep -F "$1 (" | grep -oE '[0-9A-F-]{36}' | head -1)
else
    UDID=$(xcrun simctl list devices booted | grep -oE '[0-9A-F-]{36}' | head -1 || true)
    [[ -n "$UDID" ]] || UDID=$(xcrun simctl list devices available | grep -F "iPhone 17 (" | grep -oE '[0-9A-F-]{36}' | head -1)
fi
[[ -n "${UDID:-}" ]] || { echo "No matching simulator found." >&2; exit 1; }
xcrun simctl boot "$UDID" 2>/dev/null || true
open "$(xcode-select -p)/Applications/Simulator.app" 2>/dev/null || true

echo "Building Romanesco for the simulator…"
xcodebuild build -quiet -project Romanesco.xcodeproj -scheme Romanesco \
    -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath "$DERIVED"
APP="$DERIVED/Build/Products/Debug-iphonesimulator/Romanesco.app"

echo "Replacing the app and its data on the simulator…"
xcrun simctl terminate "$UDID" "$BUNDLE_ID" 2>/dev/null || true
xcrun simctl uninstall "$UDID" "$BUNDLE_ID"
xcrun simctl install "$UDID" "$APP"

# One launch with the showcase seed fills the app's normal store. Cloud stays off
# for this launch so the sample data is never uploaded anywhere.
SIMCTL_CHILD_ROMANESCO_UI_TEST_SEED=showcase SIMCTL_CHILD_ROMANESCO_DISABLE_CLOUD=1 \
    xcrun simctl launch "$UDID" "$BUNDLE_ID" >/dev/null
sleep 5
xcrun simctl terminate "$UDID" "$BUNDLE_ID" 2>/dev/null || true
xcrun simctl launch "$UDID" "$BUNDLE_ID" >/dev/null

echo "Done. The simulator now shows the showcase library."
