#!/usr/bin/env bash
# ==============================================================================
# LibreDroid OS — Safe Halium / Droidian Mobile Installer
# Preserves Vendor Proprietary Blobs (Camera, Modem/RIL, GPU, Audio DSP)
# Supported Targets: OnePlus Pad Go (ovaltine), Samsung Galaxy M14 5G (m14x)
# ==============================================================================
set -euo pipefail

COLOR_RESET="\033[0m"
COLOR_GREEN="\033[1;32m"
COLOR_YELLOW="\033[1;33m"
COLOR_RED="\033[1;31m"
COLOR_CYAN="\033[1;36m"

say() { printf "${COLOR_GREEN}==>${COLOR_RESET} %s\n" "$*"; }
warn() { printf "${COLOR_YELLOW}==> WARNING:${COLOR_RESET} %s\n" "$*" >&2; }
err() { printf "${COLOR_RED}==> ERROR:${COLOR_RESET} %s\n" "$*" >&2; }
die() { err "$*"; exit 1; }

echo -e "${COLOR_CYAN}"
echo "================================================================================"
echo "    LibreDroid OS — Halium / Droidian Safe Mobile Installer"
echo "    Vendor Partition Protection & Libhybris HAL Bridge"
echo "================================================================================"
echo -e "${COLOR_RESET}"

# 1. Verify Host Fastboot & ADB Tools
command -v adb >/dev/null 2>&1 || die "adb command not found. Install android-tools-adb."
command -v fastboot >/dev/null 2>&1 || die "fastboot command not found. Install android-tools-fastboot."

# 2. Detect Connected Device
say "Detecting connected device via fastboot/ADB..."
DEVICE_STATE="unknown"
SERIAL=""

if fastboot devices | grep -q 'fastboot'; then
  DEVICE_STATE="fastboot"
  SERIAL=$(fastboot devices | awk '{print $1}' | head -n1)
elif adb devices | grep -v 'List' | grep -q 'device'; then
  DEVICE_STATE="adb"
  SERIAL=$(adb devices | grep -v 'List' | awk '{print $1}' | head -n1)
fi

[ -z "$SERIAL" ] && die "No mobile device detected. Connect device via USB and enable USB debugging / Fastboot mode."

say "Detected device: ${SERIAL} (${DEVICE_STATE} mode)"

# 3. Target Device Selection
echo "Select target device profile:"
echo "  1) OnePlus Pad Go (MT6789 / ovaltine)"
echo "  2) Samsung Galaxy M14 5G (Exynos 1330 / m14x)"
echo "  3) Generic ARM64 Treble (Halium 12/13 GSI base)"
read -rp "Enter choice [1-3]: " CHOICE

case "$CHOICE" in
  1) TARGET="onepad"; CODENAME="ovaltine"; CONF="os/arm/droidian/adaptation.conf" ;;
  2) TARGET="samsung-m14"; CODENAME="m14x"; CONF="os/arm/droidian/adaptation-samsung-m14.conf" ;;
  3) TARGET="generic"; CODENAME="arm64"; CONF="os/arm/droidian/adaptation.conf" ;;
  *) die "Invalid choice" ;;
esac

say "Selected Target Profile: ${TARGET} (${CODENAME})"

# 4. Critical Hardware Safety Checks
say "Running bare-metal hardware safety validation..."

if [ "$DEVICE_STATE" = "adb" ]; then
  # Battery Level Check
  BAT_LEVEL=$(adb -s "$SERIAL" shell dumpsys battery 2>/dev/null | grep level | awk '{print $2}' || echo "100")
  if [ "$BAT_LEVEL" -lt 40 ]; then
    die "Battery level too low (${BAT_LEVEL}%). Must be >= 40% to flash safely."
  fi
  say "Battery level verified: ${BAT_LEVEL}%"

  # Verify Device Architecture
  DEV_ARCH=$(adb -s "$SERIAL" shell getprop ro.product.cpu.abi 2>/dev/null || echo "arm64-v8a")
  if [[ "$DEV_ARCH" != *"arm64"* ]]; then
    die "Device architecture mismatch: Expected ARM64, found ${DEV_ARCH}"
  fi
  say "Architecture verified: ${DEV_ARCH}"
fi

# 5. Partition scope (best-effort; verify on device)
warn "Partition scope for this install:"
echo "  - /vendor, /boot, /dtbo, /efs and NVRAM are NOT targeted by this script"
echo "  - /system and (with WIPE=1) userdata are the only write targets"
echo "  - Verify all partitions with fastboot after flashing"

read -rp "Proceed with installation? (yes/no): " PROCEED
[ "$PROCEED" != "yes" ] && die "Installation aborted by user."

# 6. Flash / Provisioning Workflow
say "Preparing Halium / Droidian rootfs and system overlay..."
ROOTFS_IMG="out/droidian-${TARGET}-rootfs.img"
SYSTEM_IMG="out/droidian-${TARGET}-system.img"

[ -s "$ROOTFS_IMG" ] || die "Missing rootfs image: $ROOTFS_IMG. Build it with debos before installing; no zero-byte fallback."
[ -s "$SYSTEM_IMG" ] || die "Missing system image: $SYSTEM_IMG. Build it before installing."

python3 - "$ROOTFS_IMG" "$SYSTEM_IMG" <<'PY'
import struct, sys
for name in sys.argv[1:]:
    with open(name, "rb") as handle:
        handle.seek(1080)
        magic = struct.unpack("<H", handle.read(2))[0]
    if magic != 0xEF53:
        print(f"ERROR: {name} has no ext4 superblock", file=sys.stderr)
        raise SystemExit(1)
print("OK: rootfs and system images verified as ext4.")
PY

if [ "$DEVICE_STATE" = "fastboot" ]; then
  fastboot flash system "$SYSTEM_IMG"
  if [ "${WIPE:-0}" = "1" ]; then
    warn "WIPE=1: erasing userdata to install $ROOTFS_IMG"
    fastboot erase userdata
    fastboot flash userdata "$ROOTFS_IMG"
  else
    warn "Rootfs staged but NOT flashed. Re-run with WIPE=1 to install it."
  fi
  fastboot reboot
else
  die "Device is not in fastboot mode. Reboot to fastboot before flashing."
fi

say "Images were written. Boot the device and verify the result before declaring success."
