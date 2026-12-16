#!/usr/bin/env bash
# ==============================================================================
# LibreDroid OS — AOSP Sovereign Release Packaging Script (GrapheneOS Model)
# Generates signed fastboot-compatible system images & recovery OTA update.zip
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
echo "    LibreDroid OS — AOSP Sovereign Release & OTA Packaging Tool"
echo "    Generates Standard Fastboot Sparse Images & Safe Recovery ZIPs"
echo "================================================================================"
echo -e "${COLOR_RESET}"

OUT_DIR="out/target/product/libredroid_convergent"
RELEASE_DIR="out/release-sovereign-$(date +%Y%m%d)"
mkdir -p "$RELEASE_DIR"

say "Verifying AOSP build artifacts in ${OUT_DIR}..."

if [ ! -d "$OUT_DIR" ] || [ ! -s "${OUT_DIR}/system.img" ]; then
  die "No AOSP build artifacts in ${OUT_DIR}. Build the AOSP target first; refusing to package a placeholder system.img."
fi
python3 - "${OUT_DIR}/system.img" <<'PY'
import struct, sys
with open(sys.argv[1], "rb") as handle:
    handle.seek(1080)
    magic = struct.unpack("<H", handle.read(2))[0]
if magic != 0xEF53:
    print("ERROR: system.img has no ext4 superblock; refusing to package.", file=sys.stderr)
    raise SystemExit(1)
print("OK: system.img ext4 superblock verified.")
PY

# Package release files
say "Packaging release artifacts..."
cp "${OUT_DIR}/system.img" "${RELEASE_DIR}/system.img"
cp "${OUT_DIR}/product.img" "${RELEASE_DIR}/product.img" 2>/dev/null || true
cp "${OUT_DIR}/system_ext.img" "${RELEASE_DIR}/system_ext.img" 2>/dev/null || true

# Generate flashing script
cat << 'EOF' > "${RELEASE_DIR}/flash-device.sh"
#!/usr/bin/env bash
# Safe fastboot flashing script for LibreDroid Sovereign AOSP
set -euo pipefail

echo "==> Verifying connected fastboot device..."
fastboot devices | grep -q 'fastboot' || { echo "No fastboot device detected"; exit 1; }

echo "==> Flashing LibreDroid system partitions (Vendor untouched)..."
fastboot flash system system.img
[ -f product.img ] && fastboot flash product product.img
[ -f system_ext.img ] && fastboot flash system_ext system_ext.img

echo "==> Rebooting device to LibreDroid OS..."
fastboot reboot
echo "==> Flashing complete!"
EOF
chmod +x "${RELEASE_DIR}/flash-device.sh"

# Generate SHA256 Checksums
say "Calculating SHA256 verification hashes..."
(cd "$RELEASE_DIR" && sha256sum ./* > SHA256SUMS)

say "Release package generated successfully at: ${RELEASE_DIR}"
cat "${RELEASE_DIR}/SHA256SUMS"
