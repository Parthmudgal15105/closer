#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build --product CloserFixture
swift build --product CloserSmoke
BIN_DIR=$(swift build --show-bin-path)
FIXTURE_DIR=$(mktemp -d /tmp/closer-fixtures.XXXXXX)
cleanup() {
    local status=$?
    if [[ "$status" == 0 ]]; then
        rm -rf "$FIXTURE_DIR"
    else
        printf 'Smoke test failed; fixture artifacts retained at %s\n' "$FIXTURE_DIR" >&2
    fi
    exit "$status"
}
trap cleanup EXIT
for KIND in normal refusing; do
    FIXTURE_APP="$FIXTURE_DIR/$KIND.app"
    mkdir -p "$FIXTURE_APP/Contents/MacOS"
    cp "$BIN_DIR/CloserFixture" "$FIXTURE_APP/Contents/MacOS/CloserFixture"
    cat > "$FIXTURE_APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>CloserFixture</string>
<key>CFBundleIdentifier</key><string>local.closer.fixture.${FIXTURE_DIR##*/}.$KIND</string>
<key>CFBundleName</key><string>Closer Test $KIND</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
    codesign --force --sign - "$FIXTURE_APP"
done
"$BIN_DIR/CloserSmoke" "$FIXTURE_DIR/normal.app" "$FIXTURE_DIR/refusing.app"
