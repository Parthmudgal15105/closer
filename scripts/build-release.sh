#!/bin/bash
# Developer ID release packaging, separate from build/Closer.app. Never uploads or notarizes.
set -euo pipefail
cd "$(dirname "$0")/.."
usage() {
    printf 'Usage: %s (--identity "Developer ID Application: NAME (TEAMID)" | --ad-hoc-dry-run) [--universal]\n' "$0" >&2
    printf 'CLOSER_SIGN_IDENTITY may supply the identity instead of --identity.\n' >&2
    exit 2
}
IDENTITY="${CLOSER_SIGN_IDENTITY:-}"
MODE=""
UNIVERSAL=false
while [[ $# -gt 0 ]]; do
    case "$1" in
        --identity) [[ $# -ge 2 ]] || usage; IDENTITY="$2"; shift 2 ;;
        --ad-hoc-dry-run) MODE=ad-hoc; shift ;;
        --universal) UNIVERSAL=true; shift ;;
        *) usage ;;
    esac
done
if [[ "$MODE" == ad-hoc && -n "$IDENTITY" ]]; then usage; fi
if [[ -z "$MODE" ]]; then
    [[ -n "$IDENTITY" ]] || usage
    if [[ "$IDENTITY" != "Developer ID Application: "* ]]; then
        printf 'Refusing identity that is not a Developer ID Application certificate.\n' >&2
        exit 1
    fi
    MODE=developer-id
fi

# Keep identity values in sync with scripts/build-app.sh (checked by test-build-release.sh).
BUNDLE_ID=local.parth.closer
VERSION=0.1.1
BUILD=2
ARCH_FLAGS=(--arch arm64)
ARCHS=arm64
ARCH_LABEL=arm64
if [[ "$UNIVERSAL" == true ]]; then
    ARCH_FLAGS=(--arch arm64 --arch x86_64)
    ARCHS="arm64 x86_64"
    ARCH_LABEL=universal
fi
STAMP="${CLOSER_RELEASE_STAMP:-$(date -u +%Y%m%dT%H%M%SZ)}"
[[ "$STAMP" =~ ^[A-Za-z0-9-]+$ ]] || { printf 'Invalid release stamp\n' >&2; exit 1; }
NAME="Closer-$VERSION-$BUILD-$ARCH_LABEL"
if [[ "$MODE" == ad-hoc ]]; then NAME="$NAME-adhoc-NOT-FOR-DISTRIBUTION"; fi

RELEASE_ROOT="$PWD/release"
if [[ -L "$RELEASE_ROOT" || ( -e "$RELEASE_ROOT" && ! -d "$RELEASE_ROOT" ) ]]; then
    printf 'Refusing an unsafe release directory: %s\n' "$RELEASE_ROOT" >&2
    exit 1
fi
OUTPUT_DIR="$RELEASE_ROOT/$NAME-$STAMP"
if [[ -e "$OUTPUT_DIR" || -L "$OUTPUT_DIR" ]]; then
    printf 'Refusing to overwrite existing release output: %s\n' "$OUTPUT_DIR" >&2
    exit 1
fi

# Separate scratch path: the local ad-hoc workflow's .build/release products stay untouched.
SCRATCH="$PWD/.build/developer-id-$ARCH_LABEL"
swift build -c release --product Closer --scratch-path "$SCRATCH" "${ARCH_FLAGS[@]}"
BIN_DIR=$(swift build -c release --scratch-path "$SCRATCH" "${ARCH_FLAGS[@]}" --show-bin-path)

mkdir -p "$RELEASE_ROOT"
RELEASE_LOCK="$RELEASE_ROOT/.closer-release.lock"
if ! mkdir "$RELEASE_LOCK" 2>/dev/null; then
    printf 'Release packaging is locked; inspect %s before clearing a stale lock.\n' "$RELEASE_LOCK" >&2
    exit 1
