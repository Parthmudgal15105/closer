#!/bin/bash
# Notarization is an external upload to Apple. Without --submit this only validates and prints commands.
set -euo pipefail
cd "$(dirname "$0")/.."
usage() {
    printf 'Usage: %s <release-output-dir> [--submit --keychain-profile PROFILE]\n' "$0" >&2
    exit 2
}
[[ $# -ge 1 ]] || usage
DIR="$1"; shift
SUBMIT=false
PROFILE=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --submit) SUBMIT=true; shift ;;
        --keychain-profile) [[ $# -ge 2 ]] || usage; PROFILE="$2"; shift 2 ;;
        *) usage ;;
    esac
done
if [[ "$SUBMIT" == true && -z "$PROFILE" ]]; then usage; fi
fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }

[[ -d "$DIR" && ! -L "$DIR" ]] || fail "not a real release directory: $DIR"
DIR=$(cd "$DIR" && pwd -P)
MANIFEST="$DIR/RELEASE-MANIFEST.txt"
[[ -f "$MANIFEST" && ! -L "$MANIFEST" ]] || fail 'release manifest missing'
manifest_value() { sed -n "s/^$1=//p" "$MANIFEST" | head -n 1; }
[[ "$(manifest_value mode)" == developer-id ]] || fail 'only Developer ID releases can be notarized; ad-hoc dry runs never are'
ZIP_NAME=$(manifest_value zip)
[[ "$ZIP_NAME" =~ ^Closer-[A-Za-z0-9.-]+\.zip$ ]] || fail 'unexpected zip name in manifest'
(cd "$DIR" && shasum -a 256 -c -s "$ZIP_NAME.sha256") || fail 'zip checksum mismatch'
[[ "$(manifest_value zip_sha256)" == "$(awk '{ print $1 }' "$DIR/$ZIP_NAME.sha256")" ]] || fail 'manifest checksum mismatch'
bash scripts/verify-release.sh "$DIR/Closer.app" --mode developer-id --archs "$(manifest_value archs)"
FINAL_NAME="${ZIP_NAME%.zip}-notarized.zip"

if [[ "$SUBMIT" == false ]]; then
    cat <<EOF
Validated $DIR. Nothing was uploaded.

One-time credential setup (interactive; stores an app-specific password in your Keychain):
  xcrun notarytool store-credentials "<profile>" --apple-id "<apple-id>" --team-id "<team-id>"

After explicit approval to upload, either run:
  scripts/notarize-release.sh "$DIR" --submit --keychain-profile "<profile>"

or the equivalent manual steps (ZIPs cannot be stapled; staple the app, then re-zip):
  xcrun notarytool submit "$DIR/$ZIP_NAME" --keychain-profile "<profile>" --wait
  xcrun notarytool log <submission-id> --keychain-profile "<profile>" notary-log.json
  ditto "$DIR/Closer.app" "$DIR/notarized/Closer.app"
  xcrun stapler staple "$DIR/notarized/Closer.app"
  xcrun stapler validate "$DIR/notarized/Closer.app"
  scripts/verify-release.sh "$DIR/notarized/Closer.app" --mode developer-id --stapled
  ditto -c -k --sequesterRsrc --keepParent "$DIR/notarized/Closer.app" "$DIR/notarized/$FINAL_NAME"
  (cd "$DIR/notarized" && shasum -a 256 "$FINAL_NAME" > "$FINAL_NAME.sha256")
EOF
    exit 0
fi

OUTPUT="$DIR/notarized"
[[ ! -e "$OUTPUT" && ! -L "$OUTPUT" ]] || fail "refusing to overwrite $OUTPUT"
STAGING=$(mktemp -d "$DIR/.closer-notarize.XXXXXX")
ATTEMPT="$DIR/notary-attempt-$(date -u +%Y%m%dT%H%M%SZ)"
finish() {
    local status=$?
    # Keep Apple's submission record and log for every attempt; remove only partial outputs.
    if [[ -n "$STAGING" ]]; then
        mkdir -p "$ATTEMPT"
        for record in submission.json notary-log.json; do
            if [[ -f "$STAGING/$record" ]]; then mv "$STAGING/$record" "$ATTEMPT/"; fi
        done
        rm -rf "$STAGING"
    fi
    exit "$status"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

printf 'Uploading %s to Apple notary service...\n' "$ZIP_NAME"
xcrun notarytool submit "$DIR/$ZIP_NAME" --keychain-profile "$PROFILE" --wait --output-format json > "$STAGING/submission.json" || true
SUBMISSION_ID=$(plutil -extract id raw -o - "$STAGING/submission.json" 2>/dev/null || true)
STATUS=$(plutil -extract status raw -o - "$STAGING/submission.json" 2>/dev/null || true)
if [[ -n "$SUBMISSION_ID" ]]; then
    xcrun notarytool log "$SUBMISSION_ID" --keychain-profile "$PROFILE" "$STAGING/notary-log.json" || true
fi
[[ "$STATUS" == Accepted ]] || fail "notarization status '${STATUS:-unknown}'; inspect $ATTEMPT"

# The submitted app stays untouched; staple a copy and re-zip it for distribution.
ditto "$DIR/Closer.app" "$STAGING/Closer.app"
xcrun stapler staple "$STAGING/Closer.app"
bash scripts/verify-release.sh "$STAGING/Closer.app" --mode developer-id --archs "$(manifest_value archs)" --stapled
ditto -c -k --sequesterRsrc --keepParent "$STAGING/Closer.app" "$STAGING/$FINAL_NAME"
(cd "$STAGING" && shasum -a 256 "$FINAL_NAME" > "$FINAL_NAME.sha256")
printf 'submission_id=%s\nstatus=%s\nzip=%s\nzip_sha256=%s\n' "$SUBMISSION_ID" "$STATUS" "$FINAL_NAME" \
    "$(awk '{ print $1 }' "$STAGING/$FINAL_NAME.sha256")" > "$STAGING/NOTARIZATION.txt"
[[ ! -e "$OUTPUT" && ! -L "$OUTPUT" ]] || fail "refusing to overwrite $OUTPUT"
mkdir "$OUTPUT"
mv "$STAGING/Closer.app" "$STAGING/$FINAL_NAME" "$STAGING/$FINAL_NAME.sha256" "$STAGING/NOTARIZATION.txt" "$OUTPUT/"
printf 'Notarized, stapled and verified: %s/%s\nPublishing remains a separate, explicitly approved step.\n' "$OUTPUT" "$FINAL_NAME"
