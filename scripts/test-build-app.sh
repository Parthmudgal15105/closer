#!/bin/bash
# Fault injection against a disposable project; never changes the real app bundle.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_ROOT=$(mktemp -d /tmp/closer-package-tests.XXXXXX)
trap 'rm -rf "$TEST_ROOT"' EXIT
PROJECT="$TEST_ROOT/project"
mkdir -p "$PROJECT/scripts" "$PROJECT/Assets" "$PROJECT/build/Closer.app/Contents/MacOS" "$TEST_ROOT/bin" "$TEST_ROOT/compiled"
cp scripts/build-app.sh "$PROJECT/scripts/build-app.sh"
cp Assets/Closer.icns "$PROJECT/Assets/Closer.icns"
printf 'old executable' > "$PROJECT/build/Closer.app/Contents/MacOS/Closer"
printf 'old plist' > "$PROJECT/build/Closer.app/Contents/Info.plist"
printf 'obsolete resource' > "$PROJECT/build/Closer.app/obsolete.txt"
printf 'unrelated artifact' > "$PROJECT/build/keep.txt"
cp -R "$PROJECT/build/Closer.app" "$TEST_ROOT/expected.app"
printf 'new executable' > "$TEST_ROOT/compiled/Closer"
export CLOSER_TEST_BIN="$TEST_ROOT/compiled"
export CLOSER_TEST_PROJECT="$PROJECT"
cat > "$TEST_ROOT/bin/swift" <<'SH'
#!/bin/bash
if [[ " $* " == *" --show-bin-path "* ]]; then printf '%s\n' "$CLOSER_TEST_BIN"; fi
SH
cat > "$TEST_ROOT/bin/codesign" <<'SH'
#!/bin/bash
set -euo pipefail
APP="${@: -1}"
if [[ "$1" == --verify ]]; then
    [[ "${CLOSER_TEST_FAIL_VERIFY:-0}" != 1 && -f "$APP/test-signature" ]]
else
    [[ "${CLOSER_TEST_FAIL_SIGN:-0}" != 1 ]] || exit 73
    [[ " $* " == *" --options runtime "* ]] || exit 75
    printf 'signed' > "$APP/test-signature"
fi
SH
cat > "$TEST_ROOT/bin/mv" <<'SH'
#!/bin/bash
if [[ "${CLOSER_TEST_FAIL_INSTALL:-0}" == 1 && "$1" == */.closer-package.*/Closer.app && "$2" == "$CLOSER_TEST_PROJECT/build/Closer.app" ]]; then exit 74; fi
exec /bin/mv "$@"
SH
printf '#!/bin/bash\nexit 1\n' > "$TEST_ROOT/bin/xcodebuild"
chmod +x "$TEST_ROOT/bin/"*
export PATH="$TEST_ROOT/bin:$PATH"
assert_preserved() {
    diff -r "$TEST_ROOT/expected.app" "$PROJECT/build/Closer.app"
    [[ "$(cat "$PROJECT/build/keep.txt")" == 'unrelated artifact' ]]
    if find "$PROJECT/build" -name '.closer-package*' | /usr/bin/grep -q .; then
        printf 'FAIL: packaging left staging or lock artifacts\n' >&2; exit 1
    fi
}
expect_failure() {
    if env "$1=1" /bin/bash "$PROJECT/scripts/build-app.sh" > "$TEST_ROOT/output" 2>&1; then
        printf 'FAIL: expected %s failure\n' "$1" >&2; exit 1
    fi
    assert_preserved
}
expect_failure CLOSER_TEST_FAIL_SIGN
expect_failure CLOSER_TEST_FAIL_VERIFY
expect_failure CLOSER_TEST_FAIL_INSTALL
mkdir "$PROJECT/build/.closer-package.lock"
if /bin/bash "$PROJECT/scripts/build-app.sh" > "$TEST_ROOT/output" 2>&1; then
    printf 'FAIL: concurrent packaging lock was ignored\n' >&2; exit 1
fi
rmdir "$PROJECT/build/.closer-package.lock"
assert_preserved
/bin/bash "$PROJECT/scripts/build-app.sh" > "$TEST_ROOT/output" 2>&1
[[ "$(cat "$PROJECT/build/Closer.app/Contents/MacOS/Closer")" == 'new executable' ]]
[[ -f "$PROJECT/build/Closer.app/test-signature" && ! -e "$PROJECT/build/Closer.app/obsolete.txt" ]]
[[ "$(cat "$PROJECT/build/keep.txt")" == 'unrelated artifact' ]]
/bin/rm -rf "$PROJECT/build/Closer.app"
cp -R "$TEST_ROOT/expected.app" "$TEST_ROOT/symlink-expected.app"
ln -s "$TEST_ROOT/expected.app" "$PROJECT/build/Closer.app"
if /bin/bash "$PROJECT/scripts/build-app.sh" > "$TEST_ROOT/output" 2>&1; then
    printf 'FAIL: symlink destination was accepted\n' >&2; exit 1
fi
[[ -L "$PROJECT/build/Closer.app" ]]
diff -r "$TEST_ROOT/symlink-expected.app" "$TEST_ROOT/expected.app"
/bin/rm "$PROJECT/build/Closer.app"
mv "$PROJECT/build" "$TEST_ROOT/outside-build"
ln -s "$TEST_ROOT/outside-build" "$PROJECT/build"
if /bin/bash "$PROJECT/scripts/build-app.sh" > "$TEST_ROOT/output" 2>&1; then
    printf 'FAIL: symlink build directory was accepted\n' >&2; exit 1
fi
[[ -L "$PROJECT/build" && ! -e "$TEST_ROOT/outside-build/Closer.app" ]]
printf 'PASS: signing/verification/install failures preserve previous app; lock, clean replacement, runtime signing and destination/build symlink defenses. Compiler/signing tools were simulated.\n'
