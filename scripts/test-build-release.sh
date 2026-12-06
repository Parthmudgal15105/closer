#!/bin/bash
# Release-pipeline tests in a disposable project. Ad-hoc paths use the real codesign;
# Developer ID signing, actool, notarytool, stapler and Gatekeeper are simulated. Nothing is uploaded.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_ROOT=$(mktemp -d /tmp/closer-release-tests.XXXXXX)
trap 'rm -rf "$TEST_ROOT"' EXIT
PROJECT="$TEST_ROOT/project"
mkdir -p "$PROJECT/scripts" "$PROJECT/Assets" "$PROJECT/build/Closer.app/Contents/MacOS" "$PROJECT/build/icon-assets" \
    "$TEST_ROOT/bin" "$TEST_ROOT/devid-bin" "$TEST_ROOT/compiled"
cp scripts/build-release.sh scripts/verify-release.sh scripts/notarize-release.sh scripts/build-app.sh "$PROJECT/scripts/"
cp Assets/Closer.icns "$PROJECT/Assets/Closer.icns"
cp -R Assets/Closer.icon "$PROJECT/Assets/Closer.icon"
printf 'local app' > "$PROJECT/build/Closer.app/Contents/MacOS/Closer"
printf 'local icons' > "$PROJECT/build/icon-assets/Assets.car"
cp -R "$PROJECT/build" "$TEST_ROOT/expected-build"
printf 'print("release test")\n' > "$TEST_ROOT/main.swift"
swiftc -target arm64-apple-macos14.0 "$TEST_ROOT/main.swift" -o "$TEST_ROOT/compiled/Closer"
export CLOSER_TEST_ROOT="$TEST_ROOT" CLOSER_TEST_BIN="$TEST_ROOT/compiled"

cat > "$TEST_ROOT/bin/swift" <<'SH'
#!/bin/bash
[[ " $* " == *" --scratch-path "*"/.build/developer-id-"* ]] || exit 76
if [[ " $* " == *" --show-bin-path "* ]]; then printf '%s\n' "$CLOSER_TEST_BIN"; fi
SH
printf '#!/bin/bash\nprintf "Xcode 27.1\\nBuild version TEST\\n"\n' > "$TEST_ROOT/bin/xcodebuild"
cat > "$TEST_ROOT/bin/xcrun" <<'SH'
#!/bin/bash
set -euo pipefail
case "$1" in
    actool)
        while [[ $# -gt 0 ]]; do
            if [[ "$1" == --compile ]]; then shift; OUTPUT="$1"; fi
            shift
        done
        printf 'compiled catalog' > "$OUTPUT/Assets.car"
        printf 'compiled icon' > "$OUTPUT/Closer.icns"
        printf '<?xml version="1.0"?><plist version="1.0"><dict/></plist>' > "$OUTPUT/icon-info.plist" ;;
    notarytool)
        printf '%s\n' "$*" >> "$CLOSER_TEST_ROOT/notary.log"
        if [[ "$2" == submit ]]; then
            printf '{"id":"00000000-test","status":"%s","message":"simulated"}\n' "${CLOSER_TEST_NOTARY_STATUS:-Accepted}"
        elif [[ "$2" == log ]]; then
            printf '{"status":"simulated"}\n' > "${@: -1}"
        fi ;;
    stapler)
        if [[ "$2" == staple ]]; then printf 'simulated ticket' > "${@: -1}/Contents/CodeResources"
        else [[ -f "${@: -1}/Contents/CodeResources" ]]; fi ;;
    *) exec /usr/bin/xcrun "$@" ;;
esac
SH
printf '#!/bin/bash\nexit 0\n' > "$TEST_ROOT/devid-bin/spctl"
# Simulated Developer ID: checks the requested flags, signs ad hoc, then reports a Developer ID chain.
cat > "$TEST_ROOT/devid-bin/codesign" <<'SH'
#!/bin/bash
set -euo pipefail
APP="${@: -1}"
if [[ " $* " == *" --sign "* ]]; then
    [[ "${CLOSER_TEST_FAIL_SIGN:-0}" != 1 ]] || exit 73
    [[ " $* " == *" --options runtime "* && " $* " == *" --timestamp "* ]] || exit 75
    [[ " $* " != *" --deep "* && " $* " != *"--entitlements"* ]] || exit 77
    [[ " $* " == *" --sign Developer ID Application: Test Release (TEST123456) "* ]] || exit 78
    /usr/bin/codesign --force --options runtime --sign - "$APP"
    if [[ "${CLOSER_TEST_EXTRA_FILE:-0}" == 1 ]]; then printf 'fixture' > "$APP/Contents/Resources/CloserFixture"; fi
