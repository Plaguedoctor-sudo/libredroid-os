#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 64 (bootloader-driven misc bootloader_control).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/64"
mkdir -p "$EVIDENCE_DIR"
TMP="$(mktemp -d /tmp/lrd-step64-XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

BC="${REPO_ROOT}/os/boot/lrd-bootcount"
MISC="${TMP}/misc.img"
truncate -s 4096 "$MISC"

{
    printf '# Step 64 check — Android misc bootloader_control & mobile fail-closed (no /var/lib/lrd fallback)\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    echo "--- Check 1: mobile target refuses /var/lib/lrd fallback when misc partition is absent ---"
    set +e
    out_mob=$(env -u LRD_MISC LRD_TARGET_MOBILE=1 "$BC" --status 2>&1)
    rc_mob=$?
    out_req=$(env -u LRD_MISC "$BC" --require-misc --status 2>&1)
    rc_req=$?
    set -e
    echo "LRD_TARGET_MOBILE=1 rc=$rc_mob ($out_mob)"
    echo "--require-misc rc=$rc_req ($out_req)"
    [ "$rc_mob" -ne 0 ]
    [ "$rc_req" -ne 0 ]

    echo "--- Check 2: arm slot b (tries=3) updates misc offset 2048 BLMC + slot_suffix=_b ---"
    LRD_MISC="$MISC" "$BC" --arm b 3
    st_arm=$(LRD_MISC="$MISC" "$BC" --status --json)
    echo "$st_arm"
    echo "$st_arm" | jq -e '.slot_suffix == "_b" and .backend == "misc" and (.slots_info[] | select(.slot=="b") | .tries == 3 and .success == 0)' >/dev/null

    echo "--- Check 3: 3 simulated failed boots decrement tries -> 0 and roll misc slot_suffix back to _a ---"
    LRD_MISC="$MISC" "$BC" --decrement b
    LRD_MISC="$MISC" "$BC" --decrement b
    set +e
    LRD_MISC="$MISC" "$BC" --decrement b
    rc_ex=$?
    set -e
    echo "3rd decrement exit=$rc_ex (expected 10 = rollback)"
    [ "$rc_ex" -eq 10 ]
    st_rb=$(LRD_MISC="$MISC" "$BC" --status --json)
    echo "$st_rb"
    echo "$st_rb" | jq -e '.slot_suffix == "_a" and (.slots_info[] | select(.slot=="b") | .tries == 0 and .success == 0)' >/dev/null

    echo "--- Check 4: verify BLMC magic and CRC32-LE at byte offset 2048 of misc partition ---"
    python3 - "$MISC" <<'PY'
import struct, zlib, sys
data = open(sys.argv[1], "rb").read()
ctrl = data[2048:2080]
suffix, magic, ver = ctrl[:4], ctrl[4:8], ctrl[8]
crc_stored = struct.unpack("<I", ctrl[28:32])[0]
crc_calc = zlib.crc32(ctrl[:28]) & 0xffffffff
print(f"offset=2048 magic={magic} ver={ver} slot_suffix={suffix} crc_ok={crc_stored == crc_calc}")
assert magic == b"BLMC" and ver == 1 and suffix.startswith(b"_a") and crc_stored == crc_calc
PY

    echo "--- Check 5: mark-success restores slot a ---"
    LRD_MISC="$MISC" "$BC" --mark-success a
    st_ok=$(LRD_MISC="$MISC" "$BC" --status --json)
    echo "$st_ok"
    echo "$st_ok" | jq -e '.slot_suffix == "_a" and (.slots_info[] | select(.slot=="a") | .success == 1 and .tries == 0)' >/dev/null

    echo ""
    echo "PASS: lrd-bootcount uses Android misc offset-2048 BLMC, flips slot_suffix on retry exhaustion, and refuses /var/lib/lrd fallback on mobile."
} | tee "${EVIDENCE_DIR}/check.txt"
