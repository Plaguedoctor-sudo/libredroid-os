#!/usr/bin/env bash
# ==============================================================================
# package-libremobile-release.sh — LibreMobile OS Master Release Packaging Pipeline
# Spec compliance: LibreDroid System Design v0.1 §2, §3, §15, §16
#
# Generates bit-for-bit deterministic shippable release archives for:
# - Volla Phone X23 (vidofnir)
# - OnePlus Pad Go (OP5DA6L1)
# - Generic ARM64 rootfs + dm-verity Merkle tree
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$SCRIPT_DIR")"
OUT_RELEASE="${1:-${REPO_ROOT}/dist-release}"

say() { echo -e "\033[1;36m::\033[0m $*"; }
ok()  { echo -e "\033[1;32m✔\033[0m $*"; }
die() { echo -e "\033[1;31mxx\033[0m $*" >&2; exit 1; }
warn() { echo -e "\033[1;33m!!\033[0m $*" >&2; }

# Device scope. Default unchanged (both targets). Set LRD_RELEASE_DEVICES to
# build a single target when another target's stock backup is unavailable;
# no target is silently skipped or substituted.
read -r -a RELEASE_DEVICES <<< "${LRD_RELEASE_DEVICES:-vidofnir OP5DA6L1}"
for _dev in "${RELEASE_DEVICES[@]}"; do
    case "$_dev" in
        vidofnir|OP5DA6L1) ;;
        *) die "Unsupported release device '$_dev' (expected vidofnir or OP5DA6L1)" ;;
    esac
done
say "Release devices: ${RELEASE_DEVICES[*]}"

echo "======================================================================"
echo "   LibreMobile OS Master Release Packaging Pipeline (1.0-RC)          "
echo "======================================================================"

mkdir -p "$OUT_RELEASE"

# 0. ENFORCE a complete, locally resolved stock firmware set BEFORE packaging.
#    A release that cannot name/verify init_boot, dtbo, vbmeta_system/vendor,
#    system/vendor/odm, metadata or misc is NOT flashable and must not be built.
RESOLVER="${REPO_ROOT}/halium-vidofnir/firmware_sources.py"
[ -f "$RESOLVER" ] || die "Missing firmware resolver: $RESOLVER"
for dev in "${RELEASE_DEVICES[@]}"; do
    say "Enforcing complete stock firmware set for ${dev}..."
    if python3 "$RESOLVER" "$dev" --check >/tmp/lrd_resolver_${dev}.log 2>&1; then
        ok "Full stock restore set resolved for ${dev}."
        continue
    fi
    # Explicit, non-default opt-in for an OTA-based release where the OTA does
    # not ship metadata/misc/init_boot and they cannot be read from the device.
    # Only those three partitions may be absent; every other required partition
    # must still resolve. The gaps are recorded in the release manifest.
    if [ "${LRD_ALLOW_OTA_PARTIAL_RESTORE:-0}" = "1" ] && [ "$dev" = "OP5DA6L1" ]; then
        python3 - "$RESOLVER" "$dev" <<'PY' || die "Partial restore still missing a required partition for OP5DA6L1."
import importlib.util, sys
spec = importlib.util.spec_from_file_location("firmware_sources", sys.argv[1])
mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
gaps = {"metadata", "misc", "init_boot"}
for part in mod.RESTORE_PARTITIONS:
    if part in gaps:
        continue
    try:
        mod.resolve_partition(sys.argv[2], part)
    except Exception as exc:
        print(f"MISSING {part}: {exc}", file=sys.stderr)
        sys.exit(1)
print("Partial restore OK: missing by design = " + ", ".join(sorted(gaps)))
PY
        mkdir -p "$OUT_RELEASE"
        cat > "$OUT_RELEASE/PARTIAL_RESTORE_NOTICE.txt" <<'EOF'
OP5DA6L1 OTA-BASED RELEASE — PARTIAL RESTORE NOTICE

Built with LRD_ALLOW_OTA_PARTIAL_RESTORE=1. The source OTA
(OPD2304_14.0.0.3101(EX01)) does not ship metadata.img, misc.img or
init_boot.img, and the device cannot be read without root/BROM. Those three
partitions are marked UNVERIFIED in stock-partitions.json and are NOT part of
a factory-complete restore. All other required stock partitions were verified.
This is not a factory-complete release; do not advertise it as such.
EOF
        warn "OP5DA6L1 built with documented partial-restore gaps (metadata/misc/init_boot UNVERIFIED)."
    else
        die "Stock firmware for ${dev} is incomplete (see /tmp/lrd_resolver_${dev}.log). A full restore set is required at packaging time; vendor firmware is never committed."
    fi
