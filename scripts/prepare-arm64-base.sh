#!/usr/bin/env bash
# prepare-arm64-base.sh — build the pinned ARM64 Debian userspace input.
# PRODUCTION_TODO step 14. Uses only signed snapshot artifacts.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${1:-${REPO_ROOT}/build/arm64-base}"
MIRROR="http://snapshot.debian.org/archive/debian/20231201T000000Z/"
KEYRING="${LRD_KEYRING:-/usr/share/keyrings/debian-archive-bookworm-automatic.gpg}"
MMDEBSTRAP="${LRD_MMDEBSTRAP:-mmdebstrap}"
INCLUDE="${LRD_INCLUDE:-base-files,base-passwd,coreutils,util-linux,findutils,grep,sed,gawk,gzip,xz-utils,tar,dash,bash,python3-minimal,systemd,systemd-sysv,udev,dbus,nftables,unbound,wireguard-tools,iproute2,e2fsprogs,kmod,sudo,openssh-server,ca-certificates,procps,iputils-ping,nano,usbutils,rfkill,wpasupplicant}"

command -v "$MMDEBSTRAP" >/dev/null 2>&1 || { echo "mmdebstrap not found: $MMDEBSTRAP" >&2; exit 1; }
[ -r "$KEYRING" ] || { echo "Debian bookworm keyring not found: $KEYRING" >&2; exit 1; }

rm -rf "$OUT_DIR"
[ -d "$(dirname "$OUT_DIR")" ] || mkdir -p "$(dirname "$OUT_DIR")"
"$MMDEBSTRAP" \
    --mode=chrootless \
    --arch=arm64 \
    --variant=extract \
    --keyring "$KEYRING" \
    --aptopt='Acquire::Check-Valid-Until "false";' \
    --aptopt='Acquire::Retries "3";' \
    --include="$INCLUDE" \
    bookworm "$OUT_DIR" "$MIRROR"

[ -f "$OUT_DIR/bin/dash" ] || { echo "mmdebstrap produced no shell in $OUT_DIR" >&2; exit 1; }
[ -f "$OUT_DIR/lib/systemd/systemd" ] || { echo "mmdebstrap produced no systemd in $OUT_DIR" >&2; exit 1; }
echo "ARM64 base prepared at $OUT_DIR"
