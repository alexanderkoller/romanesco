#!/bin/bash
# Install the licensed SDK locally from the vendor's unmodified release archives.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
dest="$repo/Vendor/Ensembles3/3.1.0"
archives=${1:-/private/tmp/romanesco-ensembles-local-v310}
mkdir -p "$(dirname "$dest")"
stage=$(mktemp -d "$repo/Vendor/Ensembles3/.install.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
for module in Ensembles EnsemblesCloudKit EnsemblesLocalFile; do
    case "$module" in
        Ensembles) digest=b3f16751179033e16406113cc7ed65a845199389f5edfc2a6cf486f20762f10d ;;
        EnsemblesCloudKit) digest=14413d7e6b49ebbc0538dbf5276e2da415516be263daaab654c25756731bb209 ;;
        EnsemblesLocalFile) digest=92d009e6f4724f34ad5fd1357451da455e658feb916c6ce5f0cb3ff60afb4f61 ;;
    esac
    archive="$archives/$module.zip"
    [[ -f "$archive" ]] || archive="$archives/$module.xcframework.zip"
    echo "$digest  $archive" | shasum -a 256 --check
    unzip -q "$archive" "$module.xcframework/*" -d "$stage"
done
if [[ -d "$dest" ]]; then
    diff -qr "$stage" "$dest" >/dev/null || { echo "Existing SDK at $dest differs from verified archives." >&2; exit 1; }
else
    mv "$stage" "$dest"
fi
echo "Ensembles 3.1.0 ready at $dest"
