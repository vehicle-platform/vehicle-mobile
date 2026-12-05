#!/usr/bin/env bash
# Publishes the newest CI-built, upload-key-signed APK to vehicle-server so the
# in-app updater can offer it (D-153, PROVISIONAL).
#
# Downloads the artifact `vehicle-mobile-apk` of the newest successful main
# run (gh), reads versionCode/versionName with aapt2, refuses any package other
# than dev.kanthaka.app and uploads it as multipart to
#   $VEHICLE_SERVER_URL/app-releases/android
# with the operator token in $VEHICLE_API_TOKEN (never printed). Prints the
# server's record.
#
# Usage: VEHICLE_SERVER_URL=https://... VEHICLE_API_TOKEN=... \
#          tool/publish-apk.sh [release notes]
set -euo pipefail

REPO="vehicle-platform/vehicle-mobile"
ARTIFACT="vehicle-mobile-apk"
PACKAGE="dev.kanthaka.app"
NOTES="${1:-}"

die() { echo "publish-apk: $*" >&2; exit 1; }

command -v gh >/dev/null 2>&1 || die "gh (GitHub CLI) is not installed or not in PATH"
command -v curl >/dev/null 2>&1 || die "curl is not installed"
[ -n "${VEHICLE_SERVER_URL:-}" ] || die "VEHICLE_SERVER_URL is not set"
[ -n "${VEHICLE_API_TOKEN:-}" ] || die "VEHICLE_API_TOKEN is not set (operator token)"
SERVER="${VEHICLE_SERVER_URL%/}"

AAPT2=""
if command -v aapt2 >/dev/null 2>&1; then
  AAPT2="$(command -v aapt2)"
else
  # Newest build-tools version that has aapt2.
  for candidate in $(ls -d "$HOME"/Library/Android/sdk/build-tools/*/aapt2 2>/dev/null | sort -V -r); do
    AAPT2="$candidate"
    break
  done
fi
[ -n "$AAPT2" ] || die "aapt2 not found: install Android SDK build-tools (looked in PATH and ~/Library/Android/sdk/build-tools/*/)"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

RUN_ID="$(gh run list -R "$REPO" --branch main --workflow ci.yml --status success \
  --event push --limit 1 --json databaseId --jq '.[0].databaseId')"
[ -n "$RUN_ID" ] && [ "$RUN_ID" != "null" ] || die "no successful main run of ci.yml found in $REPO"
echo "Using CI run $RUN_ID"

gh run download "$RUN_ID" -R "$REPO" -n "$ARTIFACT" -D "$WORK" \
  || die "could not download artifact $ARTIFACT from run $RUN_ID (expired, or the run was not a signed main push)"
APK="$(find "$WORK" -name '*.apk' -type f | head -n 1)"
[ -n "$APK" ] || die "the artifact holds no .apk"

BADGING="$("$AAPT2" dump badging "$APK")" || die "aapt2 could not read the APK"
BADGE_LINE="$(printf '%s\n' "$BADGING" | grep -m1 '^package:')"
PKG="$(printf '%s' "$BADGE_LINE" | sed -n "s/.*name='\([^']*\)'.*/\1/p")"
CODE="$(printf '%s' "$BADGE_LINE" | sed -n "s/.*versionCode='\([0-9]*\)'.*/\1/p")"
NAME="$(printf '%s' "$BADGE_LINE" | sed -n "s/.*versionName='\([^']*\)'.*/\1/p")"
[ "$PKG" = "$PACKAGE" ] || die "refusing: the APK package is '$PKG', expected '$PACKAGE'"
[ -n "$CODE" ] && [ -n "$NAME" ] || die "could not read versionCode/versionName from the APK"
echo "Publishing $PKG $NAME (versionCode $CODE), $(wc -c < "$APK" | tr -d ' ') bytes"

# The token goes through a curl config on stdin, so it never appears in the
# process list or in this script's output.
printf 'header = "Authorization: Bearer %s"\n' "$VEHICLE_API_TOKEN" | \
  curl --fail --silent --show-error -K - \
    --form-string "version_code=$CODE" \
    --form-string "version_name=$NAME" \
    --form-string "notes=$NOTES" \
    -F "apk=@$APK" \
    "$SERVER/app-releases/android"
echo
