#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 58 (cgroup limits at boot).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/58"
mkdir -p "$EVIDENCE_DIR"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

{
    printf '# Step 58 check — cgroup v2 slice and daemon MemoryMax/TasksMax limits at boot\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    echo "--- Check 1: lrd-cgroup-enforce generates slice and per-daemon drop-ins ---"
    LRD_SYSTEMD_DIR="$TMP/systemd" bash "${REPO_ROOT}/os/security/harden/lrd-cgroup-enforce.sh" --write-only
    for f in \
        "$TMP/systemd/lrd.slice.d/50-lrd-resource-limits.conf" \
        "$TMP/systemd/lrd-domains.slice.d/50-lrd-resource-limits.conf" \
        "$TMP/systemd/lrd-bridge.service.d/50-cgroup-limits.conf" \
        "$TMP/systemd/lrdd.service.d/50-cgroup-limits.conf" \
        "$TMP/systemd/lrd-egress.service.d/50-cgroup-limits.conf" \
        "$TMP/systemd/lrd-telephony.service.d/50-cgroup-limits.conf" \
        "$TMP/systemd/lrd-sensors.service.d/50-cgroup-limits.conf" \
        "$TMP/systemd/lrd-power.service.d/50-cgroup-limits.conf"; do
        [ -f "$f" ]
        grep -q '^MemoryMax=' "$f"
        grep -q '^TasksMax=' "$f"
        echo "OK: $(basename "$(dirname "$f")")/$(basename "$f")"
    done

    echo "--- Check 2: lrd-cgroup.service enabled at boot in chroot & built rootfs ---"
    [ -L "${REPO_ROOT}/os/build/config/includes.chroot/etc/systemd/system/multi-user.target.wants/lrd-cgroup.service" ]
    FAST_STAGE=1 ROOTFS_SIZE=32M bash "${REPO_ROOT}/scripts/build-reproducible-rootfs.sh" "$TMP/out" >/dev/null 2>&1
    debugfs -R "stat /etc/systemd/system/lrd-cgroup.service" "$TMP/out/libremobile-arm64-generic.img" | grep -q 'Type: regular'
    debugfs -R "stat /etc/systemd/system/multi-user.target.wants/lrd-cgroup.service" "$TMP/out/libremobile-arm64-generic.img" | grep -q 'Type: symlink'
    debugfs -R "cat /etc/systemd/system/lrd-bridge.service.d/50-cgroup-limits.conf" "$TMP/out/libremobile-arm64-generic.img" | grep -q 'MemoryMax='

    echo ""
    echo "PASS: cgroup v2 slices, daemon limits, and lrd-cgroup.service boot activation verified."
} | tee "${EVIDENCE_DIR}/check.txt"
