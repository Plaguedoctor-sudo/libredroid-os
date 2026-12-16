#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 61 (signed OTA payloads).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/61"
mkdir -p "$EVIDENCE_DIR"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/store/updates" "$TMP/keys" "$TMP/var/lib/lrd"
openssl genrsa -out "$TMP/keys/ota.key" 2048 2>/dev/null
openssl rsa -in "$TMP/keys/ota.key" -pubout -out "$TMP/keys/ota.pub.pem" 2>/dev/null
openssl genrsa -out "$TMP/keys/attacker.key" 2048 2>/dev/null

export LRD_STORE="$TMP/store"
export LRD_VERITY_KEY="$TMP/keys/ota.pub.pem"
export LRD_PERMIT_NONROOT=1
export LRD_NO_REBOOT=1
export LRD_SLOT="_a"
export LRD_VAR_LIB_DIR="$TMP/var/lib/lrd"
export LRD_ROLLBACK_STORE="$TMP/var/lib/lrd/rollback_counter"
export LRD_BOOTCOUNT_BIN="$REPO_ROOT/os/boot/lrd-bootcount"
export LRD_MISC="$TMP/misc.bin"

{
    printf '# Step 61 check — OTA client verifies detached signatures and rejects attacker-signed payloads\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    cat > "$TMP/store/updates/lrd-update_1.2.0.json" <<'EOF'
{"version":"1.2.0","buildId":"libredroid-1.2.0","rollbackIndex":2}
EOF
    printf 'valid-rootfs' > "$TMP/store/updates/lrd-rootfs_1.2.0.raw"
    printf 'valid-boot' > "$TMP/store/updates/lrd-boot_1.2.0.img"
    (cd "$TMP/store/updates" && sha256sum lrd-rootfs_1.2.0.raw > lrd-rootfs_1.2.0.raw.sha256 && sha256sum lrd-boot_1.2.0.img > lrd-boot_1.2.0.img.sha256)

    echo "--- Test 1: unsigned OTA manifest/payload rejected ---"
    set +e
    out1=$(bash "${REPO_ROOT}/os/update/lrd-update" check 2>&1)
    rc1=$?
    set -e
    echo "unsigned rc=$rc1 ($out1)"
    [ "$rc1" -ne 0 ]

    echo "--- Test 2: attacker-signed OTA manifest rejected ---"
    openssl dgst -sha256 -sign "$TMP/keys/attacker.key" -out "$TMP/store/updates/lrd-update_1.2.0.json.sig" "$TMP/store/updates/lrd-update_1.2.0.json"
    set +e
    out2=$(bash "${REPO_ROOT}/os/update/lrd-update" check 2>&1)
    rc2=$?
    set -e
    echo "attacker-manifest rc=$rc2 ($out2)"
    [ "$rc2" -ne 0 ]

    echo "--- Test 3: validly signed manifest + attacker-signed rootfs payload rejected before staging ---"
    openssl dgst -sha256 -sign "$TMP/keys/ota.key" -out "$TMP/store/updates/lrd-update_1.2.0.json.sig" "$TMP/store/updates/lrd-update_1.2.0.json"
    openssl dgst -sha256 -sign "$TMP/keys/attacker.key" -out "$TMP/store/updates/lrd-rootfs_1.2.0.raw.sig" "$TMP/store/updates/lrd-rootfs_1.2.0.raw"
    openssl dgst -sha256 -sign "$TMP/keys/ota.key" -out "$TMP/store/updates/lrd-boot_1.2.0.img.sig" "$TMP/store/updates/lrd-boot_1.2.0.img"
    set +e
    out3=$(bash "${REPO_ROOT}/os/update/lrd-update" download 2>&1)
    rc3=$?
    set -e
    echo "attacker-payload rc=$rc3 ($out3)"
    [ "$rc3" -ne 0 ]
    [ ! -f "$TMP/store/lrd-rootfs_b.raw" ]

    echo "--- Test 4: fully signed OTA accepted and staged to slot b ---"
    openssl dgst -sha256 -sign "$TMP/keys/ota.key" -out "$TMP/store/updates/lrd-rootfs_1.2.0.raw.sig" "$TMP/store/updates/lrd-rootfs_1.2.0.raw"
    bash "${REPO_ROOT}/os/update/lrd-update" download
    bash "${REPO_ROOT}/os/update/lrd-update" stage
    [ -f "$TMP/store/lrd-rootfs_b.raw" ]
    [ "$(cat "$TMP/store/lrd-version_b")" = "1.2.0" ]

    echo ""
    echo "PASS: unsigned and attacker-signed OTAs rejected; validly signed OTA accepted and staged."
} | tee "${EVIDENCE_DIR}/check.txt"
