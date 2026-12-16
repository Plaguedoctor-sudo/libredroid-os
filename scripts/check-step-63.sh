#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 63 (anti-rollback in AVB/immutable floor).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/63"
mkdir -p "$EVIDENCE_DIR"
TMP="$(mktemp -d /tmp/lrd-step63-XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/store/verity" "$TMP/store/rollback" "$TMP/var/lib/lrd" "$TMP/run" "$TMP/keys" "$TMP/mapper" "$TMP/bin"

openssl genrsa -out "$TMP/keys/verity.key.pem" 2048 2>/dev/null
openssl rsa -in "$TMP/keys/verity.key.pem" -pubout -out "$TMP/keys/verity.pub.pem" 2>/dev/null

# Build real signed vbmeta.img with Rollback Index = 5
python3 "${REPO_ROOT}/android/avb/avbtool.py" make_vbmeta_image \
    --output "$TMP/vbmeta.img" \
    --key "${REPO_ROOT}/keys/private/avb-release.pem" \
    --algorithm SHA256_RSA4096 \
    --rollback_index 5 --rollback_index_location 0 >/dev/null

# Signed verity metadata at rollbackIndex=5 (valid) and rollbackIndex=2 (downgrade)
dd if=/dev/zero of="$TMP/store/rootfs.img" bs=4096 count=16 status=none
LRD_VERITY_KEYS="$TMP/keys" LRD_VERITY_PRIVKEY="$TMP/keys/verity.key.pem" \
    LRD_VERITY_OUT="$TMP/store/verity" LRD_VERITY_SALT="0123456789abcdef0123456789abcdef" \
    LRD_ROLLBACK_INDEX=5 bash "${REPO_ROOT}/os/verity/lrd-verity" format "$TMP/store/rootfs.img" a >/dev/null

cat > "$TMP/store/verity/lrd-verity_downgrade.json" <<'EOF'
{"layout":"verity-separate","rootHash":"0000000000000000000000000000000000000000000000000000000000000000","hashOffset":0,"dataBlocks":16,"rollbackIndex":2,"tier":2}
EOF
openssl dgst -sha256 -sign "$TMP/keys/verity.key.pem" -out "$TMP/store/verity/lrd-verity_downgrade.json.sig" "$TMP/store/verity/lrd-verity_downgrade.json"

printf 'androidboot.slot_suffix=_a lrd.rollback_index=5\n' > "$TMP/cmdline"

