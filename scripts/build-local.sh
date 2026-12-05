#!/bin/bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DERIVED_DATA_PATH="$PROJECT_ROOT/build/DerivedData"
LOCAL_OUTPUT_PATH="$PROJECT_ROOT/build/Local"
LOCAL_APP_PATH="$LOCAL_OUTPUT_PATH/Screen Motion Lab.app"
DEBUG_APP_PATH="$DERIVED_DATA_PATH/Build/Products/Debug/ScreenMotionLab.app"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Versions/Current/Frameworks/LaunchServices.framework/Versions/Current/Support/lsregister"
LOCAL_BUNDLE_ID=com.screenmotionlab.app

# Never overwrite a bundle while macOS is still running it. Reopening that path
# would reactivate the old process, whose capture permissions belong to the old
# code signature, instead of starting the newly built app.
/usr/bin/swift "$PROJECT_ROOT/scripts/stop-running-local-app.swift" "$LOCAL_APP_PATH" "$DEBUG_APP_PATH"
# Older builds used the real identifier for the intermediate app.
if [[ -f "$DEBUG_APP_PATH/Contents/Info.plist" ]] &&
   [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$DEBUG_APP_PATH/Contents/Info.plist")" == "$LOCAL_BUNDLE_ID" ]]; then
    # The intermediate copy may already be unregistered.
    "$LSREGISTER" -u "$DEBUG_APP_PATH" || true
fi

xcodebuild \
  -project "$PROJECT_ROOT/ThirdParty/Syphon-Framework-main/Syphon.xcodeproj" \
  -scheme Syphon \
  -configuration Debug \
  -arch arm64 \
  -derivedDataPath "$PROJECT_ROOT/build/SyphonDerived" \
  CODE_SIGNING_ALLOWED=NO \
  build

xcodebuild \
  -project "$PROJECT_ROOT/ScreenMotionLab.xcodeproj" \
  -scheme ScreenMotionLab \
  -configuration Debug \
  -arch arm64 \
  -derivedDataPath "$DERIVED_DATA_PATH" \
  CODE_SIGNING_ALLOWED=NO \
  SML_APP_BUNDLE_IDENTIFIER="$LOCAL_BUNDLE_ID.local-build-staging" \
  INFOPLIST_KEY_SMLLocalPersonalBuild=YES \
  build

APP_PATH="$DERIVED_DATA_PATH/Build/Products/Debug/ScreenMotionLab.app"
if [[ ! -d "$APP_PATH" ]]; then
    echo "The local build did not produce ScreenMotionLab.app at: $APP_PATH" >&2
    exit 1
fi

EXTENSION_PATH="$APP_PATH/Contents/Library/SystemExtensions/ScreenMotionLabCamera.systemextension"
EXTENSION_PRODUCT_PATH="$DERIVED_DATA_PATH/Build/Products/Debug/ScreenMotionLabCamera.systemextension"
if [[ -d "$EXTENSION_PRODUCT_PATH" && ! -d "$EXTENSION_PATH" ]]; then
    mkdir -p "$(dirname "$EXTENSION_PATH")"
    ditto "$EXTENSION_PRODUCT_PATH" "$EXTENSION_PATH"
fi

mkdir -p "$LOCAL_OUTPUT_PATH"
rm -rf "$LOCAL_APP_PATH"
ditto "$APP_PATH" "$LOCAL_APP_PATH"
INFO_PLIST="$LOCAL_APP_PATH/Contents/Info.plist"
set_plist_value() {
    local key="$1"
    local type="$2"
    local value="$3"
    if /usr/libexec/PlistBuddy -c "Print :$key" "$INFO_PLIST" >/dev/null 2>&1; then
        /usr/libexec/PlistBuddy -c "Set :$key $value" "$INFO_PLIST"
    else
        /usr/libexec/PlistBuddy -c "Add :$key $type $value" "$INFO_PLIST"
    fi
}

set_plist_value CFBundleIdentifier string "$LOCAL_BUNDLE_ID"
set_plist_value SMLLocalPersonalBuild bool true
set_plist_value NSScreenCaptureUsageDescription string "Screen Motion Lab captures only the screen or window you select to create a live video output."
set_plist_value NSAudioCaptureUsageDescription string "Screen Motion Lab captures system playback only when you enable system audio for OBS."
set_plist_value NSCameraUsageDescription string "Screen Motion Lab uses the camera only when you enable the webcam layer or webcam-only mode."

echo "Built with a local ad-hoc signature. No certificate, Developer ID, Apple Developer Team, notarization, or public-release credentials are used."
echo "Core Media I/O activation may be restricted by macOS signing requirements; use the OBS virtual-camera route for this local build."
LOCAL_EXTENSION_PATH="$LOCAL_APP_PATH/Contents/Library/SystemExtensions/ScreenMotionLabCamera.systemextension"
if [[ -d "$LOCAL_EXTENSION_PATH" ]]; then
    codesign --force --sign - "$LOCAL_EXTENSION_PATH"
fi
codesign --force --deep --sign - "$LOCAL_APP_PATH"
codesign --verify --deep --strict "$LOCAL_APP_PATH"
# Xcode may register its intermediate output. Only the packaged app uses the
# normal bundle identifier and can be reopened by System Settings for it.
"$LSREGISTER" -f -R "$LOCAL_APP_PATH"
ARCHIVE_NAME="ScreenMotionLab-macOS-arm64.zip"
ARCHIVE_PATH="$LOCAL_OUTPUT_PATH/$ARCHIVE_NAME"
CHECKSUM_PATH="$ARCHIVE_PATH.sha256"
rm -f "$ARCHIVE_PATH" "$CHECKSUM_PATH"
ditto -c -k --sequesterRsrc --keepParent "$LOCAL_APP_PATH" "$ARCHIVE_PATH"
(cd "$LOCAL_OUTPUT_PATH" && shasum -a 256 "$ARCHIVE_NAME") > "$CHECKSUM_PATH"

echo "Local app ready: $LOCAL_APP_PATH"
echo "Portable app archive: $ARCHIVE_PATH"
echo "SHA-256 checksum: $CHECKSUM_PATH"
