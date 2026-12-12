#!/bin/bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
base="$here/../../MacCloudProbe"
profile="${ROMANESCO_PROBE_PROFILE:-/private/tmp/romanesco-mac-production-final/Build/Products/Release/Romanesco.app/Contents/embedded.provisionprofile}"
run=$(mktemp -d /private/tmp/romanesco-apple-live.XXXXXXXX)
echo "Run directory: $run"
app="$run/AppleProbe.app"
mkdir -p "$app/Contents/MacOS"
cp "$profile" "$app/Contents/embedded.provisionprofile"
cp "$base/Info.plist" "$app/Contents/"
xcrun swiftc -parse-as-library -module-cache-path "$run/modules" "$here/../Sources/ProbeStore.swift" "$here/Live.swift" -o "$app/Contents/MacOS/SyncChoice"
identity=$(openssl smime -verify -inform DER -in "$profile" -noverify 2>/dev/null | python3 -c 'import hashlib,plistlib,sys;print(hashlib.sha1(plistlib.loads(sys.stdin.buffer.read())["DeveloperCertificates"][0]).hexdigest())')
codesign --force --sign "${ROMANESCO_PROBE_SIGNER:-$identity}" --entitlements "$base/Development.entitlements" "$app"
codesign -d --entitlements :- "$app" 2>/dev/null | python3 -c 'import plistlib,sys; e=plistlib.loads(sys.stdin.buffer.read()); assert e["com.apple.developer.icloud-container-environment"]=="Development" and e["com.apple.developer.icloud-container-identifiers"]==["iCloud.de.akoller.romanesco"]'
probe() {
    python3 -c 'import subprocess,sys;sys.exit(subprocess.run(sys.argv[1:],timeout=230).returncode)' "$app/Contents/MacOS/SyncChoice" "$run" "$1" "$2"
}
probe owner preflight
probe owner seed
probe partner baseline
probe owner edit
probe partner edit
probe owner publish
probe partner publish
probe owner verify
probe partner verify
probe owner share
probe fresh verify
