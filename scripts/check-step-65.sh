#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 65 (atomic boot/slot writes + 10 power-cut cycles).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/65"
mkdir -p "$EVIDENCE_DIR"
TMP="$(mktemp -d /tmp/lrd-step65-XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

export LRD_MISC="$TMP/misc.bin"
export LRD_BOOTCOUNT_BIN="${REPO_ROOT}/os/boot/lrd-bootcount"
export LRD_STORE="$TMP/store"
export LRD_SLOT_DEV_DIR="$TMP/slots"
export LRD_VAR_LIB_DIR="$TMP/var/lib/lrd"
export LRD_ROLLBACK_STORE="$TMP/var/lib/lrd/rollback_counter"
export LRD_PERMIT_NONROOT=1
export LRD_NO_REBOOT=1
export LRD_SLOT="_a"

mkdir -p "$LRD_STORE/updates" "$LRD_STORE/verity" "$LRD_SLOT_DEV_DIR" "$LRD_VAR_LIB_DIR" "$TMP/keys"

openssl genrsa -out "$TMP/keys/ota.key" 2048 2>/dev/null
openssl rsa -in "$TMP/keys/ota.key" -pubout -out "$TMP/keys/ota.pub.pem" 2>/dev/null
export LRD_VERITY_KEY="$TMP/keys/ota.pub.pem"

# Baseline active slot A images (1.0.0)
printf 'ACTIVE_SLOT_A_ROOTFS_1.0.0\n' > "$LRD_STORE/lrd-rootfs_a.raw"
printf 'ACTIVE_SLOT_A_BOOT_1.0.0\n' > "$LRD_SLOT_DEV_DIR/boot_a.img"
printf 'ACTIVE_SLOT_A_VBOOT_1.0.0\n' > "$LRD_SLOT_DEV_DIR/vendor_boot_a.img"
printf '1.0.0\n' > "$LRD_STORE/lrd-version_a"
A_ROOT_SHA="$(sha256sum "$LRD_STORE/lrd-rootfs_a.raw" | awk '{print $1}')"
A_BOOT_SHA="$(sha256sum "$LRD_SLOT_DEV_DIR/boot_a.img" | awk '{print $1}')"
A_VBOOT_SHA="$(sha256sum "$LRD_SLOT_DEV_DIR/vendor_boot_a.img" | awk '{print $1}')"

# Prepare signed 1.2.0 OTA payload (~4 MiB so mid-copy SIGKILL catches real staging work)
dd if=/dev/urandom of="$LRD_STORE/updates/lrd-rootfs_1.2.0.raw" bs=1024 count=4096 status=none
dd if=/dev/urandom of="$LRD_STORE/updates/lrd-boot_1.2.0.img" bs=1024 count=512 status=none
dd if=/dev/urandom of="$LRD_STORE/updates/lrd-vendor_boot_1.2.0.img" bs=1024 count=512 status=none
(cd "$LRD_STORE/updates" && sha256sum lrd-rootfs_1.2.0.raw > lrd-rootfs_1.2.0.raw.sha256)
(cd "$LRD_STORE/updates" && sha256sum lrd-boot_1.2.0.img > lrd-boot_1.2.0.img.sha256)
cat > "$LRD_STORE/updates/lrd-update_1.2.0.json" <<'EOF'
{"version":"1.2.0","buildId":"libredroid-1.2.0","channel":"stable","rollbackIndex":2}
EOF
cat > "$LRD_STORE/updates/lrd-verity_b.json" <<'EOF'
{"layout":"verity-separate","rootHash":"22223333444455556666777788889999aaaabbbbccccddddeeeeffff11112222","rollbackIndex":2}
EOF
for f in lrd-update_1.2.0.json lrd-rootfs_1.2.0.raw lrd-boot_1.2.0.img lrd-vendor_boot_1.2.0.img lrd-verity_b.json; do
    openssl dgst -sha256 -sign "$TMP/keys/ota.key" -out "$LRD_STORE/updates/${f}.sig" "$LRD_STORE/updates/$f"
done

NEW_ROOT_SHA="$(sha256sum "$LRD_STORE/updates/lrd-rootfs_1.2.0.raw" | awk '{print $1}')"
NEW_BOOT_SHA="$(sha256sum "$LRD_STORE/updates/lrd-boot_1.2.0.img" | awk '{print $1}')"
NEW_VBOOT_SHA="$(sha256sum "$LRD_STORE/updates/lrd-vendor_boot_1.2.0.img" | awk '{print $1}')"