elif [[ "$1" == -dvvv ]]; then
    /usr/bin/codesign "$@" 2>&1 | sed -e 's/^Signature=adhoc$/Authority=Developer ID Application: Test Release (TEST123456)\
Authority=Developer ID Certification Authority\
Authority=Apple Root CA\
Timestamp=Oct 30, 2026 at 12:00:00/' -e 's/^TeamIdentifier=not set$/TeamIdentifier=TEST123456/' >&2
else
    exec /usr/bin/codesign "$@"
fi
SH
chmod +x "$TEST_ROOT/bin/"* "$TEST_ROOT/devid-bin/"*
export PATH="$TEST_ROOT/bin:$PATH"
DEVID_PATH="$TEST_ROOT/devid-bin:$PATH"
IDENTITY='Developer ID Application: Test Release (TEST123456)'
RELEASE="$PROJECT/release"
fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
assert_clean() {
    diff -r "$TEST_ROOT/expected-build" "$PROJECT/build" || fail 'local build outputs changed'
    if [[ -d "$RELEASE" ]] && find "$RELEASE" -name '.closer-*' | grep -q .; then fail 'staging or lock left behind'; fi
}
expect_failure() {
    local label="$1"; shift
    if "$@" > "$TEST_ROOT/output" 2>&1; then fail "expected failure: $label"; fi
    assert_clean
}
release_count() { find "$RELEASE" -mindepth 1 -maxdepth 1 ! -name '.*' 2>/dev/null | wc -l | tr -d ' '; }

# Argument and identity guards.
expect_failure 'no signing mode' bash "$PROJECT/scripts/build-release.sh"
expect_failure 'development identity' bash "$PROJECT/scripts/build-release.sh" --identity 'Apple Development: Test (TEST123456)'
expect_failure 'identity plus dry run' bash "$PROJECT/scripts/build-release.sh" --identity "$IDENTITY" --ad-hoc-dry-run

# Real ad-hoc dry run: separate output, full validation, zip round trip, checksum.
CLOSER_RELEASE_STAMP=adhoc bash "$PROJECT/scripts/build-release.sh" --ad-hoc-dry-run > "$TEST_ROOT/output" 2>&1 \
    || { cat "$TEST_ROOT/output" >&2; fail 'ad-hoc dry run'; }
ADHOC="$RELEASE/Closer-0.1.1-2-arm64-adhoc-NOT-FOR-DISTRIBUTION-adhoc"
[[ -d "$ADHOC/Closer.app" ]] || fail 'ad-hoc release app missing'
(cd "$ADHOC" && shasum -a 256 -c -s Closer-0.1.1-2-arm64-adhoc-NOT-FOR-DISTRIBUTION.zip.sha256) || fail 'ad-hoc checksum'
grep -qx 'mode=ad-hoc' "$ADHOC/RELEASE-MANIFEST.txt" && grep -q '^distributable=no' "$ADHOC/RELEASE-MANIFEST.txt" || fail 'ad-hoc manifest'
[[ "$(/usr/bin/codesign -d --entitlements - --xml "$ADHOC/Closer.app" 2>/dev/null)" == '' ]] || fail 'entitlements present'
assert_clean

# Release Info.plist matches the local build's identity (plus the layered icon name).
sed -n "/<<'PLIST'/,/^PLIST$/p" scripts/build-app.sh | sed '1d;$d' > "$TEST_ROOT/local.plist"
cp "$ADHOC/Closer.app/Contents/Info.plist" "$TEST_ROOT/release.plist"
/usr/libexec/PlistBuddy -c 'Delete :CFBundleIconName' "$TEST_ROOT/release.plist" > /dev/null
plutil -convert json -o "$TEST_ROOT/local.json" "$TEST_ROOT/local.plist"
plutil -convert json -o "$TEST_ROOT/release.json" "$TEST_ROOT/release.plist"
cmp -s "$TEST_ROOT/local.json" "$TEST_ROOT/release.json" || fail 'release plist drifted from build-app.sh'