done

# Rollback index: read the stock value instead of assuming 1. Raising it is
# irreversible, so require an explicit acknowledgement (see POST_MORTEM #7).
STOCK_VBMETA=$(python3 "$RESOLVER" OP5DA6L1 --part vbmeta)
STOCK_RB=$(python3 "${REPO_ROOT}/android/avb/avbtool.py" info_image --image "$STOCK_VBMETA" 2>/dev/null | awk -F': *' '/^Rollback Index:/{print $2; exit}')
LRD_RB="${LRD_ROLLBACK_INDEX:-1}"
if [ -n "$STOCK_RB" ] && [[ "$STOCK_RB" =~ ^[0-9]+$ ]] && [ "$LRD_RB" -gt "$STOCK_RB" ] && [ "${LRD_ACK_ROLLBACK_RAISE:-0}" != "1" ]; then
    die "Requested AVB rollback index $LRD_RB exceeds stock $STOCK_RB. Raising it is irreversible; set LRD_ACK_ROLLBACK_RAISE=1 only after understanding the risk."
fi
if [ -n "$STOCK_RB" ]; then
    warn "Stock AVB rollback index is $STOCK_RB; release index is $LRD_RB (signed != verified boot)."
fi

TMP_STAGE="/tmp/lrd_release_stage_$$"
mkdir -p "$TMP_STAGE"
trap 'rm -rf "$TMP_STAGE"' EXIT

# 1. Build Halium Boot Artifacts for All Targets
say "[1/5] Compiling bit-for-bit Halium boot artifacts for all targets..."
BOOT_BUILDER="${REPO_ROOT}/halium-vidofnir/build_halium_boot.py"
python3 "$BOOT_BUILDER" --device all "$TMP_STAGE/boot" >/dev/null
ok "Generated Halium boot and vendor_boot images for vidofnir & OP5DA6L1."

AVBTOOL="${REPO_ROOT}/android/avb/avbtool.py"
AVB_PRIVATE_KEY="${REPO_ROOT}/keys/private/avb-release.pem"
python3 "$AVBTOOL" make_vbmeta_image \
    --output "${TMP_STAGE}/boot/vbmeta-vidofnir.img" \
    --key "$AVB_PRIVATE_KEY" --algorithm SHA256_RSA4096 \
    --rollback_index "${LRD_ROLLBACK_INDEX:-1}" --rollback_index_location 0 \
    --include_descriptors_from_image "${TMP_STAGE}/boot/boot-vidofnir-libremobile.img" \
    --include_descriptors_from_image "${TMP_STAGE}/boot/vendor_boot-vidofnir-libremobile.img" \
    >/dev/null
cp "${TMP_STAGE}/boot/vbmeta-vidofnir.img" "${OUT_RELEASE}/vbmeta-vidofnir.img"
ok "Generated signed vbmeta with boot/vendor_boot hash descriptors (vidofnir)."

# 2. Build Reproducible Generic Rootfs
say "[2/5] Building bit-for-bit reproducible ARM64 generic rootfs..."
# Prefer a REAL arm64 userspace over the legacy minimal base. The staged tree
# has compositor/IME but no Python; build/arm64-base has Python but no GUI.
# build/arm64-release-rootfs is the locally combined tree with both. Never fall
# back to a hollow base silently: build-reproducible-rootfs.sh fails closed in
# release mode if mandatory components are missing.
if [ "${FAST_STAGE:-0}" -ne 1 ] && [ -z "${LRD_BASE_ROOTFS:-}" ]; then
    for candidate in build/arm64-release-rootfs build/arm64-userspace/rootfs build/arm64-base; do
        if [ -d "${REPO_ROOT}/${candidate}" ]; then
            export LRD_BASE_ROOTFS="${REPO_ROOT}/${candidate}"
            say "Selected release userspace base: ${candidate}"
            break
        fi
    done
fi
ROOTFS_BUILDER="${REPO_ROOT}/scripts/build-reproducible-rootfs.sh"
"$ROOTFS_BUILDER" "$TMP_STAGE/rootfs" >/dev/null
ROOTFS_IMG="$TMP_STAGE/rootfs/libremobile-arm64-generic.img"
ok "Generated generic rootfs: $(basename "$ROOTFS_IMG")"

