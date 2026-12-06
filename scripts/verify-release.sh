#!/bin/bash
# Read-only validation of a release Closer.app; never modifies the bundle.
set -euo pipefail
usage() {
    printf 'Usage: %s <Closer.app> [--mode developer-id|ad-hoc] [--archs "arm64[ x86_64]"] [--stapled]\n' "$0" >&2
    exit 2
}
[[ $# -ge 1 ]] || usage
APP="$1"; shift
MODE=developer-id
ARCHS=""
STAPLED=false
while [[ $# -gt 0 ]]; do
    case "$1" in
        --mode) [[ $# -ge 2 ]] || usage; MODE="$2"; shift 2 ;;
        --archs) [[ $# -ge 2 ]] || usage; ARCHS="$2"; shift 2 ;;
        --stapled) STAPLED=true; shift ;;
        *) usage ;;
    esac
done
[[ "$MODE" == developer-id || "$MODE" == ad-hoc ]] || usage
BUNDLE_ID=local.parth.closer
VERSION=0.1.1
BUILD=2
fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
pass() { printf 'ok: %s\n' "$1"; }

[[ -d "$APP" && ! -L "$APP" ]] || fail "not a real app directory: $APP"
if [[ -n "$(find "$APP" -type l)" ]]; then fail 'bundle contains symlinks'; fi

# Exact shipping inventory: fixtures, smoke tools, logs or stray files fail here.
REQUIRED='./Contents/Info.plist
./Contents/MacOS/Closer
./Contents/Resources/Closer.icns
./Contents/_CodeSignature/CodeResources'
OPTIONAL='./Contents/Resources/Assets.car'
if [[ "$STAPLED" == true ]]; then OPTIONAL="$OPTIONAL
./Contents/CodeResources"; fi
ACTUAL=$(cd "$APP" && find . -type f | LC_ALL=C sort)
while IFS= read -r file; do
    grep -qxF "$file" <<< "$ACTUAL" || fail "missing $file"
done <<< "$REQUIRED"
while IFS= read -r file; do
    grep -qxF "$file" <<< "$REQUIRED" || grep -qxF "$file" <<< "$OPTIONAL" || fail "unexpected bundle file $file"
done <<< "$ACTUAL"
pass 'bundle inventory matches the shipping allow-list'

PLIST="$APP/Contents/Info.plist"
plutil -lint -s "$PLIST" || fail 'Info.plist is invalid'
plist_value() { /usr/libexec/PlistBuddy -c "Print :$1" "$PLIST" 2>/dev/null || true; }
[[ "$(plist_value CFBundleIdentifier)" == "$BUNDLE_ID" ]] || fail 'unexpected bundle identifier'
[[ "$(plist_value CFBundleShortVersionString)" == "$VERSION" ]] || fail 'unexpected version'
[[ "$(plist_value CFBundleVersion)" == "$BUILD" ]] || fail 'unexpected build number'
[[ "$(plist_value CFBundleExecutable)" == Closer ]] || fail 'unexpected executable name'
[[ "$(plist_value LSMinimumSystemVersion)" == 14.0 ]] || fail 'unexpected minimum macOS'
pass "Info.plist $BUNDLE_ID $VERSION ($BUILD), macOS 14.0+"

EXE="$APP/Contents/MacOS/Closer"
FOUND_ARCHS=$(lipo -archs "$EXE")
for arch in $FOUND_ARCHS; do
    [[ "$arch" == arm64 || "$arch" == x86_64 ]] || fail "unsupported architecture $arch"
done
if [[ -n "$ARCHS" ]]; then
    [[ "$(tr ' ' '\n' <<< "$FOUND_ARCHS" | LC_ALL=C sort | xargs)" == "$(tr ' ' '\n' <<< "$ARCHS" | LC_ALL=C sort | xargs)" ]] \
        || fail "architectures '$FOUND_ARCHS' differ from expected '$ARCHS'"
fi
ARCH_COUNT=$(wc -w <<< "$FOUND_ARCHS" | tr -d ' ')
[[ "$(vtool -show-build "$EXE" | grep -c 'minos 14.0')" == "$ARCH_COUNT" ]] || fail 'executable minimum OS is not 14.0 for every architecture'
pass "architectures: $FOUND_ARCHS (minos 14.0)"

# Only system frameworks/libraries; no bundled or test code.
NON_SYSTEM=$(otool -arch all -L "$EXE" | awk '/^\t/ { print $1 }' | grep -v -E '^/(System/Library|usr/lib)/' || true)
[[ -z "$NON_SYSTEM" ]] || fail "non-system linked libraries: $NON_SYSTEM"
if grep -a -q -E 'CloserFixture|CloserSmoke|XCTest' "$EXE"; then fail 'executable references test targets'; fi
pass 'links only system libraries; no test target references'

codesign --verify --strict --deep "$APP" || fail 'strict signature verification failed'
SIGNATURE=$(codesign -dvvv "$APP" 2>&1)
grep -q -E '^CodeDirectory .*flags=0x[0-9a-f]+\([^)]*runtime' <<< "$SIGNATURE" || fail 'Hardened Runtime flag missing'
ENTITLEMENTS=$(codesign -d --entitlements - --xml "$APP" 2>/dev/null || true)
[[ -z "$ENTITLEMENTS" ]] || fail 'signature carries entitlements; release must have none (App Sandbox stays disabled)'
pass 'strict signature, Hardened Runtime, no entitlements (App Sandbox disabled)'

if [[ "$MODE" == ad-hoc ]]; then
    grep -q '^Signature=adhoc' <<< "$SIGNATURE" || fail 'expected an ad-hoc dry-run signature'
    pass 'ad-hoc dry-run signature: NOT a Developer ID release, not distributable'
    exit 0
fi
grep -q '^Authority=Developer ID Application: ' <<< "$SIGNATURE" || fail 'not signed by a Developer ID Application certificate'
grep -q '^Authority=Developer ID Certification Authority$' <<< "$SIGNATURE" || fail 'Developer ID certificate chain missing'
grep -q '^Authority=Apple Root CA$' <<< "$SIGNATURE" || fail 'Apple Root CA missing from chain'
TEAM=$(sed -n 's/^TeamIdentifier=//p' <<< "$SIGNATURE")
[[ -n "$TEAM" && "$TEAM" != 'not set' ]] || fail 'team identifier missing'
grep -q '^Timestamp=' <<< "$SIGNATURE" || fail 'secure timestamp missing'
pass 'Developer ID Application signature with secure timestamp'
if [[ "$STAPLED" == true ]]; then
    xcrun stapler validate -q "$APP" || fail 'stapled ticket did not validate'
    spctl --assess --type execute "$APP" || fail 'Gatekeeper assessment rejected the stapled app'
    pass 'stapled ticket validates; Gatekeeper accepts'
fi
