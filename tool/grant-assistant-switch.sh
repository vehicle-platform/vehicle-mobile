#!/usr/bin/env bash
# One-time setup for the automatic default-assistant switch (D-148 amendment).
#
# Grants android.permission.WRITE_SECURE_SETTINGS to the app over adb, so the
# app can name itself as the phone's assistant while the bike is live and give
# the previous assistant back afterwards. A normal app cannot get this
# permission any other way. The script only grants and verifies; it never
# changes any setting itself.
#
# Usage: tool/grant-assistant-switch.sh [package]   (default: dev.kanthaka.app)
set -euo pipefail

PACKAGE="${1:-dev.kanthaka.app}"
PERMISSION="android.permission.WRITE_SECURE_SETTINGS"

ADB=""
if command -v adb >/dev/null 2>&1; then
  ADB="$(command -v adb)"
elif [ -x "$HOME/Library/Android/sdk/platform-tools/adb" ]; then
  ADB="$HOME/Library/Android/sdk/platform-tools/adb"
else
  echo "error: adb not found. Install the Android platform-tools or add adb to PATH." >&2
  exit 1
fi

# Exactly one device in the "device" state.
devices="$("$ADB" devices | awk 'NR > 1 && $2 == "device" { print $1 }')"
count="$(printf '%s\n' "$devices" | grep -c . || true)"
if [ "$count" -eq 0 ]; then
  echo "error: no device found. Connect the phone, enable USB debugging and accept the prompt." >&2
  exit 1
elif [ "$count" -gt 1 ]; then
  echo "error: $count devices connected; connect exactly one." >&2
  exit 1
fi
echo "device: $devices"

if ! "$ADB" shell pm list packages "$PACKAGE" | grep -qx "package:$PACKAGE"; then
  echo "error: package $PACKAGE is not installed on the device. Install the app first," >&2
  echo "       or pass the package name as the first argument." >&2
  exit 1
fi

if ! out="$("$ADB" shell pm grant "$PACKAGE" "$PERMISSION" 2>&1)"; then
  echo "$out" >&2
  grant_failed=1
else
  grant_failed=0
  if printf '%s' "$out" | grep -q "SecurityException"; then
    echo "$out" >&2
    grant_failed=1
  fi
fi

if [ "$grant_failed" -eq 1 ]; then
  cat >&2 <<'HINT'

The grant was refused. On Xiaomi / HyperOS / MIUI phones turn on
Settings -> Additional settings -> Developer options ->
"USB debugging (Security settings)" first. That switch needs a SIM card
inserted and a signed-in Mi account on some builds. Then run this script again.
HINT
  exit 1
fi

if "$ADB" shell dumpsys package "$PACKAGE" | grep -q "$PERMISSION: granted=true"; then
  echo "ok: $PERMISSION granted to $PACKAGE"
else
  echo "error: the grant ran but dumpsys does not show '$PERMISSION: granted=true'." >&2
  exit 1
fi
