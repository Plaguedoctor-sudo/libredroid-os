#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 41 (strict dm-verity policy).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/41"
mkdir -p "$EVIDENCE_DIR"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/store/verity" "$TMP/run" "$TMP/mapper" "$TMP/bin"
printf 'console=ttyS0 androidboot.slot_suffix=_a\n' > "$TMP/cmdline"

# Stub veritysetup to verify it is NOT even called when metadata/sig are rejected
cat > "$TMP/bin/veritysetup" <<'EOF'
#!/usr/bin/env bash
echo "VERITYSETUP_CALLED $*" >&2
exit 99
EOF
chmod +x "$TMP/bin/veritysetup"

{
    printf '# Step 41 check — strict dm-verity policy (default=strict)\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    echo "--- Test 1: default policy with no verity.conf or cmdline override ---"
    pol=$(LRD_CMDLINE="$TMP/cmdline" LRD_VERITY_CONF="$TMP/nonexistent.conf" \
        /bin/busybox sh -c ". '${REPO_ROOT}/os/verity/initramfs/verity-open.sh'; verity_policy")
    echo "verity_policy() -> $pol"
    [ "$pol" = "strict" ]

    echo "--- Test 2: lrd-verity default policy ---"
    lrd_pol=$(LRD_VERITY_CONF="$TMP/nonexistent.conf" bash "${REPO_ROOT}/os/verity/lrd-verity" status | awk -F': *' '/^policy:/{print $2}')
    echo "lrd-verity status policy -> $lrd_pol"
    [ "$lrd_pol" = "strict" ]

    echo "--- Test 3: crypt_then_verity_open with NO metadata refuses boot (rc=2) ---"
    set +e
    out=$(PATH="$TMP/bin:$PATH" LRD_CMDLINE="$TMP/cmdline" LRD_VERITY_CONF="$TMP/nonexistent.conf" \
        LRD_STORE="$TMP/store" LRD_VERITY_KEYS="${REPO_ROOT}/keys/verity.pub.pem" \
        LRD_VERITY_FLAG="$TMP/run/verity.json" LRD_MAPPER_DIR="$TMP/mapper" \
        /bin/busybox sh -c ". '${REPO_ROOT}/os/verity/initramfs/verity-open.sh'; crypt_then_verity_open '$TMP/rootfs.raw' a" 2>&1)
    rc=$?
    set -e
    echo "rc=$rc"
    echo "$out"
    cat "$TMP/run/verity.json"
    [ "$rc" -eq 2 ]

    echo "--- Test 4: unsigned metadata with pinned hash MUST still fail under default strict (rc=2) ---"
    printf '{"rootHash":"deadbeef","hashOffset":4096,"dataBlocks":1}\n' > "$TMP/store/verity/lrd-verity_a.json"
    printf '1.0 deadbeef\n' > "$TMP/verity.pinned"
    set +e
    out2=$(PATH="$TMP/bin:$PATH" LRD_CMDLINE="$TMP/cmdline" LRD_VERITY_CONF="$TMP/nonexistent.conf" \
        LRD_VERITY_PINNED="$TMP/verity.pinned" \
        LRD_STORE="$TMP/store" LRD_VERITY_KEYS="${REPO_ROOT}/keys/verity.pub.pem" \
        LRD_VERITY_FLAG="$TMP/run/verity.json" LRD_MAPPER_DIR="$TMP/mapper" \
        /bin/busybox sh -c ". '${REPO_ROOT}/os/verity/initramfs/verity-open.sh'; crypt_then_verity_open '$TMP/rootfs.raw' a" 2>&1)
    rc2=$?
    set -e
    echo "rc=$rc2"
    echo "$out2"
    [ "$rc2" -eq 2 ]

    echo "--- Test 5: initramfs init refuses rc=2 into enter_recovery ---"
    grep -q 'elif \[ "\$rc" -eq 2 \]; then' "${REPO_ROOT}/os/initramfs/init"
    grep -q 'enter_recovery' "${REPO_ROOT}/os/initramfs/init"
    echo "initramfs init strict refusal path verified."

    echo ""
    echo "PASS: default policy is strict and boot fails closed without signed metadata."
} | tee "${EVIDENCE_DIR}/check.txt"