# 3. Generate dm-verity Hash Tree & Signed Per-Slot Verity Metadata
say "[3/5] Calculating dm-verity Merkle hash tree and signed per-slot metadata..."
VERITY_IMG="$TMP_STAGE/rootfs/libremobile-arm64-generic.verity.img"
VERITY_HARNESS="${REPO_ROOT}/scripts/lrd-security-harness.py"
# Fixed salt derived from SOURCE_DATE_EPOCH: random salts made every release's
# hash tree and root hash different, refuting the "reproducible" claim.
VERITY_SALT=$(python3 -c 'import hashlib,sys; print(hashlib.sha256(sys.argv[1].encode()).hexdigest()[:32])' "${SOURCE_DATE_EPOCH:-1700000000}")
python3 "$VERITY_HARNESS" verity-format --image "$ROOTFS_IMG" --hash-image "$VERITY_IMG" \
    --salt "$VERITY_SALT" > "$TMP_STAGE/rootfs/verity-table.json"
ROOT_HASH=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["root_hash"])' "$TMP_STAGE/rootfs/verity-table.json")
ok "Computed dm-verity root hash: $ROOT_HASH"

VERITY_PRIV_KEY="${LRD_VERITY_PRIVKEY:-${REPO_ROOT}/keys/private/verity.key.pem}"
VERITY_PUB_KEY="${REPO_ROOT}/keys/verity.pub.pem"
VERITY_FP_FILE="${REPO_ROOT}/keys/verity.fingerprint"
[ -f "$VERITY_PRIV_KEY" ] || die "Missing verity signing key: $VERITY_PRIV_KEY"
[ -f "$VERITY_PUB_KEY" ] || die "Missing verity public key: $VERITY_PUB_KEY"
VERITY_KEY_ID="$(cat "$VERITY_FP_FILE" 2>/dev/null || echo unknown)"
ROOTFS_BYTES="$(stat -c %s "$ROOTFS_IMG")"
ROOTFS_SHA="$(sha256sum "$ROOTFS_IMG" | awk '{print $1}')"
DATA_BLOCKS=$(( ROOTFS_BYTES / 4096 ))
BUILD_ISO_TS="$(date -u -d "@${SOURCE_DATE_EPOCH:-1700000000}" +%Y%m%dT%H%M%SZ 2>/dev/null || echo "20231114T221320Z")"

mkdir -p "$TMP_STAGE/rootfs/verity"
for slot in a b; do
    META_JSON="$TMP_STAGE/rootfs/verity/lrd-verity_${slot}.json"
    jq -nc \
        --arg ver "1.0-RC" --arg build "$BUILD_ISO_TS" --arg slot "$slot" \
        --arg rh "$ROOT_HASH" --arg salt "$VERITY_SALT" --arg sha "$ROOTFS_SHA" \
        --arg keyid "$VERITY_KEY_ID" \
        --argjson ho 0 --argjson db "$DATA_BLOCKS" --argjson dbs 4096 --argjson hbs 4096 \
        --argjson total "$ROOTFS_BYTES" --argjson ri "${LRD_ROLLBACK_INDEX:-1}" \
        '{version:$ver, buildId:$build, slot:$slot, layout:"verity-separate",
          rootHash:$rh, salt:$salt, hashOffset:$ho, dataBlocks:$db,
          dataBlockSize:$dbs, hashBlockSize:$hbs, imageBytes:$total,
          rootfsSha256:$sha, rollbackIndex:$ri, keyId:$keyid,
          imagePath:"rootfs.img", hashPath:"rootfs.verity.img",
          algorithm:"sha256", format:1}' > "$META_JSON"
    openssl dgst -sha256 -sign "$VERITY_PRIV_KEY" -out "${META_JSON}.sig" "$META_JSON"
    openssl dgst -sha256 -verify "$VERITY_PUB_KEY" -signature "${META_JSON}.sig" "$META_JSON" >/dev/null
done
ok "Generated and verified signed per-slot verity metadata (a/b)"

# Build coherent OP5DA6L1 boot image against the freshly compiled rootfs & verity metadata,
# then sign vbmeta-OP5DA6L1.img against the final boot + vendor_boot digests.
if [ "${FAST_STAGE:-0}" -ne 1 ]; then
    python3 "${REPO_ROOT}/scripts/build-op5-initramfs.py" "${TMP_STAGE}/boot/boot-OP5DA6L1-libremobile.img" "${TMP_STAGE}/rootfs" >/dev/null