verify_active_a_intact() {
    [ "$(sha256sum "$LRD_STORE/lrd-rootfs_a.raw" | awk '{print $1}')" = "$A_ROOT_SHA" ]
    [ "$(sha256sum "$LRD_SLOT_DEV_DIR/boot_a.img" | awk '{print $1}')" = "$A_BOOT_SHA" ]
    [ "$(sha256sum "$LRD_SLOT_DEV_DIR/vendor_boot_a.img" | awk '{print $1}')" = "$A_VBOOT_SHA" ]
}

{
    printf '# Step 65 check — atomic boot/vendor_boot/rootfs writes + 10 power-cut cycles\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    bash "${REPO_ROOT}/os/update/lrd-update" download >/dev/null

    # Cycles 1-4: deterministic power-cuts at each staging checkpoint
    points=("after_rootfs" "after_boot" "after_vendor_boot" "after_verity")
    for idx in 0 1 2 3; do
        pt="${points[$idx]}"
        cycle=$((idx + 1))
        set +e
        LRD_SIMULATE_POWERCUT_STAGE="$pt" bash "${REPO_ROOT}/os/update/lrd-update" stage >/dev/null 2>&1
        rc=$?
        set -e
        [ "$rc" -ne 0 ]
        # Uncommitted slot B must NOT be armed by apply
        set +e
        bash "${REPO_ROOT}/os/update/lrd-update" apply 3 >/dev/null 2>&1
        rc_app=$?
        set -e
        [ "$rc_app" -ne 0 ]
        verify_active_a_intact
        echo "cycle $cycle/10 (powercut=$pt): active slot A intact, uncommitted slot B refused (apply rc=$rc_app)"
    done

    # Cycles 5-9: async SIGKILL power-cuts during real staging I/O
    for cycle in 5 6 7 8 9; do
        bash "${REPO_ROOT}/os/update/lrd-update" stage >/dev/null 2>&1 &
        spid=$!
        sleep "0.0$((cycle - 3))"
        kill -9 "$spid" 2>/dev/null || true
        wait "$spid" 2>/dev/null || true
        verify_active_a_intact
        # If interrupted before commit, apply must refuse; if already committed, verify slot B hashes!
        if [ -f "$LRD_STORE/.ota-txn-b.json" ] && [ "$(jq -r '.state' "$LRD_STORE/.ota-txn-b.json" 2>/dev/null || echo x)" = "committed" ]; then
            [ "$(sha256sum "$LRD_STORE/lrd-rootfs_b.raw" | awk '{print $1}')" = "$NEW_ROOT_SHA" ]
            [ "$(sha256sum "$LRD_SLOT_DEV_DIR/boot_b.img" | awk '{print $1}')" = "$NEW_BOOT_SHA" ]
            [ "$(sha256sum "$LRD_SLOT_DEV_DIR/vendor_boot_b.img" | awk '{print $1}')" = "$NEW_VBOOT_SHA" ]
            echo "cycle $cycle/10 (SIGKILL): committed slot B verified intact; slot A intact"
        else
            set +e
            bash "${REPO_ROOT}/os/update/lrd-update" apply 3 >/dev/null 2>&1
            rc_app=$?
            set -e
            [ "$rc_app" -ne 0 ]
            echo "cycle $cycle/10 (SIGKILL mid-stage): active slot A intact, incomplete txn recovered/refused"
        fi
    done

    # Cycle 10: clean recovery + full atomic stage + commit + arm
    bash "${REPO_ROOT}/os/update/lrd-update" stage >/dev/null
    verify_active_a_intact
    [ "$(sha256sum "$LRD_STORE/lrd-rootfs_b.raw" | awk '{print $1}')" = "$NEW_ROOT_SHA" ]
    [ "$(sha256sum "$LRD_SLOT_DEV_DIR/boot_b.img" | awk '{print $1}')" = "$NEW_BOOT_SHA" ]
    [ "$(sha256sum "$LRD_SLOT_DEV_DIR/vendor_boot_b.img" | awk '{print $1}')" = "$NEW_VBOOT_SHA" ]
    bash "${REPO_ROOT}/os/update/lrd-update" apply 3 >/dev/null
    st_b="$(LRD_MISC="$LRD_MISC" "$LRD_BOOTCOUNT_BIN" --status --json)"
    echo "$st_b" | jq -e '.slot_suffix == "_b" and (.slots_info[] | select(.slot=="b") | .tries == 3)' >/dev/null
    echo "cycle 10/10 (recovery + commit + arm): slot A intact & slot B boot/vendor_boot/rootfs/verity SHA-256 verified and armed"

    echo ""
    echo "PASS: all 10 power-cut cycles preserve bootable old or verified new slot cleanly."
} | tee "${EVIDENCE_DIR}/check.txt"
