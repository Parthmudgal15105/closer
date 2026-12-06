#!/bin/bash
# Synthetic compiler outputs in a disposable project; no real assets are changed.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_ROOT=$(mktemp -d /tmp/closer-icon-tests.XXXXXX)
trap 'rm -rf "$TEST_ROOT"' EXIT
PROJECT="$TEST_ROOT/project"
mkdir -p "$PROJECT/scripts" "$PROJECT/Assets" "$PROJECT/build/icon-assets" "$TEST_ROOT/bin" "$TEST_ROOT/outside"
cp scripts/build-icon.sh "$PROJECT/scripts/"
printf 'old catalog' > "$PROJECT/build/icon-assets/Assets.car"
printf 'old icon' > "$PROJECT/Assets/Closer.icns"
cp -R "$PROJECT/build/icon-assets" "$TEST_ROOT/expected"
cat > "$TEST_ROOT/bin/xcrun" <<'SH'
#!/bin/bash
set -euo pipefail
while [[ $# -gt 0 ]]; do
    if [[ "$1" == --compile ]]; then shift; OUTPUT="$1"; fi
    shift
done
[[ "${CLOSER_ICON_TEST_FAIL:-0}" != 1 ]] || exit 71
printf 'new catalog' > "$OUTPUT/Assets.car"
[[ "${CLOSER_ICON_TEST_MISSING:-0}" != 1 ]] || exit 0
printf 'new icon' > "$OUTPUT/Closer.icns"
printf '<?xml version="1.0"?><plist version="1.0"><dict/></plist>' > "$OUTPUT/icon-info.plist"
SH
cat > "$TEST_ROOT/bin/mv" <<'SH'
#!/bin/bash
if [[ "${CLOSER_ICON_TEST_INSTALL:-0}" == 1 && "$1" == */.closer-icon.*/output ]]; then exit 72; fi
if [[ "${CLOSER_ICON_TEST_FALLBACK_INSTALL:-0}" == 1 && "${@: -1}" == */Assets/Closer.icns ]]; then exit 74; fi
if [[ "${CLOSER_ICON_TEST_RESTORE:-0}" == 1 && "$1" == */.closer-icon.*/previous ]]; then exit 75; fi
exec /bin/mv "$@"
SH
cat > "$TEST_ROOT/bin/cp" <<'SH'
#!/bin/bash
if [[ "${CLOSER_ICON_TEST_FALLBACK_COPY:-0}" == 1 && "$1" == */Closer.icns ]]; then
    printf 'partial icon' > "${@: -1}"
    exit 73
fi
exec /bin/cp "$@"
SH
chmod +x "$TEST_ROOT/bin/"*
export PATH="$TEST_ROOT/bin:$PATH"
assert_preserved() {
    diff -r "$TEST_ROOT/expected" "$PROJECT/build/icon-assets"
    [[ "$(cat "$PROJECT/Assets/Closer.icns")" == 'old icon' ]]
    [[ -z "$(find "$PROJECT/build" -name '.closer-icon*' -print)" ]]
    [[ -z "$(find "$PROJECT/Assets" -name '.closer-fallback.*' -print)" ]]
}
for failure in CLOSER_ICON_TEST_FAIL CLOSER_ICON_TEST_MISSING CLOSER_ICON_TEST_INSTALL; do
    if env "$failure=1" bash "$PROJECT/scripts/build-icon.sh" > "$TEST_ROOT/log" 2>&1; then
        printf 'FAIL: expected %s to fail\n' "$failure" >&2; exit 1
    fi
    assert_preserved
done
for failure in CLOSER_ICON_TEST_FALLBACK_COPY CLOSER_ICON_TEST_FALLBACK_INSTALL; do
    if env "$failure=1" bash "$PROJECT/scripts/build-icon.sh" --update-fallback > "$TEST_ROOT/log" 2>&1; then
        printf 'FAIL: expected %s to fail\n' "$failure" >&2; exit 1
    fi
    if [[ "$(cat "$PROJECT/Assets/Closer.icns")" != 'old icon' ]]; then
        printf 'FAIL: %s damaged the previous fallback icon\n' "$failure" >&2; exit 1
    fi
    assert_preserved
done
# First compilation has no prior catalog to restore; failure must leave none installed.
mv "$PROJECT/build/icon-assets" "$TEST_ROOT/saved-icons"
if env CLOSER_ICON_TEST_FALLBACK_INSTALL=1 bash "$PROJECT/scripts/build-icon.sh" --update-fallback > "$TEST_ROOT/log" 2>&1; then exit 1; fi
[[ ! -e "$PROJECT/build/icon-assets" && "$(cat "$PROJECT/Assets/Closer.icns")" == 'old icon' ]]
mv "$TEST_ROOT/saved-icons" "$PROJECT/build/icon-assets"
assert_preserved
# If restoration itself fails, the only usable backup must survive for recovery.
if env CLOSER_ICON_TEST_INSTALL=1 CLOSER_ICON_TEST_RESTORE=1 bash "$PROJECT/scripts/build-icon.sh" > "$TEST_ROOT/log" 2>&1; then exit 1; fi
BACKUP=$(find "$PROJECT/build" -path '*/.closer-icon.*/previous' -type d -print)
[[ -n "$BACKUP" && ! -e "$PROJECT/build/icon-assets" && ! -e "$PROJECT/build/.closer-icon.lock" ]]
diff -r "$TEST_ROOT/expected" "$BACKUP"
/usr/bin/grep -q 'Recover previous icons from' "$TEST_ROOT/log"
/bin/mv "$BACKUP" "$PROJECT/build/icon-assets"
rm -rf "${BACKUP%/previous}"
assert_preserved
mkdir "$PROJECT/build/.closer-icon.lock"
if bash "$PROJECT/scripts/build-icon.sh" > "$TEST_ROOT/log" 2>&1; then exit 1; fi
[[ -d "$PROJECT/build/.closer-icon.lock" ]]
rmdir "$PROJECT/build/.closer-icon.lock"
assert_preserved
mv "$PROJECT/build/icon-assets" "$PROJECT/build/old-icons"
ln -s "$TEST_ROOT/outside" "$PROJECT/build/icon-assets"
if bash "$PROJECT/scripts/build-icon.sh" > "$TEST_ROOT/log" 2>&1; then exit 1; fi
[[ -z "$(ls -A "$TEST_ROOT/outside")" && -L "$PROJECT/build/icon-assets" ]]
rm "$PROJECT/build/icon-assets"
mv "$PROJECT/build/old-icons" "$PROJECT/build/icon-assets"
# Old output files may themselves be links: compilation must not follow them.
ln -s "$TEST_ROOT/outside/marker" "$PROJECT/build/icon-assets/Closer.icns"
bash "$PROJECT/scripts/build-icon.sh" > "$TEST_ROOT/log" 2>&1
[[ ! -e "$TEST_ROOT/outside/marker" && ! -L "$PROJECT/build/icon-assets/Closer.icns" ]]
[[ "$(cat "$PROJECT/build/icon-assets/Assets.car")" == 'new catalog' ]]
[[ "$(cat "$PROJECT/Assets/Closer.icns")" == 'old icon' ]]
bash "$PROJECT/scripts/build-icon.sh" --update-fallback > "$TEST_ROOT/log" 2>&1
[[ "$(cat "$PROJECT/Assets/Closer.icns")" == 'new icon' ]]
mv "$PROJECT/Assets/Closer.icns" "$TEST_ROOT/outside/fallback"
ln -s "$TEST_ROOT/outside/fallback" "$PROJECT/Assets/Closer.icns"
if bash "$PROJECT/scripts/build-icon.sh" --update-fallback > "$TEST_ROOT/log" 2>&1; then exit 1; fi
[[ "$(cat "$TEST_ROOT/outside/fallback")" == 'new icon' ]]
mv "$PROJECT/build" "$TEST_ROOT/outside-build"
ln -s "$TEST_ROOT/outside-build" "$PROJECT/build"
if bash "$PROJECT/scripts/build-icon.sh" > "$TEST_ROOT/log" 2>&1; then exit 1; fi
[[ -L "$PROJECT/build" && ! -d "$TEST_ROOT/outside-build/.closer-icon.lock" ]]
printf 'PASS: 13 scenarios covering failed/incomplete compilation, output install, partial fallback copy, fallback install with/without previous output, retained recovery backup, lock/symlink guards and successful updates. Compiler was simulated.\n'