fi
STAGING_DIR=""
cleanup() {
    local status=$?
    if [[ -n "$STAGING_DIR" ]]; then rm -rf "$STAGING_DIR"; fi
    rmdir "$RELEASE_LOCK"
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
STAGING_DIR=$(mktemp -d "$RELEASE_ROOT/.closer-release.XXXXXX")
STAGED_APP="$STAGING_DIR/Closer.app"
mkdir -p "$STAGED_APP/Contents/MacOS" "$STAGED_APP/Contents/Resources"
cp "$BIN_DIR/Closer" "$STAGED_APP/Contents/MacOS/Closer"

# Compile the layered icon privately; build/icon-assets belongs to the local workflow.
cp "$PWD/Assets/Closer.icns" "$STAGED_APP/Contents/Resources/Closer.icns"
ICON_LAYERED=false
if XCODE_VERSION=$(xcodebuild -version 2>/dev/null); then
    XCODE_MAJOR=$(awk '/^Xcode / { split($2, version, "."); print version[1] }' <<< "$XCODE_VERSION")
    if [[ "${XCODE_MAJOR:-0}" -ge 26 ]]; then
        mkdir "$STAGING_DIR/icon"
        xcrun actool "$PWD/Assets/Closer.icon" \
            --compile "$STAGING_DIR/icon" \
            --output-format human-readable-text --warnings --errors \
            --platform macosx --minimum-deployment-target 14.0 \
            --app-icon Closer --standalone-icon-behavior default \
            --output-partial-info-plist "$STAGING_DIR/icon/icon-info.plist"
        for artifact in Assets.car Closer.icns; do
            if [[ ! -s "$STAGING_DIR/icon/$artifact" || -L "$STAGING_DIR/icon/$artifact" ]]; then
                printf 'Missing or unsafe compiled icon artifact: %s\n' "$artifact" >&2
                exit 1
            fi
            cp "$STAGING_DIR/icon/$artifact" "$STAGED_APP/Contents/Resources/$artifact"
        done
        ICON_LAYERED=true
    fi
fi
cat > "$STAGED_APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Closer</string>
<key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
<key>CFBundleName</key><string>Closer</string>
<key>CFBundleDisplayName</key><string>Closer</string>
<key>CFBundleIconFile</key><string>Closer</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$BUILD</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
if [[ "$ICON_LAYERED" == true ]]; then
    /usr/libexec/PlistBuddy -c 'Add :CFBundleIconName string Closer' "$STAGED_APP/Contents/Info.plist"
fi
plutil -lint "$STAGED_APP/Contents/Info.plist"

# Single executable, no nested code: sign the bundle once. No --deep, no entitlements.
if [[ "$MODE" == developer-id ]]; then
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$STAGED_APP"
else
    codesign --force --options runtime --timestamp=none --sign - "$STAGED_APP"
fi
bash "$PWD/scripts/verify-release.sh" "$STAGED_APP" --mode "$MODE" --archs "$ARCHS"

ZIP_NAME="$NAME.zip"
ditto -c -k --sequesterRsrc --keepParent "$STAGED_APP" "$STAGING_DIR/$ZIP_NAME"
# Confirm the archive round-trips to an identical, still-valid bundle.
mkdir "$STAGING_DIR/zip-check"
ditto -x -k "$STAGING_DIR/$ZIP_NAME" "$STAGING_DIR/zip-check"
diff -r "$STAGED_APP" "$STAGING_DIR/zip-check/Closer.app"
codesign --verify --strict "$STAGING_DIR/zip-check/Closer.app"
rm -rf "$STAGING_DIR/zip-check" "$STAGING_DIR/icon"
(cd "$STAGING_DIR" && shasum -a 256 "$ZIP_NAME" > "$ZIP_NAME.sha256")

SIGNATURE=$(codesign -dvvv "$STAGED_APP" 2>&1)
{
    printf 'mode=%s\n' "$MODE"
    if [[ "$MODE" == ad-hoc ]]; then printf 'distributable=no (ad-hoc dry run; not Developer ID signed, not notarized)\n'; else printf 'distributable=after-notarization-and-stapling\n'; fi
    printf 'bundle_id=%s\nversion=%s\nbuild=%s\narchs=%s\nstamp=%s\n' "$BUNDLE_ID" "$VERSION" "$BUILD" "$ARCHS" "$STAMP"
    printf 'zip=%s\n' "$ZIP_NAME"
    printf 'zip_sha256=%s\n' "$(awk '{ print $1 }' "$STAGING_DIR/$ZIP_NAME.sha256")"
    printf 'executable_sha256=%s\n' "$(shasum -a 256 "$STAGED_APP/Contents/MacOS/Closer" | awk '{ print $1 }')"
    grep -E '^(Authority|TeamIdentifier|Timestamp|Signature)=' <<< "$SIGNATURE" | sed 's/^/signature./' || true
    printf 'notarized=no\nstapled=no\n'
} > "$STAGING_DIR/RELEASE-MANIFEST.txt"

# mv into an existing directory would nest the release inside it; never overwrite.
if [[ -e "$OUTPUT_DIR" || -L "$OUTPUT_DIR" ]]; then
    printf 'Refusing to overwrite existing release output: %s\n' "$OUTPUT_DIR" >&2
    exit 1
fi
mv "$STAGING_DIR" "$OUTPUT_DIR"
STAGING_DIR=""
printf 'Release output: %s\n' "$OUTPUT_DIR"
if [[ "$MODE" == ad-hoc ]]; then
    printf 'Ad-hoc dry run only: this artifact is NOT distributable and cannot be notarized.\n'
else
    printf 'Not notarized. Next step (requires separate approval): scripts/notarize-release.sh "%s"\n' "$OUTPUT_DIR"
fi
