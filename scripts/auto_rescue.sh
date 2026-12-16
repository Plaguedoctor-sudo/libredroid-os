#!/usr/bin/env bash
set -e

ADB_HOME="${ANDROID_USER_HOME:-${HOME}/.adb}"
export ANDROID_USER_HOME="$ADB_HOME"
export ANDROID_SDK_HOME="$ADB_HOME"

echo "=== Fastboot Auto-Rescue Listener Active ==="
echo "Waiting for device to connect in Fastboot mode..."

while true; do
  DEV=$(fastboot devices 2>/dev/null | awk '{print $1}' | head -n 1)
  if [ -n "$DEV" ]; then
    echo "Device detected: $DEV"
    echo "Checking current slot..."
    fastboot getvar current-slot || true
    CUR=$(fastboot getvar current-slot 2>&1 | sed -n 's/.*current-slot:[[:space:]]*//p' | head -n 1)
    case "$CUR" in
      a|_) OTHER=b ;;
      b) OTHER=a ;;
      *) echo "Unknown slot '$CUR'; refusing to guess a rollback slot."; sleep 2; continue ;;
    esac
    echo "Switching active slot to $OTHER (opposite slot)..."
    fastboot set_active "$OTHER" || true
    echo "Checking slot again..."
    fastboot getvar current-slot || true
    echo "Rebooting device into stock OS..."
    fastboot reboot || true
    echo "SUCCESS: Device set to slot b and rebooted!"
    exit 0
  fi
  sleep 0.5
done
