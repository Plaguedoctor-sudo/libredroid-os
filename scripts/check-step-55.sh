#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 55 (enable MAC at boot).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/55"
mkdir -p "$EVIDENCE_DIR"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

{
    printf '# Step 55 check — AppArmor MAC unit enabled at boot\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    echo "--- Check 1: lrd-apparmor.service unit & ordering ---"
    unit="${REPO_ROOT}/os/systemd/system/lrd-apparmor.service"
    [ -f "$unit" ]
    grep -q 'ExecStart=/usr/bin/lrd-apparmor-enforce --enforce-only' "$unit"
    grep -q 'Before=.*lrd-bridge.service' "$unit"
    grep -q 'WantedBy=.*multi-user.target' "$unit"

    echo "--- Check 2: systemd wants symlinks in chroot & rootfs builder ---"
    [ -L "${REPO_ROOT}/os/build/config/includes.chroot/etc/systemd/system/sysinit.target.wants/lrd-apparmor.service" ]
    [ -L "${REPO_ROOT}/os/build/config/includes.chroot/etc/systemd/system/multi-user.target.wants/lrd-apparmor.service" ]
    grep -q 'lrd-apparmor.service' "${REPO_ROOT}/scripts/build-reproducible-rootfs.sh"

    echo "--- Check 3: verify built rootfs contains lrd-apparmor.service & profiles ---"
    FAST_STAGE=1 ROOTFS_SIZE=32M bash "${REPO_ROOT}/scripts/build-reproducible-rootfs.sh" "$TMP/out" >/dev/null 2>&1
    debugfs -R "stat /etc/systemd/system/lrd-apparmor.service" "$TMP/out/libremobile-arm64-generic.img" | grep -q 'Type: regular'
    debugfs -R "stat /etc/systemd/system/multi-user.target.wants/lrd-apparmor.service" "$TMP/out/libremobile-arm64-generic.img" | grep -q 'Type: symlink'
    debugfs -R "ls -l /etc/apparmor.d/libredroid" "$TMP/out/libremobile-arm64-generic.img" | grep -q 'usr.bin.lrd-telephonyd'

    echo ""
    echo "PASS: lrd-apparmor.service is enabled before daemons in rootfs and chroot config."
} | tee "${EVIDENCE_DIR}/check.txt"
