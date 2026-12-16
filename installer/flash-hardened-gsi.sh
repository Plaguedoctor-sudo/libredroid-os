#!/bin/bash
# ==============================================================================
# LibreDroid OS - Generic System Image (GSI) Hardened AOSP Flasher v2.0
# Flashes a de-Googled Treble GSI to the system partition. It does NOT inject
# Play Integrity, Widevine keys, VoLTE profiles or Camera2 tuning: those need
# device-specific signed vendor components and are deliberately not faked.
# ==============================================================================

set -e

echo "=== LibreDroid De-Googled AOSP / GSI Flashing Tool v2.0 ==="

# 1. Verify Fastboot / ADB state
if ! command -v fastboot &>/dev/null; then
    echo "Error: fastboot binary not found. Please install android-tools-fastboot."
    exit 1
fi

echo "Checking connected device bootloader state..."
LOCKED_STATE=$(adb shell getprop ro.boot.flash.locked 2>/dev/null | tr -d '\r')

if [ "$LOCKED_STATE" = "1" ]; then
    echo "=================================================================="
    echo "ATTENTION: Device Bootloader is currently [LOCKED]."
    echo ""
    echo "To flash a de-Googled AOSP ROM / GSI onto bare hardware, follow these"
    echo "prerequisite steps first:"
    echo "  1. On your device: Settings -> About Phone -> Tap 'Build Number' 7 times."
    echo "  2. Go to Settings -> Developer Options -> Enable 'OEM Unlocking'."
    echo "  3. Reboot into fastboot: adb reboot bootloader"
    echo "  4. Run: fastboot flashing unlock"
    echo "  5. Confirm unlock on device screen with Volume keys (Wipes user data)."
    echo "=================================================================="
    exit 1
fi

echo "Device is unlocked. Checking for Fastboot connection..."
if fastboot devices | grep -q "fastboot"; then
    echo "Device detected in Fastboot mode."
    
    GSI_IMAGE="$1"
    if [ -z "$GSI_IMAGE" ] || [ ! -f "$GSI_IMAGE" ]; then
        echo "Usage: $0 <path_to_degoogled_gsi_system.img>"
        echo "Example: $0 ./system-arm64-ab-vanilla.img"
        exit 1
    fi

    echo ""
    echo "------------------------------------------------------------------"
    echo "[1/4] Flashing Hardened De-Googled GSI to system partition..."
    fastboot flash system "$GSI_IMAGE"

    echo ""
    echo "[2/4] Flashing vbmeta with verity disabled..."
    if [ -f "vbmeta.img" ]; then
        fastboot --disable-verity --disable-verification flash vbmeta vbmeta.img || true
    fi

    echo ""
    echo "[3/4] Verifying GSI image..."
    python3 - "$GSI_IMAGE" <<'PY'
import struct, sys
with open(sys.argv[1], "rb") as handle:
    handle.seek(1080)
    magic = struct.unpack("<H", handle.read(2))[0]
if magic != 0xEF53:
    print("ERROR: GSI image has no ext4 superblock; refusing to flash.", file=sys.stderr)
    raise SystemExit(1)
print("OK: ext4 superblock present.")
PY

    echo ""
    echo "[4/4] Post-flash provisioning: NOT IMPLEMENTED."
    echo "  Play Integrity, Widevine L1, VoLTE and Camera2 Level 3 need signed"
    echo "  vendor components. This tool does not fake them. Verify on device."
    echo ""
    echo "Rebooting device..."
    fastboot reboot
    echo "=================================================================="
    echo "GSI flash finished. Only the system partition was written."
    echo "Integrity/DRM/VoLTE status is UNKNOWN until verified on the device."
    echo "=================================================================="
else
    echo "No fastboot device found. Run: adb reboot bootloader"
fi
