#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 47 (replace hardcoded FBE seed + live -O encrypt fscrypt).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/47"
mkdir -p "$EVIDENCE_DIR"
TMP="$(mktemp -d /tmp/lrd-step47-XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

{
    printf '# Step 47 check — replace hardcoded FBE seed with Argon2id + live kernel fscrypt (-O encrypt)\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    echo "--- Check 1: SAP_STORAGE_MASTER_KEY_SEED_2026 absent from source and compiled artifacts ---"
    matches=$(grep -rn --exclude="check-step-47.sh" "SAP_STORAGE_MASTER_KEY_SEED_2026" \
        "${REPO_ROOT}/application" "${REPO_ROOT}/os" "${REPO_ROOT}/scripts" \
        "${REPO_ROOT}/android" "${REPO_ROOT}/src" "${REPO_ROOT}/tests" 2>/dev/null || true)
    echo "grep matches: ${matches:-0}"
    [ -z "$matches" ]

    echo "--- Check 2: rebuild sap_storage and run host Argon2id + fscrypt benchmark ---"
    make -C "${REPO_ROOT}/application/services/storage/csrc" clean >/dev/null
    make -C "${REPO_ROOT}/application/services/storage/csrc"
    "${REPO_ROOT}/application/services/storage/csrc/sap_storage_bench"

    echo "--- Check 3: verify kernel fscrypt keyring ioctls wired in sap_storage.c ---"
    grep -q "FS_IOC_ADD_ENCRYPTION_KEY" "${REPO_ROOT}/application/services/storage/csrc/sap_storage.c"
    grep -q "FS_IOC_SET_ENCRYPTION_POLICY" "${REPO_ROOT}/application/services/storage/csrc/sap_storage.c"
    grep -q "sap_storage_argon2id" "${REPO_ROOT}/application/services/storage/csrc/sap_storage.c"
    [ -e /sys/fs/ext4/features/encryption ] && echo "kernel ext4 fscrypt feature: supported"

    echo "--- Check 4: live Linux kernel -O encrypt ext4 fscrypt_policy_v2 ioctl verification in QEMU ---"
    gcc -O2 -Wall -Wextra -Werror -static \
        -I"${REPO_ROOT}/application/services/storage/csrc" \
        "${REPO_ROOT}/application/services/storage/csrc/sap_storage.c" \
        "${REPO_ROOT}/application/services/storage/csrc/sap_storage_bench.c" \
        -o "$TMP/sap_storage_bench"
    truncate -s 32M "$TMP/enc.ext4"
    mke2fs -q -t ext4 -O encrypt -F -L LRD-FSCRYPT "$TMP/enc.ext4"
    cat > "$TMP/vm-47.sh" <<'EOS'
#!/bin/bash
set -euo pipefail
exec > /dev/ttyS0 2>&1
echo "=== STEP47_QEMU_BEGIN ==="
uname -a
mkdir -p /mnt/fscrypt
mount -t ext4 /dev/vdb /mnt/fscrypt
mkdir -p /mnt/fscrypt/vaults
SAP_STORAGE_TEST_ROOT=/mnt/fscrypt/vaults SAP_REQUIRE_KERNEL_FSCRYPT=1 /usr/local/bin/sap_storage_bench
echo "STEP47_QEMU_PASS"
echo "=== STEP47_QEMU_END ==="
sync
systemctl poweroff --force --force || poweroff -f
EOS
    chmod 0755 "$TMP/vm-47.sh"
    serial_out="$(bash "${REPO_ROOT}/scripts/qemu-baremetal-exec.sh" \
        --script "$TMP/vm-47.sh" --bin "$TMP/sap_storage_bench" --drive "$TMP/enc.ext4" --timeout 60)"
    echo "$serial_out" | sed -n '/=== STEP47_QEMU_BEGIN ===/,/=== STEP47_QEMU_END ===/p'
    echo "$serial_out" | grep -q "Kernel fscrypt: ACTIVE"
    echo "$serial_out" | grep -q "STEP47_QEMU_PASS"

    echo ""
    echo "PASS: hardcoded FBE seed eliminated; Argon2id per-user KDF + live kernel fscrypt_policy_v2 (-O encrypt ext4) verified."
} | tee "${EVIDENCE_DIR}/check.txt"
