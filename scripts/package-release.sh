#!/bin/bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_ROOT="$PROJECT_ROOT/build/Release"
DERIVED_DATA_PATH="$PROJECT_ROOT/build/DerivedData"
SOURCE_PACKAGES_PATH="$PROJECT_ROOT/build/SourcePackages"
BUILD_ID="$(date -u +%Y%m%dT%H%M%SZ)"
ARCHIVE_PATH="$BUILD_ROOT/ScreenMotionLab-$BUILD_ID.xcarchive"
EXPORT_PATH="$BUILD_ROOT/export-$BUILD_ID"
EXPORT_OPTIONS="$BUILD_ROOT/ExportOptions-$BUILD_ID.plist"
STAGING_PATH=""

: "${SML_DEVELOPMENT_TEAM:?Set SML_DEVELOPMENT_TEAM to the 10-character Apple Developer Team ID.}"
: "${SML_DEVELOPER_IDENTITY:?Set SML_DEVELOPER_IDENTITY to the Developer ID Application signing identity.}"
: "${SML_NOTARY_PROFILE:?Set SML_NOTARY_PROFILE to the notarytool Keychain profile name.}"
: "${SML_UPDATE_FEED_URL:?Set SML_UPDATE_FEED_URL to the public HTTPS Sparkle appcast URL.}"
: "${SML_UPDATE_PUBLIC_KEY:?Set SML_UPDATE_PUBLIC_KEY to the Sparkle EdDSA public key.}"
: "${SML_MARKETING_VERSION:?Set SML_MARKETING_VERSION to the user-visible release version, for example 1.0.0.}"
: "${SML_BUILD_NUMBER:?Set SML_BUILD_NUMBER to the monotonically increasing CFBundleVersion.}"

if [[ ! "$SML_DEVELOPMENT_TEAM" =~ ^[A-Z0-9]{10}$ ]]; then
    echo "SML_DEVELOPMENT_TEAM must be a 10-character Apple Developer Team ID." >&2
    exit 2