# Never overwrite an existing release; never notarize a dry run.
COUNT=$(release_count)
expect_failure 'existing output' env CLOSER_RELEASE_STAMP=adhoc bash "$PROJECT/scripts/build-release.sh" --ad-hoc-dry-run
expect_failure 'notarize ad-hoc' bash "$PROJECT/scripts/notarize-release.sh" "$ADHOC"
[[ ! -e "$TEST_ROOT/notary.log" ]] || fail 'notarytool invoked for ad-hoc output'

# Lock and symlink defenses.
mkdir "$RELEASE/.closer-release.lock"
if CLOSER_RELEASE_STAMP=locked bash "$PROJECT/scripts/build-release.sh" --ad-hoc-dry-run > "$TEST_ROOT/output" 2>&1; then fail 'lock ignored'; fi
[[ -d "$RELEASE/.closer-release.lock" ]] || fail 'active lock removed'
rmdir "$RELEASE/.closer-release.lock"
assert_clean
mv "$RELEASE" "$TEST_ROOT/outside-release"
ln -s "$TEST_ROOT/outside-release" "$RELEASE"
expect_failure 'symlink release dir' env CLOSER_RELEASE_STAMP=symlink bash "$PROJECT/scripts/build-release.sh" --ad-hoc-dry-run
[[ ! -e "$TEST_ROOT/outside-release/Closer-0.1.1-2-arm64-adhoc-NOT-FOR-DISTRIBUTION-symlink" ]] || fail 'wrote through symlink'
rm "$RELEASE"; mv "$TEST_ROOT/outside-release" "$RELEASE"
[[ "$(release_count)" == "$COUNT" ]] || fail 'failed runs published output'

# Validator rejects sandbox entitlements, missing runtime, extra files and symlinks.
probe() { rm -rf "$TEST_ROOT/probe.app"; cp -R "$ADHOC/Closer.app" "$TEST_ROOT/probe.app"; }
expect_rejected() {
    if bash "$PROJECT/scripts/verify-release.sh" "$TEST_ROOT/probe.app" --mode ad-hoc > "$TEST_ROOT/output" 2>&1; then fail "validator accepted $1"; fi
}
bash "$PROJECT/scripts/verify-release.sh" "$ADHOC/Closer.app" --mode ad-hoc --archs arm64 > /dev/null || fail 'validator rejected good app'
if bash "$PROJECT/scripts/verify-release.sh" "$ADHOC/Closer.app" --mode developer-id > /dev/null 2>&1; then fail 'ad-hoc accepted as Developer ID'; fi
cat > "$TEST_ROOT/sandbox.entitlements" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>com.apple.security.app-sandbox</key><true/></dict></plist>
PLIST
probe; /usr/bin/codesign --force --options runtime --entitlements "$TEST_ROOT/sandbox.entitlements" --sign - "$TEST_ROOT/probe.app" 2> /dev/null
expect_rejected 'sandbox entitlement'
probe; /usr/bin/codesign --force --sign - "$TEST_ROOT/probe.app" 2> /dev/null
expect_rejected 'missing Hardened Runtime'
probe; printf 'x' > "$TEST_ROOT/probe.app/Contents/Resources/CloserSmoke"; /usr/bin/codesign --force --options runtime --sign - "$TEST_ROOT/probe.app" 2> /dev/null
expect_rejected 'test artifact in bundle'
probe; ln -s /tmp "$TEST_ROOT/probe.app/Contents/Resources/link"
expect_rejected 'symlink in bundle'
probe; printf 'tampered' >> "$TEST_ROOT/probe.app/Contents/Info.plist"
expect_rejected 'broken signature'

# Simulated Developer ID: required codesign flags, failure isolation, then notarization helper.
expect_failure 'signing failure' env PATH="$DEVID_PATH" CLOSER_TEST_FAIL_SIGN=1 CLOSER_RELEASE_STAMP=f1 \
    bash "$PROJECT/scripts/build-release.sh" --identity "$IDENTITY"
