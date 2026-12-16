#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 66 (signed recovery path).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/66"
mkdir -p "$EVIDENCE_DIR"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/store/snapshots" "$TMP/keys" "$TMP/ov"
openssl genrsa -out "$TMP/keys/rec.key" 2048 2>/dev/null
openssl rsa -in "$TMP/keys/rec.key" -pubout -out "$TMP/keys/rec.pub.pem" 2>/dev/null
openssl genrsa -out "$TMP/keys/attacker.key" 2048 2>/dev/null

mkdir -p "$TMP/snap_src/etc"
printf 'recovery-data\n' > "$TMP/snap_src/etc/marker"
tar -czf "$TMP/store/snapshots/snap-1.tar.gz" -C "$TMP/snap_src" .

{
    printf '# Step 66 check — recovery refuses unsigned or untrusted restore images\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    echo "--- Test 1: unsigned restore archive refused ---"
    set +e
    out1=$(LRD_STORE="$TMP/store" LRD_RECOVERY_PUBKEY="$TMP/keys/rec.pub.pem" \
        /bin/busybox sh "${REPO_ROOT}/os/initramfs/lrd-recovery.sh" --verify-only "$TMP/store/snapshots/snap-1.tar.gz" 2>&1)
    rc1=$?
    set -e
    echo "unsigned rc=$rc1 ($out1)"
    [ "$rc1" -ne 0 ]

    echo "--- Test 2: attacker-signed restore archive refused ---"
    openssl dgst -sha256 -sign "$TMP/keys/attacker.key" -out "$TMP/store/snapshots/snap-1.tar.gz.sig" "$TMP/store/snapshots/snap-1.tar.gz"
    set +e
    out2=$(LRD_STORE="$TMP/store" LRD_RECOVERY_PUBKEY="$TMP/keys/rec.pub.pem" \
        /bin/busybox sh "${REPO_ROOT}/os/initramfs/lrd-recovery.sh" --verify-only "$TMP/store/snapshots/snap-1.tar.gz" 2>&1)
    rc2=$?
    set -e
    echo "attacker-signed rc=$rc2 ($out2)"
    [ "$rc2" -ne 0 ]

    echo "--- Test 3: trailing garbage in signature refused ---"
    openssl dgst -sha256 -sign "$TMP/keys/rec.key" -out "$TMP/store/snapshots/snap-1.tar.gz.sig" "$TMP/store/snapshots/snap-1.tar.gz"
    printf 'EXTRA' >> "$TMP/store/snapshots/snap-1.tar.gz.sig"
    set +e
    out3=$(LRD_STORE="$TMP/store" LRD_RECOVERY_PUBKEY="$TMP/keys/rec.pub.pem" \
        /bin/busybox sh "${REPO_ROOT}/os/initramfs/lrd-recovery.sh" --verify-only "$TMP/store/snapshots/snap-1.tar.gz" 2>&1)
    rc3=$?
    set -e
    echo "trailing-garbage rc=$rc3 ($out3)"
    [ "$rc3" -ne 0 ]

    echo "--- Test 4: validly signed restore archive accepted ---"
    openssl dgst -sha256 -sign "$TMP/keys/rec.key" -out "$TMP/store/snapshots/snap-1.tar.gz.sig" "$TMP/store/snapshots/snap-1.tar.gz"
    LRD_STORE="$TMP/store" LRD_RECOVERY_PUBKEY="$TMP/keys/rec.pub.pem" \
        /bin/busybox sh "${REPO_ROOT}/os/initramfs/lrd-recovery.sh" --verify-only "$TMP/store/snapshots/snap-1.tar.gz"
    echo "validly signed restore image verified OK"

    echo "--- Test 5: initramfs builder installs pinned recovery keys ---"
    grep -q 'release.pub' "${REPO_ROOT}/os/initramfs/build-initramfs"
    grep -q 'verity.pub.pem' "${REPO_ROOT}/os/initramfs/build-initramfs"

    echo ""
    echo "PASS: signed recovery path refuses unsigned/tampered restore images and accepts pinned signatures."
} | tee "${EVIDENCE_DIR}/check.txt"
