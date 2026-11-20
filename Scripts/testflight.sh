#!/bin/bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo_root"

app_name="Romanesco"
project="Romanesco.xcodeproj"
scheme="Romanesco"
destination="generic/platform=iOS"
platform="iOS"
expected_platform="iPhoneOS"
framework_name="RomanescoKit"
bundle_id="de.akoller.romanesco"

# Xcode starts a second rsync process via PATH during distribution. Prefer the
# matching macOS rsync over incompatible Homebrew installations.
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:${PATH}"

upload=false
for option in "$@"; do
    case "$option" in
        --mac)
            platform="macOS"
            expected_platform="MacOSX"
            scheme="Romanesco Mac Production"
            destination="generic/platform=macOS"
            ;;
        --upload) upload=true ;;
        *)
            echo "Usage: $0 [--mac] [--upload]" >&2
            exit 64
            ;;
    esac
done

command -v xcodegen >/dev/null || {
    echo "xcodegen is required. Install it before releasing." >&2
    exit 69
}

use_api_key=false
if [[ -n "${ASC_KEY_PATH:-}" || -n "${ASC_KEY_ID:-}" || -n "${ASC_ISSUER_ID:-}" ]]; then
    if [[ -z "${ASC_KEY_PATH:-}" || -z "${ASC_KEY_ID:-}" || -z "${ASC_ISSUER_ID:-}" ]]; then
        echo "ASC_KEY_PATH, ASC_KEY_ID, and ASC_ISSUER_ID must be provided together." >&2
        exit 64
    fi
    use_api_key=true
fi

run_xcodebuild() {
    if [[ "$use_api_key" == true ]]; then
        xcodebuild "$@" \
            -authenticationKeyPath "$ASC_KEY_PATH" \
            -authenticationKeyID "$ASC_KEY_ID" \
            -authenticationKeyIssuerID "$ASC_ISSUER_ID"
    else
        xcodebuild "$@"
    fi
}

run_xcodebuild_with_xcode_account() {
    xcodebuild "$@"
}

version="$(awk '/MARKETING_VERSION:/ { print $2; exit }' project.yml)"
configured_build="$(awk '/CURRENT_PROJECT_VERSION:/ { print $2; exit }' project.yml)"
if [[ ! "$version" =~ ^[0-9]+([.][0-9]+)*$ || ! "$configured_build" =~ ^[0-9]+$ ]]; then
    echo "Could not read a numeric version and build from project.yml." >&2
    exit 65
fi

archive_root="${HOME}/Library/Developer/Xcode/Archives"
highest_archived_build=0
while IFS= read -r archive; do
    info="$archive/Info.plist"
    [[ -f "$info" ]] || continue
    archived_bundle="$(/usr/libexec/PlistBuddy -c 'Print :ApplicationProperties:CFBundleIdentifier' "$info" 2>/dev/null || true)"
    [[ "$archived_bundle" == "$bundle_id" ]] || continue
    archived_version="$(/usr/libexec/PlistBuddy -c 'Print :ApplicationProperties:CFBundleShortVersionString' "$info" 2>/dev/null || true)"
    archived_build="$(/usr/libexec/PlistBuddy -c 'Print :ApplicationProperties:CFBundleVersion' "$info" 2>/dev/null || true)"
    if [[ ( "$platform" == macOS || "$archived_version" == "$version" ) && "$archived_build" =~ ^[0-9]+$ && "$archived_build" -gt "$highest_archived_build" ]]; then
        highest_archived_build="$archived_build"
    fi
done < <(find "$archive_root" -type d -name '*.xcarchive' -prune 2>/dev/null || true)

next_build="$configured_build"
if [[ "$next_build" -le "$highest_archived_build" ]]; then
    next_build=$((highest_archived_build + 1))
fi

if [[ "$next_build" != "$configured_build" ]]; then
    /usr/bin/sed -i '' -E "s/(CURRENT_PROJECT_VERSION: )[0-9]+/\\1${next_build}/" project.yml
fi

echo "Preparing ${app_name} ${platform} ${version} (${next_build})"
xcodegen generate

resolved_settings="$(xcodebuild \
    -project "$project" \
    -scheme "$scheme" \
    -configuration Release \
    -destination "$destination" \
    -showBuildSettings)"

