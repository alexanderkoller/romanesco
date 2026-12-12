#!/bin/bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
cache=${ENSEMBLES_PROBE_CACHE:-/private/tmp/romanesco-ensembles-local-v310}
mkdir -p "$cache"
for name in Ensembles EnsemblesLocalFile; do
    case "$name" in
        Ensembles) sha=b3f16751179033e16406113cc7ed65a845199389f5edfc2a6cf486f20762f10d ;;
        EnsemblesLocalFile) sha=92d009e6f4724f34ad5fd1357451da455e658feb916c6ce5f0cb3ff60afb4f61 ;;
    esac
    if [[ ! -f "$cache/$name.zip" ]]; then
        echo "Missing verified release archive: $cache/$name.zip. Set ENSEMBLES_PROBE_CACHE to your local 3.1.0 archive directory." >&2
        exit 2
    fi
    echo "$sha  $cache/$name.zip" | shasum -a 256 --check
done
run=$(mktemp -d "${TMPDIR:-/tmp}/romanesco-local-probe.XXXXXXXX")
echo "Experiment directory: $run"
for name in Ensembles EnsemblesLocalFile; do
    unzip -q "$cache/$name.zip" "$name.xcframework/macos-arm64_x86_64/*" -d "$run"
done
core="$run/Ensembles.xcframework/macos-arm64_x86_64"
localFS="$run/EnsemblesLocalFile.xcframework/macos-arm64_x86_64"
xcrun swiftc -module-cache-path "$cache/ModuleCache" -parse-as-library -I "$core" -I "$localFS" -L "$core" -L "$localFS" -lEnsemblesLocalFile -lEnsembles "$here/Probe.swift" -o "$run/probe"
probe() { "$run/probe" "$run" "$@"; }
probe owner seed
probe owner sync
probe partner sync
probe partner baseline
probe owner edit
probe partner edit
first=${FIRST_UPLOADER:-owner}
case "$first" in
    owner) second=partner ;;
    partner) second=owner ;;
    *) echo "FIRST_UPLOADER must be owner or partner" >&2; exit 2 ;;
esac
probe "$first" sync
status=0
probe "$second" interrupt || status=$?
if [[ "$status" != 73 ]]; then echo "Failed to interrupt at event integration ($status)" >&2; exit 1; fi
echo "Interrupted $second during integration; reopening and retrying"
for peer in "$second" "$first" "$second"; do probe "$peer" sync; done
probe owner verify
probe partner verify
probe fresh sync
probe fresh verify
probe fresh detach-edit
probe fresh sync
probe fresh verify
echo "Confirmed detach/reattach discards an offline edit to an existing attribute"
