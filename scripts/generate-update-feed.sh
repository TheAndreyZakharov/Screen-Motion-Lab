#!/bin/bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RELEASE_DMG="${1:-}"
RELEASE_NOTES="${2:-}"
FEED_DIRECTORY="${3:-$PROJECT_ROOT/build/Release/update-feed}"

if [[ -z "$RELEASE_DMG" || ! -f "$RELEASE_DMG" ]]; then
    echo "Usage: $0 /path/to/notarized-release.dmg [release-notes.md] [feed-directory]" >&2
    exit 2
fi
: "${SML_SPARKLE_TOOLS_DIR:?Set SML_SPARKLE_TOOLS_DIR to the Sparkle distribution directory containing bin/generate_appcast.}"
GENERATE_APPCAST="$SML_SPARKLE_TOOLS_DIR/bin/generate_appcast"
if [[ ! -x "$GENERATE_APPCAST" ]]; then
    echo "Sparkle generate_appcast was not found or is not executable: $GENERATE_APPCAST" >&2
    exit 2
fi

DMG_NAME="$(basename "$RELEASE_DMG")"
mkdir -p "$FEED_DIRECTORY"
ditto "$RELEASE_DMG" "$FEED_DIRECTORY/$DMG_NAME"

if [[ -n "$RELEASE_NOTES" ]]; then
    if [[ ! -f "$RELEASE_NOTES" ]]; then
        echo "Release notes file not found: $RELEASE_NOTES" >&2
        exit 2
    fi
    NOTES_NAME="${DMG_NAME%.*}.md"
    ditto "$RELEASE_NOTES" "$FEED_DIRECTORY/$NOTES_NAME"
fi

"$GENERATE_APPCAST" "$FEED_DIRECTORY"

echo "Signed Sparkle appcast and update archive prepared in: $FEED_DIRECTORY"
echo "Upload the DMG, generated appcast, release notes, and any delta archives to the HTTPS directory configured by SML_UPDATE_FEED_URL."