resolved_version="$(awk '/ MARKETING_VERSION = / { print $3; exit }' <<<"$resolved_settings")"
resolved_build="$(awk '/ CURRENT_PROJECT_VERSION = / { print $3; exit }' <<<"$resolved_settings")"
resolved_cloud="$(awk '/ ICLOUD_CONTAINER_ENVIRONMENT = / { print $3; exit }' <<<"$resolved_settings")"
resolved_bundle="$(awk '/ PRODUCT_BUNDLE_IDENTIFIER = / { print $3; exit }' <<<"$resolved_settings")"

if [[ "$resolved_version" != "$version" || "$resolved_build" != "$next_build" ]]; then
    echo "Refusing to archive: resolved version is ${resolved_version} (${resolved_build}), expected ${version} (${next_build})." >&2
    exit 65
fi
if [[ "$resolved_cloud" != "Production" || "$resolved_bundle" != "$bundle_id" ]]; then
    echo "Refusing to archive: Release must use Production CloudKit and ${bundle_id}." >&2
    exit 65
fi

archive_directory="${archive_root}/$(date '+%Y-%m-%d')"
archive_path="${archive_directory}/${app_name} ${platform} $(date '+%d.%m.%y, %H.%M.%S').xcarchive"
mkdir -p "$archive_directory"

run_xcodebuild \
    -project "$project" \
    -scheme "$scheme" \
    -configuration Release \
    -destination "$destination" \
    -archivePath "$archive_path" \
    -allowProvisioningUpdates \
    archive \
    -quiet

archived_version="$(/usr/libexec/PlistBuddy -c 'Print :ApplicationProperties:CFBundleShortVersionString' "$archive_path/Info.plist")"
archived_build="$(/usr/libexec/PlistBuddy -c 'Print :ApplicationProperties:CFBundleVersion' "$archive_path/Info.plist")"
if [[ "$archived_version" != "$version" || "$archived_build" != "$next_build" ]]; then
    echo "Archive verification failed: got ${archived_version} (${archived_build})." >&2
    exit 65
fi

app_directory="$archive_path/Products/Applications/${app_name}.app"
if [[ "$platform" == macOS ]]; then
    app_directory="$app_directory/Contents"
    framework_info="$app_directory/Frameworks/${framework_name}.framework/Resources/Info.plist"
else
    framework_info="$app_directory/Frameworks/${framework_name}.framework/Info.plist"
fi
app_info="$app_directory/Info.plist"
if [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleSupportedPlatforms:0' "$app_info")" != "$expected_platform" ]]; then
    echo "Archive verification failed: expected a ${platform} app." >&2
    exit 65
fi
framework_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$framework_info" 2>/dev/null || true)"
framework_build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$framework_info" 2>/dev/null || true)"
if [[ "$framework_version" != "$version" || "$framework_build" != "$next_build" ]]; then
    echo "Archive verification failed: ${framework_name}.framework is ${framework_version:-missing} (${framework_build:-missing}), expected ${version} (${next_build})." >&2
    exit 65
fi
if [[ "$platform" == iOS ]] && { ! /usr/libexec/PlistBuddy -c 'Print :UISupportedInterfaceOrientations' "$app_info" >/dev/null 2>&1 ||
   ! /usr/libexec/PlistBuddy -c 'Print :UISupportedInterfaceOrientations~ipad' "$app_info" >/dev/null 2>&1; }; then
    echo "Archive verification failed: supported interface orientations are missing." >&2
    exit 65
fi

echo "Verified archive: ${archived_version} (${archived_build})"
echo "Archive path: $archive_path"

if [[ "$upload" == true ]]; then
    temporary_directory="$(mktemp -d)"
    trap 'rm -rf "$temporary_directory"' EXIT
    export_options="$temporary_directory/ExportOptions.plist"
    plutil -create xml1 "$export_options"
    plutil -insert method -string app-store-connect "$export_options"
    plutil -insert destination -string upload "$export_options"
    plutil -insert signingStyle -string automatic "$export_options"
    plutil -insert teamID -string 9NXQ4CD8SJ "$export_options"
    plutil -insert iCloudContainerEnvironment -string Production "$export_options"
    plutil -insert manageAppVersionAndBuildNumber -bool false "$export_options"
    plutil -insert uploadSymbols -bool true "$export_options"

    # A Developer-role API key can upload builds but cannot request a cloud
    # distribution signature. Use the signed-in Account Holder for this step.
    run_xcodebuild_with_xcode_account \
        -exportArchive \
        -archivePath "$archive_path" \
        -exportOptionsPlist "$export_options" \
        -allowProvisioningUpdates
    echo "Uploaded ${app_name} ${archived_version} (${archived_build}) to App Store Connect."
fi