fi
python3 "$AVBTOOL" make_vbmeta_image \
    --output "${TMP_STAGE}/boot/vbmeta-OP5DA6L1.img" \
    --key "$AVB_PRIVATE_KEY" --algorithm SHA256_RSA4096 \
    --rollback_index "${LRD_ROLLBACK_INDEX:-1}" --rollback_index_location 0 \
    --include_descriptors_from_image "${TMP_STAGE}/boot/boot-OP5DA6L1-libremobile.img" \
    --include_descriptors_from_image "${TMP_STAGE}/boot/vendor_boot-OP5DA6L1-libremobile.img" \
    >/dev/null
cp "${TMP_STAGE}/boot/vbmeta-OP5DA6L1.img" "${OUT_RELEASE}/vbmeta-OP5DA6L1.img"
ok "Built coherent OP5DA6L1 boot & AVB vbmeta against verified rootfs."

# 4. Package Device-Specific Distribution Bundles
say "[4/5] Assembling device distribution bundles..."
DEVICES=("${RELEASE_DEVICES[@]}")

for dev in "${DEVICES[@]}"; do
    DEV_DIR="$TMP_STAGE/$dev"
    mkdir -p "$DEV_DIR/verity"
    cp "$TMP_STAGE/boot/boot-${dev}-libremobile.img" "$DEV_DIR/boot.img"
    cp "$TMP_STAGE/boot/vendor_boot-${dev}-libremobile.img" "$DEV_DIR/vendor_boot.img"
    VBMETA_SRC="${TMP_STAGE}/boot/vbmeta-${dev}.img"
    [ -f "$VBMETA_SRC" ] || die "Missing signed vbmeta for ${dev}: $VBMETA_SRC"
    cp "$VBMETA_SRC" "$DEV_DIR/vbmeta.img"
    cp "$ROOTFS_IMG" "$DEV_DIR/rootfs.img"
    cp "$VERITY_IMG" "$DEV_DIR/rootfs.verity.img"
    cp "$TMP_STAGE/rootfs/verity-table.json" "$DEV_DIR/verity-table.json"
    cp "$TMP_STAGE/rootfs/verity"/lrd-verity_*.json* "$DEV_DIR/verity/"
    cp "$VERITY_PUB_KEY" "$DEV_DIR/verity.pub.pem"
    python3 - "$DEV_DIR/verity-table.json" <<'PY'
import json, sys
from pathlib import Path
path = Path(sys.argv[1])
data = json.loads(path.read_text())
data["table"] = (data["table"]
                 .replace("libremobile-arm64-generic.verity.img", "rootfs.verity.img")
                 .replace("libremobile-arm64-generic.img", "rootfs.img"))
path.write_text(json.dumps(data, indent=2) + "\n")
PY
    cp "${REPO_ROOT}/profiles/${dev}.env" "$DEV_DIR/profile.env"
    cp "${REPO_ROOT}/scripts/flash-libremobile.sh" "$DEV_DIR/flash.sh"
    cp "${REPO_ROOT}/scripts/validate-boot-image.py" "$DEV_DIR/validate-boot-image.py"
    cp "${REPO_ROOT}/keys/release.pub" "$DEV_DIR/release.pub"

    # Itemize every proprietary stock partition the flash silently relies on,
    # and physically include the small bootchain references (init_boot/dtbo/
    # vbmeta_system/vbmeta_vendor) when they exist. Large dynamic-partition
    # images are referenced by sha256 only; they are never committed to git.
    python3 - "$RESOLVER" "$dev" "$DEV_DIR" "${LRD_ALLOW_OTA_PARTIAL_RESTORE:-0}" <<'PY'
import hashlib, importlib.util, json, os, shutil, sys
spec = importlib.util.spec_from_file_location("firmware_sources", sys.argv[1])
mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
device, out = sys.argv[2], sys.argv[3]
allow_partial = len(sys.argv) > 4 and sys.argv[4] == "1"
gaps = {"metadata", "misc", "init_boot"} if (allow_partial and device == "OP5DA6L1") else set()
parts = [p for p in mod.RESTORE_PARTITIONS if p not in gaps]
resolved = mod.resolve_set(device, parts)
include_small = {"init_boot", "dtbo", "vbmeta_system", "vbmeta_vendor"}
refs = {}
for part, path in resolved.items():
    h = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            h.update(chunk)
    entry = {"source": str(path), "sha256": h.hexdigest(),
             "size": os.path.getsize(path),
             "status": "PRESENT — proprietary, not committed"}
    if part in include_small:
        dest = os.path.join(out, part + ".img")
        shutil.copyfile(path, dest)
        entry["bundle_path"] = part + ".img"
    refs[part] = entry