{
    printf '# Step 63 check — immutable AVB/cmdline rollback floor rejects manual counter downgrade\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    echo "--- Check 1: vbmeta.img Rollback Index = 5 verified ---"
    python3 "${REPO_ROOT}/android/avb/avbtool.py" info_image --image "$TMP/vbmeta.img" | grep -E 'Rollback Index:|Algorithm:'

    echo "--- Check 2: valid rollbackIndex=5 passes lrd-verity-check and lrd-rollback ---"
    echo "5" > "$TMP/var/lib/lrd/rollback_counter"
    echo "5" > "$TMP/store/rollback/counter"
    echo "5" > "$TMP/store/rollback/counter.bak"
    LRD_CMDLINE="$TMP/cmdline" LRD_VBMETA_IMG="$TMP/vbmeta.img" \
        LRD_ROLLBACK_STORE="$TMP/var/lib/lrd/rollback_counter" LRD_VERITY_KEY="$TMP/keys/verity.pub.pem" \
        LRD_VERITY_META="$TMP/store/verity/lrd-verity_a.json" LRD_RUN_DIR="$TMP/run" \
        bash "${REPO_ROOT}/os/verity/lrd-verity-check" --status
    LRD_CMDLINE="$TMP/cmdline" LRD_VBMETA_IMG="$TMP/vbmeta.img" LRD_STORE="$TMP/store" \
        LRD_COUNTER_PRIMARY="$TMP/store/rollback/counter" LRD_COUNTER_BACKUP="$TMP/store/rollback/counter.bak" \
        LRD_VERITY_META="$TMP/store/verity/lrd-verity_a.json" LRD_RUN_DIR="$TMP/run" \
        bash "${REPO_ROOT}/os/security/rollback/lrd-rollback" check

    echo "--- Check 3: attacker tampers writable /store and /var/lib/lrd counters down to 1 -> MUST FAIL CLOSED ---"
    echo "1" > "$TMP/var/lib/lrd/rollback_counter"
    echo "1" > "$TMP/store/rollback/counter"
    echo "1" > "$TMP/store/rollback/counter.bak"

    set +e
    out_vc=$(LRD_CMDLINE="$TMP/cmdline" LRD_VBMETA_IMG="$TMP/vbmeta.img" \
        LRD_ROLLBACK_STORE="$TMP/var/lib/lrd/rollback_counter" LRD_VERITY_KEY="$TMP/keys/verity.pub.pem" \
        LRD_VERITY_META="$TMP/store/verity/lrd-verity_a.json" LRD_RUN_DIR="$TMP/run" \
        bash "${REPO_ROOT}/os/verity/lrd-verity-check" --check 2>&1)
    rc_vc=$?
    out_rb=$(LRD_CMDLINE="$TMP/cmdline" LRD_VBMETA_IMG="$TMP/vbmeta.img" LRD_STORE="$TMP/store" \
        LRD_COUNTER_PRIMARY="$TMP/store/rollback/counter" LRD_COUNTER_BACKUP="$TMP/store/rollback/counter.bak" \
        LRD_VERITY_META="$TMP/store/verity/lrd-verity_a.json" LRD_RUN_DIR="$TMP/run" \
        bash "${REPO_ROOT}/os/security/rollback/lrd-rollback" check 2>&1)
    rc_rb=$?
    set -e
    echo "lrd-verity-check tampered counter rc=$rc_vc ($out_vc)"
    echo "lrd-rollback tampered counter rc=$rc_rb ($out_rb)"
    [ "$rc_vc" -eq 3 ]
    [ "$rc_rb" -eq 3 ]

    echo "--- Check 4: attacker deletes writable counter files & flashes signed rollbackIndex=2 -> AVB/cmdline floor still rejects ---"
    rm -f "$TMP/var/lib/lrd/rollback_counter" "$TMP/store/rollback/counter" "$TMP/store/rollback/counter.bak"
    set +e
    out_dg=$(LRD_CMDLINE="$TMP/cmdline" LRD_VBMETA_IMG="$TMP/vbmeta.img" \
        LRD_ROLLBACK_STORE="$TMP/var/lib/lrd/rollback_counter" LRD_VERITY_KEY="$TMP/keys/verity.pub.pem" \
        LRD_VERITY_META="$TMP/store/verity/lrd-verity_downgrade.json" LRD_RUN_DIR="$TMP/run" \
        bash "${REPO_ROOT}/os/verity/lrd-verity-check" --check 2>&1)
    rc_dg=$?
    cp "$TMP/store/verity/lrd-verity_downgrade.json" "$TMP/store/verity/lrd-verity_a.json"
    cp "$TMP/store/verity/lrd-verity_downgrade.json.sig" "$TMP/store/verity/lrd-verity_a.json.sig"
    /bin/busybox sh -c "
        . '${REPO_ROOT}/os/verity/initramfs/verity-open.sh'
        crypt_then_verity_open '$TMP/store/rootfs.img' a
    " >/dev/null 2>&1
    rc_vo=$?
    set -e
    echo "lrd-verity-check downgrade rc=$rc_dg ($out_dg)"
    # Re-run verity-open with explicit env to capture exact rc
    set +e
    LRD_CMDLINE="$TMP/cmdline" LRD_STORE="$TMP/store" LRD_VERITY_KEYS="$TMP/keys/verity.pub.pem" \
        LRD_VERITY_FLAG="$TMP/run/verity.json" LRD_MAPPER_DIR="$TMP/mapper" \
        /bin/busybox sh -c ". '${REPO_ROOT}/os/verity/initramfs/verity-open.sh'; crypt_then_verity_open '$TMP/store/rootfs.img' a" 2>&1
    rc_vo=$?
    set -e
    echo "verity-open.sh downgrade rc=$rc_vo (2 = enter_recovery)"
    [ "$rc_dg" -eq 3 ]
    [ "$rc_vo" -eq 2 ]

    echo ""
    echo "PASS: AVB vbmeta + cmdline immutable rollback floor blocks counter deletion and manual downgrade."
} | tee "${EVIDENCE_DIR}/check.txt"