fi
if [[ ! "$SML_UPDATE_FEED_URL" =~ ^https:// ]]; then
    echo "SML_UPDATE_FEED_URL must use HTTPS." >&2
    exit 2
fi
if [[ ! "$SML_MARKETING_VERSION" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]]; then
    echo "SML_MARKETING_VERSION must use a numeric version such as 1.0.0." >&2
    exit 2
fi
if [[ ! "$SML_BUILD_NUMBER" =~ ^[0-9]+$ ]]; then
    echo "SML_BUILD_NUMBER must be an integer that increases with every release." >&2
    exit 2
fi
if ! printf '%s' "$SML_UPDATE_PUBLIC_KEY" | /usr/bin/base64 -D >/dev/null 2>&1; then
    echo "SML_UPDATE_PUBLIC_KEY must be the base64-encoded Sparkle EdDSA public key." >&2
    exit 2
fi
PUBLIC_KEY_BYTES="$(printf '%s' "$SML_UPDATE_PUBLIC_KEY" | /usr/bin/base64 -D | wc -c | tr -d ' ')"
if [[ "$PUBLIC_KEY_BYTES" != "32" ]]; then
    echo "SML_UPDATE_PUBLIC_KEY must decode to a 32-byte EdDSA public key." >&2
    exit 2
fi

mkdir -p "$BUILD_ROOT"
trap 'if [[ -n "$STAGING_PATH" ]]; then rm -rf "$STAGING_PATH"; fi' EXIT

cat > "$EXPORT_OPTIONS" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>destination</key>
    <string>export</string>
    <key>method</key>
    <string>developer-id</string>
    <key>signingStyle</key>
    <string>automatic</string>
    <key>teamID</key>
    <string>$SML_DEVELOPMENT_TEAM</string>
    <key>stripSwiftSymbols</key>
    <true/>
    <key>thinning</key>
    <string>&lt;none&gt;</string>
</dict>
</plist>
PLIST
plutil -lint "$EXPORT_OPTIONS"

xcodebuild \
    -project "$PROJECT_ROOT/ScreenMotionLab.xcodeproj" \
    -scheme ScreenMotionLab \
    -configuration Release \
    -arch arm64 \
    -derivedDataPath "$DERIVED_DATA_PATH" \
    -clonedSourcePackagesDirPath "$SOURCE_PACKAGES_PATH" \
    -destination 'generic/platform=macOS' \
    -archivePath "$ARCHIVE_PATH" \
    DEVELOPMENT_TEAM="$SML_DEVELOPMENT_TEAM" \
    CODE_SIGN_IDENTITY="$SML_DEVELOPER_IDENTITY" \
    CODE_SIGNING_ALLOWED=YES \
    ENABLE_HARDENED_RUNTIME=YES \
    MARKETING_VERSION="$SML_MARKETING_VERSION" \
    CURRENT_PROJECT_VERSION="$SML_BUILD_NUMBER" \
    INFOPLIST_KEY_SUFeedURL="$SML_UPDATE_FEED_URL" \
    INFOPLIST_KEY_SUPublicEDKey="$SML_UPDATE_PUBLIC_KEY" \
    INFOPLIST_KEY_SUEnableAutomaticChecks=YES \
    INFOPLIST_KEY_SUVerifyUpdateBeforeExtraction=YES \
    INFOPLIST_KEY_SURequireSignedFeed=YES \
    archive

xcodebuild \
    -exportArchive \
    -archivePath "$ARCHIVE_PATH" \
    -exportPath "$EXPORT_PATH" \
    -exportOptionsPlist "$EXPORT_OPTIONS"

APP_PATH="$(find "$EXPORT_PATH" -maxdepth 1 -type d -name '*.app' -print -quit)"
if [[ -z "$APP_PATH" ]]; then
    echo "The exported Screen Motion Lab app bundle was not found in: $EXPORT_PATH" >&2
    exit 1
fi
APP_BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_PATH/Contents/Info.plist")"
if [[ "$APP_BUNDLE_ID" != "com.screenmotionlab.app" ]]; then
    echo "Unexpected exported application bundle identifier: $APP_BUNDLE_ID" >&2
    exit 1
fi
EXTENSIONS_PATH="$APP_PATH/Contents/Library/SystemExtensions"
EXTENSION_PATH="$(find "$EXTENSIONS_PATH" -maxdepth 1 -type d -name '*.systemextension' -print -quit)"
if [[ -z "$EXTENSION_PATH" ]]; then
    echo "The exported app is missing the Core Media I/O Camera Extension." >&2
    exit 1
fi
EXTENSION_BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$EXTENSION_PATH/Contents/Info.plist")"
if [[ "$EXTENSION_BUNDLE_ID" != "com.screenmotionlab.app.CameraExtension" ]]; then
    echo "Unexpected camera extension bundle identifier: $EXTENSION_BUNDLE_ID" >&2
    exit 1
fi
if [[ ! -d "$APP_PATH/Contents/Frameworks/Syphon.framework" ]]; then
    echo "The exported app is missing the embedded Syphon framework." >&2
    exit 1
fi
SPARKLE_LICENSE_PATH="$(find "$SOURCE_PACKAGES_PATH/checkouts" -type f -ipath '*/sparkle*/license' -print -quit)"
if [[ -z "$SPARKLE_LICENSE_PATH" ]]; then
    echo "The resolved Sparkle package license was not found in: $SOURCE_PACKAGES_PATH/checkouts" >&2
    exit 1
fi

verify_developer_id_signature() {
    local bundle_path="$1"
    local bundle_label="$2"
    local signature_details
    if ! signature_details="$(codesign -dvvv "$bundle_path" 2>&1)"; then
        echo "Could not inspect the code signature for $bundle_label." >&2
        return 1
    fi
    if ! grep -Fq "TeamIdentifier=$SML_DEVELOPMENT_TEAM" <<< "$signature_details"; then
        echo "$bundle_label is not signed by SML_DEVELOPMENT_TEAM ($SML_DEVELOPMENT_TEAM)." >&2
        return 1
    fi
    if ! grep -Fq 'Authority=Developer ID Application:' <<< "$signature_details"; then
        echo "$bundle_label is not signed with a Developer ID Application certificate." >&2
        return 1
    fi
}

read_signed_application_group() {
    local bundle_path="$1"
    local bundle_label="$2"
    local entitlements_path
    local group_identifier
    entitlements_path="$(mktemp "$BUILD_ROOT/.ScreenMotionLab-entitlements.XXXXXX.plist")"
    if ! codesign --display --entitlements :- "$bundle_path" > "$entitlements_path" 2>/dev/null; then
        rm -f "$entitlements_path"
        echo "Could not read the signed entitlements for $bundle_label." >&2
        return 1
    fi
    if ! group_identifier="$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.application-groups:0' "$entitlements_path" 2>/dev/null)"; then
        rm -f "$entitlements_path"
        echo "$bundle_label is missing the Screen Motion Lab App Group entitlement." >&2
        return 1
    fi
    rm -f "$entitlements_path"
    printf '%s' "$group_identifier"
}

APP_EXECUTABLE="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APP_PATH/Contents/Info.plist")"
EXTENSION_EXECUTABLE="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$EXTENSION_PATH/Contents/Info.plist")"
lipo -verify_arch arm64 "$APP_PATH/Contents/MacOS/$APP_EXECUTABLE"
lipo -verify_arch arm64 "$EXTENSION_PATH/Contents/MacOS/$EXTENSION_EXECUTABLE"
codesign --verify --deep --strict --verbose=2 "$APP_PATH"
codesign --verify --strict --verbose=2 "$EXTENSION_PATH"
verify_developer_id_signature "$APP_PATH" "Screen Motion Lab"
verify_developer_id_signature "$EXTENSION_PATH" "Screen Motion Lab Camera Extension"
verify_developer_id_signature "$APP_PATH/Contents/Frameworks/Syphon.framework" "Syphon framework"
APP_GROUP_ID="$(read_signed_application_group "$APP_PATH" "Screen Motion Lab")"
EXTENSION_GROUP_ID="$(read_signed_application_group "$EXTENSION_PATH" "Screen Motion Lab Camera Extension")"
EXPECTED_APP_GROUP_ID="$SML_DEVELOPMENT_TEAM.com.screenmotionlab.app"
if [[ "$APP_GROUP_ID" != "$EXPECTED_APP_GROUP_ID" || "$EXTENSION_GROUP_ID" != "$EXPECTED_APP_GROUP_ID" ]]; then
    echo "The app and camera extension must both be signed with App Group $EXPECTED_APP_GROUP_ID." >&2
    exit 1
