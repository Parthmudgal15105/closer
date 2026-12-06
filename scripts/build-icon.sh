#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Xcode 26+ compiles the editable layered source and its macOS 14+ fallback.
# Keep generated outputs outside Sources so SwiftPM needs no resource lookup.
ICON_OUTPUT="$PWD/build/icon-assets"
ICON_STANDALONE=default
if [[ $# -gt 1 || ( $# == 1 && "$1" != --update-fallback ) ]]; then
    printf 'Usage: %s [--update-fallback]\n' "$0" >&2
    exit 1
fi
if [[ "${1:-}" == "--update-fallback" ]]; then
    ICON_STANDALONE=all
fi
if [[ -L "$PWD/build" || ( -e "$PWD/build" && ! -d "$PWD/build" ) || -L "$ICON_OUTPUT" || ( -e "$ICON_OUTPUT" && ! -d "$ICON_OUTPUT" ) ]]; then
    printf 'Refusing an unsafe icon output directory\n' >&2
    exit 1
fi
if [[ "$ICON_STANDALONE" == all && ( -L "$PWD/Assets" || -L "$PWD/Assets/Closer.icns" ) ]]; then
    printf 'Refusing a symlink fallback destination\n' >&2
    exit 1
fi
mkdir -p "$PWD/build"
ICON_LOCK="$PWD/build/.closer-icon.lock"
if ! mkdir "$ICON_LOCK" 2>/dev/null; then
    printf 'Icon compilation is locked; inspect %s before clearing a stale lock.\n' "$ICON_LOCK" >&2
    exit 1
fi
ICON_STAGE=""
FALLBACK_STAGE=""
ICON_REPLACING=false
cleanup() {
    local status=$?
    if [[ -n "$FALLBACK_STAGE" ]]; then rm -f "$FALLBACK_STAGE"; fi
    if [[ -n "$ICON_STAGE" ]]; then
        # A later fallback-install failure must roll back the compiled outputs too.
        if [[ "$status" != 0 && "$ICON_REPLACING" == true ]]; then
            rm -rf "$ICON_OUTPUT"
        fi
        if [[ -d "$ICON_STAGE/previous" && ! -e "$ICON_OUTPUT" && ! -L "$ICON_OUTPUT" ]]; then
            if ! mv "$ICON_STAGE/previous" "$ICON_OUTPUT"; then
                printf 'Recover previous icons from %s/previous\n' "$ICON_STAGE" >&2
                rmdir "$ICON_LOCK"
                exit 1
            fi
        fi
        rm -rf "$ICON_STAGE"
    fi
    rmdir "$ICON_LOCK"
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
ICON_STAGE=$(mktemp -d "$PWD/build/.closer-icon.XXXXXX")
mkdir "$ICON_STAGE/output"
xcrun actool "$PWD/Assets/Closer.icon" \
    --compile "$ICON_STAGE/output" \
    --output-format human-readable-text --warnings --errors \
    --platform macosx --minimum-deployment-target 14.0 \
    --app-icon Closer --standalone-icon-behavior "$ICON_STANDALONE" \
    --output-partial-info-plist "$ICON_STAGE/output/icon-info.plist"

# A successful tool exit must not make a stale catalog look like a fresh build.
for artifact in Assets.car Closer.icns icon-info.plist; do
    if [[ ! -s "$ICON_STAGE/output/$artifact" || -L "$ICON_STAGE/output/$artifact" ]]; then
        printf 'Missing or unsafe compiled icon artifact: %s\n' "$artifact" >&2
        exit 1
    fi
done
plutil -lint "$ICON_STAGE/output/icon-info.plist"
# Copy into a private file beside the fallback before replacing either output.
# A failed/partial copy must never truncate the previously usable source asset.
if [[ "$ICON_STANDALONE" == all ]]; then
    FALLBACK_STAGE=$(mktemp "$PWD/Assets/.closer-fallback.XXXXXX")
    cp "$ICON_STAGE/output/Closer.icns" "$FALLBACK_STAGE"
fi
if [[ -d "$ICON_OUTPUT" ]]; then mv "$ICON_OUTPUT" "$ICON_STAGE/previous"; fi
ICON_REPLACING=true
mv "$ICON_STAGE/output" "$ICON_OUTPUT"

if [[ "${1:-}" == "--update-fallback" ]]; then
    mv -f "$FALLBACK_STAGE" "$PWD/Assets/Closer.icns"
    FALLBACK_STAGE=""
fi