for part in sorted(gaps):
    refs[part] = {
        "source": None, "sha256": None, "size": None,
        "status": "UNVERIFIED — absent from source OTA; not present in release",
    }
with open(os.path.join(out, "stock-partitions.json"), "w") as handle:
    json.dump({"device": device, "partial_restore_opt_in": allow_partial,
               "unverified_partitions": sorted(gaps), "partitions": refs},
              handle, indent=2)
    handle.write("\n")
PY
    [ -s "$DEV_DIR/stock-partitions.json" ] || die "Missing stock-partitions.json for ${dev}."
    ok "Itemized stock partition references for ${dev}; any UNVERIFIED gaps are recorded in stock-partitions.json."

    chmod +x "$DEV_DIR/flash.sh"

    # Compute bundle checksums (regular files only)
    (cd "$DEV_DIR" && find . -maxdepth 2 -type f ! -name SHA256SUMS | sed 's|^\./||' | sort | xargs sha256sum > SHA256SUMS)

    # Archive bundle
    say "Compressing distribution bundle for ${dev} (normalized deterministic xz)..."
    tar --sort=name --mtime="@${SOURCE_DATE_EPOCH:-1700000000}" \
        --owner=0 --group=0 --numeric-owner \
        -I "xz -T1 -2" -cf "$OUT_RELEASE/libremobile-1.0-rc-${dev}.tar.xz" \
        -C "$TMP_STAGE" "$dev"
    ok "Created release bundle: $OUT_RELEASE/libremobile-1.0-rc-${dev}.tar.xz"
done

# Copy standalone universal assets to dist-release
cp "$ROOTFS_IMG" "$OUT_RELEASE/"
cp "$VERITY_IMG" "$OUT_RELEASE/"
cp "$TMP_STAGE/rootfs/verity-table.json" "$OUT_RELEASE/"
cp "$TMP_STAGE/rootfs/build-manifest.json" "$OUT_RELEASE/"
cp "$TMP_STAGE/rootfs/verity"/lrd-verity_*.json* "$OUT_RELEASE/"
cp "$VERITY_PUB_KEY" "$OUT_RELEASE/"
cp "$TMP_STAGE/boot/"*.img "$OUT_RELEASE/"
cp "${REPO_ROOT}/scripts/flash-libremobile.sh" "$OUT_RELEASE/"

# 5. Master Release Manifest & Global Checksums
say "[5/5] Generating release manifest and global cryptographic checksums..."
(cd "$OUT_RELEASE" && sha256sum *.tar.xz *.img > SHA256SUMS.txt)

# Itemize vendor blobs and the full stock reference set for the global manifest.
BLOBS_JSON="$TMP_STAGE/vendor-blobs.json"
REFS_JSON="$TMP_STAGE/stock-refs.json"
python3 - "$RESOLVER" "$BLOBS_JSON" "${RELEASE_DEVICES[@]}" "${LRD_ALLOW_OTA_PARTIAL_RESTORE:-0}" <<'PY'
import hashlib, importlib.util, json, os, sys
spec = importlib.util.spec_from_file_location("firmware_sources", sys.argv[1])
mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
items = {}
allow_partial = sys.argv[-1] == "1"
for device in sys.argv[3:-1]:
    gaps = {"metadata", "misc", "init_boot"} if (allow_partial and device == "OP5DA6L1") else set()
    parts = [p for p in mod.RESTORE_PARTITIONS if p not in gaps]
    for part, path in mod.resolve_set(device, parts).items():
        h = hashlib.sha256()
        with open(path, "rb") as handle:
            for chunk in iter(lambda: handle.read(1024 * 1024), b""):
                h.update(chunk)
        items[f"{device}/{part}"] = {"path": str(path), "sha256": h.hexdigest(),
                                     "size": os.path.getsize(path),
                                     "redistributable": False}
    for part in sorted(gaps):
        items[f"{device}/{part}"] = {
            "path": None, "sha256": None, "size": None,
            "status": "UNVERIFIED — absent from source OTA; not in release",
            "redistributable": False,
        }
with open(sys.argv[2], "w") as handle:
    json.dump(items, handle, indent=2)
