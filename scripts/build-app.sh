#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -L "$PWD/build" || ( -e "$PWD/build" && ! -d "$PWD/build" ) ]]; then
    printf 'Refusing an unsafe build directory: %s\n' "$PWD/build" >&2
    exit 1
fi
swift build -c release --product Closer
BIN_DIR=$(swift build -c release --show-bin-path)
APP_DIR="$PWD/build/Closer.app"
mkdir -p "$PWD/build"
PACKAGING_LOCK="$PWD/build/.closer-package.lock"
if ! mkdir "$PACKAGING_LOCK" 2>/dev/null; then
    printf 'Packaging is locked. If no build is running, remove %s and retry.\n' "$PACKAGING_LOCK" >&2
    exit 1
fi
STAGING_DIR=""
cleanup() {
    local status=$?
    if [[ -n "$STAGING_DIR" ]]; then
        if [[ -d "$STAGING_DIR/previous.app" && ! -e "$APP_DIR" && ! -L "$APP_DIR" ]]; then
            if ! mv "$STAGING_DIR/previous.app" "$APP_DIR"; then
                printf 'Could not restore the previous app; recover it from %s/previous.app\n' "$STAGING_DIR" >&2
                rmdir "$PACKAGING_LOCK"
                exit 1
            fi
        fi
        rm -rf "$STAGING_DIR"
    fi
    rmdir "$PACKAGING_LOCK"
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
if [[ -L "$APP_DIR" || ( -e "$APP_DIR" && ! -d "$APP_DIR" ) ]]; then
    printf 'Refusing to replace a symlink or non-directory: %s\n' "$APP_DIR" >&2
    exit 1
fi
STAGING_DIR=$(mktemp -d "$PWD/build/.closer-package.XXXXXX")
STAGED_APP="$STAGING_DIR/Closer.app"
mkdir -p "$STAGED_APP/Contents/MacOS" "$STAGED_APP/Contents/Resources"
cp "$BIN_DIR/Closer" "$STAGED_APP/Contents/MacOS/Closer"
# Keep Command Line Tools / older Xcode packaging working with the generated fallback.
# With Xcode 26+, also compile the layered icon for current system appearances.
cp "$PWD/Assets/Closer.icns" "$STAGED_APP/Contents/Resources/Closer.icns"
ICON_LAYERED=false
if XCODE_VERSION=$(xcodebuild -version 2>/dev/null); then
    XCODE_MAJOR=$(awk '/^Xcode / { split($2, version, "."); print version[1] }' <<< "$XCODE_VERSION")
    if [[ "${XCODE_MAJOR:-0}" -ge 26 ]]; then
        bash "$PWD/scripts/build-icon.sh"
        cp "$PWD/build/icon-assets/Assets.car" "$STAGED_APP/Contents/Resources/Assets.car"
        cp "$PWD/build/icon-assets/Closer.icns" "$STAGED_APP/Contents/Resources/Closer.icns"
        ICON_LAYERED=true
    fi
fi
if [[ "$ICON_LAYERED" == false ]]; then
    rm -f "$STAGED_APP/Contents/Resources/Assets.car"
fi
cat > "$STAGED_APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Closer</string>
<key>CFBundleIdentifier</key><string>local.parth.closer</string>
<key>CFBundleName</key><string>Closer</string>
<key>CFBundleDisplayName</key><string>Closer</string>
<key>CFBundleIconFile</key><string>Closer</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.1</string>
<key>CFBundleVersion</key><string>2</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
if [[ "$ICON_LAYERED" == true ]]; then
    /usr/libexec/PlistBuddy -c 'Add :CFBundleIconName string Closer' "$STAGED_APP/Contents/Info.plist"
fi
plutil -lint "$STAGED_APP/Contents/Info.plist"
codesign --force --options runtime --sign - "$STAGED_APP"
codesign --verify --strict "$STAGED_APP"
# Keep the old bundle intact until the staged one passes every check.
if [[ -d "$APP_DIR" ]]; then mv "$APP_DIR" "$STAGING_DIR/previous.app"; fi
mv "$STAGED_APP" "$APP_DIR"
printf 'Built %s\n' "$APP_DIR"