fi

RELEASE_PATH="$BUILD_ROOT/ScreenMotionLab-$BUILD_ID"
DMG_PATH="$RELEASE_PATH.dmg"
STAGING_PATH="$(mktemp -d "$BUILD_ROOT/.ScreenMotionLab-dmg.XXXXXX")"
ditto "$APP_PATH" "$STAGING_PATH/Screen Motion Lab.app"
ln -s /Applications "$STAGING_PATH/Applications"
ditto "$PROJECT_ROOT/README.md" "$STAGING_PATH/README.md"
ditto "$PROJECT_ROOT/LICENSE" "$STAGING_PATH/LICENSE"
ditto "$PROJECT_ROOT/THIRD_PARTY_NOTICES.md" "$STAGING_PATH/THIRD_PARTY_NOTICES.md"
mkdir -p "$STAGING_PATH/Licenses"
ditto "$PROJECT_ROOT/ThirdParty/Syphon-Framework-main/License.txt" "$STAGING_PATH/Licenses/Syphon-License.txt"
ditto "$SPARKLE_LICENSE_PATH" "$STAGING_PATH/Licenses/Sparkle-LICENSE.txt"
hdiutil create -volname "Screen Motion Lab" -srcfolder "$STAGING_PATH" -ov -format UDZO "$DMG_PATH"

xcrun notarytool submit "$DMG_PATH" --keychain-profile "$SML_NOTARY_PROFILE" --wait
xcrun stapler staple "$DMG_PATH"
xcrun stapler validate "$DMG_PATH"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG_PATH"

echo "Release package ready: $DMG_PATH"
