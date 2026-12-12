#!/bin/bash
set -eu -o pipefail
here=$(cd "$(dirname "$0")" && pwd)
handoff=/private/tmp/romanesco-mac-production-final/Build/Products/Release/Romanesco.app
profile="${ROMANESCO_PROBE_PROFILE:-$handoff/Contents/embedded.provisionprofile}"
cache="${ENSEMBLES_PROBE_CACHE:-/private/tmp/romanesco-ensembles-local-v310}"
run=$(mktemp -d /private/tmp/romanesco-cloud-choice.XXXXXXXX)
echo "Probe directory: $run"
mkdir -p "$cache"
args=()
for name in Ensembles EnsemblesLocalFile EnsemblesCloudKit; do
    case "$name" in
        Ensembles) hash=b3f16751179033e16406113cc7ed65a845199389f5edfc2a6cf486f20762f10d ;;
        EnsemblesLocalFile) hash=92d009e6f4724f34ad5fd1357451da455e658feb916c6ce5f0cb3ff60afb4f61 ;;
        EnsemblesCloudKit) hash=14413d7e6b49ebbc0538dbf5276e2da415516be263daaab654c25756731bb209 ;;
    esac
    if [[ ! -f "$cache/$name.zip" ]]; then
        echo "Missing verified release archive: $cache/$name.zip. Set ENSEMBLES_PROBE_CACHE to your local 3.1.0 archive directory." >&2
        exit 2
    fi
    echo "$hash  $cache/$name.zip" | shasum -a 256 --check
    unzip -q "$cache/$name.zip" "$name.xcframework/macos-arm64_x86_64/*" -d "$run"
    dir="$run/$name.xcframework/macos-arm64_x86_64"
    args+=(-I "$dir" -L "$dir" "-l$name")
done
app="$run/SyncChoice.app"
mkdir -p "$app/Contents/MacOS"
cp "$profile" "$app/Contents/embedded.provisionprofile"
cp "$here/Info.plist" "$app/Contents/"
xcrun swiftc -parse-as-library -D LIVE_CLOUDKIT -module-cache-path "$cache/ModuleCache" "${args[@]}" "$here/Backend.swift" "$here/../LocalProbe/Probe.swift" -o "$app/Contents/MacOS/SyncChoice"
profileSigner=$(openssl smime -verify -inform DER -in "$profile" -noverify 2>/dev/null |
    python3 -c 'import hashlib, plistlib, sys; print(hashlib.sha1(plistlib.loads(sys.stdin.buffer.read())["DeveloperCertificates"][0]).hexdigest())')
codesign --force --sign "${ROMANESCO_PROBE_SIGNER:-$profileSigner}" --entitlements "$here/Development.entitlements" "$app"
probe() { "$app/Contents/MacOS/SyncChoice" "$run" "$@"; }
probe owner seed
probe owner sync
probe owner inspect-zone
probe partner sync
probe partner baseline
probe owner edit
probe partner edit
for peer in owner partner owner partner; do probe "$peer" sync; done
probe owner verify
probe partner verify
probe fresh sync
probe fresh verify