PY
python3 - "$RESOLVER" "$REFS_JSON" "${RELEASE_DEVICES[@]}" "${LRD_ALLOW_OTA_PARTIAL_RESTORE:-0}" <<'PY'
import importlib.util, json, sys
spec = importlib.util.spec_from_file_location("firmware_sources", sys.argv[1])
mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
refs = {}
allow_partial = sys.argv[-1] == "1"
for device in sys.argv[3:-1]:
    gaps = {"metadata", "misc", "init_boot"} if (allow_partial and device == "OP5DA6L1") else set()
    for part in ("init_boot", "boot", "vendor_boot", "dtbo", "vbmeta",
                 "vbmeta_system", "vbmeta_vendor", "system", "vendor", "odm",
                 "product", "system_ext", "metadata", "misc"):
        if part in gaps:
            refs[f"{device}/{part}"] = {
                "present": False,
                "status": "UNVERIFIED — absent from source OTA; resolver fallback ignored",
                "impact": "stock restore would be PARTIAL — NOT SAFE TO FLASH",
            }
            continue
        try:
            path = mod.resolve_partition(device, part)
            refs[f"{device}/{part}"] = {"present": True, "source": str(path)}
        except mod.FirmwareNotFound:
            refs[f"{device}/{part}"] = {"present": False,
                                        "impact": "stock restore would be PARTIAL — NOT SAFE TO FLASH"}
with open(sys.argv[2], "w") as handle:
    json.dump(refs, handle, indent=2)
PY

SUPPORTED_JSON=$(python3 - "${RELEASE_DEVICES[@]}" <<'PY'
import json, sys
meta = {
    "vidofnir": {
        "codename": "vidofnir", "model": "Volla Phone X23", "tier": "T1",
        "status": "SUSPENDED — BLOCKED:stock-backup (dtbo + 3 vbmeta partitions missing); archive is NOT safe to flash",
        "archive": "libremobile-1.0-rc-vidofnir.tar.xz",
    },
    "OP5DA6L1": {
        "codename": "OP5DA6L1", "model": "OnePlus Pad Go", "tier": "T2",
        "status": "ON-METAL BOOT VERIFIED (slot b); full installer & userspace bringup in progress",
        "archive": "libremobile-1.0-rc-OP5DA6L1.tar.xz",
    },
}
print(json.dumps([meta[d] for d in sys.argv[1:]], indent=2))
PY
)

cat << EOF > "$OUT_RELEASE/release-manifest.json"
{
  "product": "LibreMobile OS",
  "version": "1.0-RC",
  "release_date": "2026-11-17",
  "license": "GPL-3.0-or-later",
  "proprietary_vendor_blobs": $(cat "$BLOBS_JSON"),
  "proprietary_vendor_blobs_note": "PRESENT but NOT redistributable. Itemized above by path and SHA-256; see docs/GOVERNANCE.md. A stock restore needs a trusted checksum manifest for the full set.",
  "stock_partition_references": $(cat "$REFS_JSON"),
  "avb_disclosure": "Images are SIGNED with our AVB key, but signed is NOT verified boot: secure state and avb_custom_key are captured by preflash-preflight.sh; a custom key cannot be enrolled on this device. Orange state persists.",
  "rollback_index": "${LRD_ROLLBACK_INDEX:-1}",
  "supported_devices": $SUPPORTED_JSON,
  "rootfs_root_hash": "$ROOT_HASH",
  "verity_algorithm": "sha256",
  "tools": {
    "gcc": "$(gcc --version | head -1)",
    "mke2fs": "$(mke2fs -V 2>&1 | head -1)",
    "veritysetup": "$(veritysetup --version | head -1)",
    "xz": "$(xz --version | head -1)",
    "mmdebstrap": "$(grep '^mmdebstrap_version=' "$REPO_ROOT/build/base.lock" | cut -d= -f2)",
    "python3": "$(python3 --version)"
  },
  "reproducible": true,
  "reproducibility_note": "Verified for pinned-container builds only (step 20); host toolchain builds differ. See evidence/20/.",
  "readiness": "PROTOTYPE — OP5DA6L1 on-metal boot verified on slot b (step 72 pending tester signature); daily-driver subsystems open. See docs/STATUS.md and BARE_METAL_READINESS_PLAN.md."
}
EOF

echo ""
echo "======================================================================"
echo "   LIBREMOBILE OS RELEASE PACKAGING COMPLETE                          "
echo "======================================================================"
echo "Artifact Directory: $OUT_RELEASE"
ls -lh "$OUT_RELEASE"/*.tar.xz
echo ""
ok "Master release manifest ready at: $OUT_RELEASE/release-manifest.json"
