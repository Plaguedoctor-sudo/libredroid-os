#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 42 (signed per-slot verity metadata + initramfs key).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/42"
mkdir -p "$EVIDENCE_DIR"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

{
    printf '# Step 42 check — signed per-slot verity metadata + public key in initramfs\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    echo "--- Test 1: dedicated verity keypair published ---"
    [ -f "${REPO_ROOT}/keys/verity.pub.pem" ]
    [ -f "${REPO_ROOT}/keys/private/verity.key.pem" ]
    echo "verity fingerprint: $(cat "${REPO_ROOT}/keys/verity.fingerprint")"

    echo "--- Test 2: initramfs builder embeds verity.pub.pem and strict verity.conf ---"
    OUT="$TMP/initramfs-out" bash "${REPO_ROOT}/os/initramfs/build-initramfs" > "$TMP/initramfs.log" 2>&1
    tail -n 3 "$TMP/initramfs.log"
    gzip -dc "$TMP/initramfs.cpio.gz" | cpio -t 2>/dev/null | grep -E 'etc/lrd/keys/verity\.pub\.pem|etc/lrd/verity\.conf|sbin/verity-open\.sh'
    cmp -s "${REPO_ROOT}/keys/verity.pub.pem" "$TMP/initramfs-out/etc/lrd/keys/verity.pub.pem"
    grep -q '^policy=strict$' "$TMP/initramfs-out/etc/lrd/verity.conf"

    echo "--- Test 3: package release emits signed per-slot lrd-verity_{a,b}.json and veritysetup verify passes ---"
    FAST_STAGE=1 ROOTFS_SIZE=32M bash "${REPO_ROOT}/scripts/package-libremobile-release.sh" "$TMP/dist" > "$TMP/pkg.log" 2>&1
    mkdir -p "$TMP/bundle"
    tar -xf "$TMP/dist/libremobile-1.0-rc-OP5DA6L1.tar.xz" -C "$TMP/bundle"
    ls -la "$TMP/bundle/OP5DA6L1/verity/"
    [ -f "$TMP/bundle/OP5DA6L1/verity.pub.pem" ]
    for slot in a b; do
        meta="$TMP/bundle/OP5DA6L1/verity/lrd-verity_${slot}.json"
        openssl dgst -sha256 -verify "$TMP/bundle/OP5DA6L1/verity.pub.pem" -signature "${meta}.sig" "$meta"
        LRD_STORE="$TMP/bundle/OP5DA6L1" LRD_VERITY_KEYS="$TMP/bundle/OP5DA6L1" LRD_VERITY_META="$meta" \
            bash "${REPO_ROOT}/os/verity/lrd-verity" verify "$slot"
    done

    echo "--- Test 4: bad signature causes verity-open.sh to refuse boot (rc=2) ---"
    printf 'TAMPERED' >> "$TMP/bundle/OP5DA6L1/verity/lrd-verity_a.json.sig"
    printf 'console=ttyS0 androidboot.slot_suffix=_a\n' > "$TMP/cmdline"
    mkdir -p "$TMP/run" "$TMP/mapper"
    set +e
    bad_out=$(LRD_CMDLINE="$TMP/cmdline" LRD_VERITY_CONF="$TMP/initramfs-out/etc/lrd/verity.conf" \
        LRD_STORE="$TMP/bundle/OP5DA6L1" LRD_VERITY_KEYS="$TMP/initramfs-out/etc/lrd/keys/verity.pub.pem" \
        LRD_VERITY_FLAG="$TMP/run/verity.json" LRD_MAPPER_DIR="$TMP/mapper" \
        /bin/busybox sh -c ". '${REPO_ROOT}/os/verity/initramfs/verity-open.sh'; crypt_then_verity_open '$TMP/bundle/OP5DA6L1/rootfs.img' a" 2>&1)
    bad_rc=$?
    set -e
    echo "tampered signature rc=$bad_rc"
    echo "$bad_out"
    [ "$bad_rc" -eq 2 ]
    echo "$bad_out" | grep -q "SIGNATURE INVALID"

    echo ""
    echo "PASS: signed per-slot metadata verifies with veritysetup; initramfs embeds key; bad signature fails boot."
} | tee "${EVIDENCE_DIR}/check.txt"