expect_failure 'packaged test artifact' env PATH="$DEVID_PATH" CLOSER_TEST_EXTRA_FILE=1 CLOSER_RELEASE_STAMP=f2 \
    bash "$PROJECT/scripts/build-release.sh" --identity "$IDENTITY"
[[ "$(release_count)" == "$COUNT" ]] || fail 'failed Developer ID run published output'
PATH="$DEVID_PATH" CLOSER_RELEASE_STAMP=devid CLOSER_SIGN_IDENTITY="$IDENTITY" bash "$PROJECT/scripts/build-release.sh" > "$TEST_ROOT/output" 2>&1 \
    || { cat "$TEST_ROOT/output" >&2; fail 'simulated Developer ID build'; }
DEVID="$RELEASE/Closer-0.1.1-2-arm64-devid"
grep -qx 'mode=developer-id' "$DEVID/RELEASE-MANIFEST.txt" && grep -qx 'notarized=no' "$DEVID/RELEASE-MANIFEST.txt" || fail 'Developer ID manifest'
grep -q '^signature.TeamIdentifier=TEST123456$' "$DEVID/RELEASE-MANIFEST.txt" || fail 'manifest signing record'
assert_clean
cp -R "$DEVID" "$TEST_ROOT/devid-before"

PATH="$DEVID_PATH" bash "$PROJECT/scripts/notarize-release.sh" "$DEVID" > "$TEST_ROOT/output" 2>&1 || fail 'notarize dry run'
grep -q 'Nothing was uploaded' "$TEST_ROOT/output" || fail 'dry run did not state no upload'
[[ ! -e "$TEST_ROOT/notary.log" ]] || fail 'notarytool invoked without --submit'
expect_failure 'submit without profile' env PATH="$DEVID_PATH" bash "$PROJECT/scripts/notarize-release.sh" "$DEVID" --submit
expect_failure 'rejected notarization' env PATH="$DEVID_PATH" CLOSER_TEST_NOTARY_STATUS=Invalid \
    bash "$PROJECT/scripts/notarize-release.sh" "$DEVID" --submit --keychain-profile test-profile
[[ ! -e "$DEVID/notarized" ]] || fail 'rejected notarization produced output'
ls "$DEVID"/notary-attempt-*/notary-log.json > /dev/null || fail 'rejection log not retained'
rm -rf "$DEVID"/notary-attempt-*
diff -r "$TEST_ROOT/devid-before" "$DEVID" || fail 'rejected notarization changed the release'
PATH="$DEVID_PATH" bash "$PROJECT/scripts/notarize-release.sh" "$DEVID" --submit --keychain-profile test-profile > "$TEST_ROOT/output" 2>&1 \
    || { cat "$TEST_ROOT/output" >&2; fail 'simulated notarization'; }
FINAL="$DEVID/notarized/Closer-0.1.1-2-arm64-notarized.zip"
(cd "$DEVID/notarized" && shasum -a 256 -c -s Closer-0.1.1-2-arm64-notarized.zip.sha256) || fail 'notarized checksum'
mkdir "$TEST_ROOT/unzipped"; ditto -x -k "$FINAL" "$TEST_ROOT/unzipped"
[[ -f "$TEST_ROOT/unzipped/Closer.app/Contents/CodeResources" ]] || fail 'final zip lacks stapled app'
diff -r "$TEST_ROOT/devid-before/Closer.app" "$DEVID/Closer.app" || fail 'submitted app was modified by stapling'
expect_failure 'renotarize over output' env PATH="$DEVID_PATH" bash "$PROJECT/scripts/notarize-release.sh" "$DEVID" --submit --keychain-profile test-profile
assert_clean
printf 'PASS: release identity guards, real ad-hoc dry run (separate output, allow-list, no entitlements, zip round trip, checksum, plist parity), no-overwrite/lock/symlink defenses, validator rejections, simulated Developer ID flags/failure isolation and simulated notarize/staple/re-zip. Developer ID signing, actool, notarytool, stapler and Gatekeeper were simulated.\n'
