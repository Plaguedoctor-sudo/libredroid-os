#!/usr/bin/env bash
# ==============================================================================
# LibreMobile OS — Universal Factory Fastboot Installer (fail-closed)
# Spec compliance: LibreDroid System Design v0.1 §2, §3, §15, §16
#
# Target Architectures: MediaTek MT6789 (Helio G99)
# Supported Devices:
#   - Volla Phone X23 (vidofnir) [Tier 1]
#   - OnePlus Pad Go (OP5DA6L1 / OPD2304 / ossi) [Tier 2]
#
# SAFETY MODEL (see docs/POST_MORTEM.md):
#   * A successful write is NOT a successful boot. This script never claims one.
#   * The slot chosen by installer/bare-metal-safety-guard.sh is honoured.
#   * A/B flags, userdata filesystem, partition map and AVB rollback state are
#     checked by scripts/preflash-preflight.sh BEFORE any write.
#   * The freshly written slot is unverified: it is never set_active and `misc`
#     is never cleared without separate verified-boot proof.
#   * Dry-run uses REAL images, fails closed on validation errors, and labels
#     all simulated output NON-EVIDENCE. It cannot satisfy any evidence gate.
# ==============================================================================
set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

say() { echo -e "${CYAN}::${NC} $*"; }
ok()  { echo -e "${GREEN}✔${NC} $*"; }
warn(){ echo -e "${YELLOW}!!${NC} $*" >&2; }
die() { echo -e "${RED}xx [ERROR]${NC} $*" >&2; exit 1; }

CLEANUP_DIRS=()
CLEANUP_FILES=()
cleanup() {
    local d f
    for f in "${CLEANUP_FILES[@]:-}"; do
        [ -n "$f" ] && rm -f "$f"
    done
    for d in "${CLEANUP_DIRS[@]:-}"; do
        [ -n "$d" ] && rm -rf "$d"
    done
    return 0
}
trap cleanup EXIT

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$SCRIPT_DIR")"
DIST_DIR="${LRD_DIST_DIR:-${REPO_ROOT}/dist-release}"
PREFLIGHT="${SCRIPT_DIR}/preflash-preflight.sh"
VALIDATOR="${SCRIPT_DIR}/validate-boot-image.py"

# Default flags
DRY_RUN=false
TARGET_DEVICE=""
FORCE=false
TARGET_SLOT=""
WIPE_USERDATA=false
BOTH_SLOTS=false
SSH_KEY_FILE=""
INIT_PASSWORD="${LRD_PASSWORD:-}"
GETVARS_FILE=""
SET_ACTIVE_AFTER_VERIFY=false
TARGET_SLOT_ENV="${LRD_TARGET_SLOT_ENV:-/tmp/libredroid_target_slot.env}"
SIM_FSTYPE="${LRD_SIM_FSTYPE:-}"

show_help() {
    cat << EOF
LibreMobile OS — Universal Factory Fastboot Flasher
Usage: $(basename "$0") [options]

Options:
  --device <codename>   Specify device codename (vidofnir, OP5DA6L1)
  --slot <a|b>          Explicitly target slot A or B (must match safety guard)
  --dry-run             Simulate with REAL images; fails closed; NON-EVIDENCE only
  --both-slots          Dry-run only: simulate both slots (real mode refuses)
  --getvars <file>      Offline 'fastboot getvar all' capture (dry-run only)
  --force               DEPRECATED: no longer bypasses safety prompts
  --wipe-userdata       Required to install rootfs.img into userdata (ERASES data)
  --ssh-key <pubkey>    Authorize an SSH public key for user 'lrd' on first boot
  --password <pw>       Set initial password for user 'lrd' (min 6 chars)
  --set-active-after-verify  Requires a verified-boot proof for the exact boot hash
  --help                Show this message

Safety gate (real mode): installer/bare-metal-safety-guard.sh must have written
/tmp/libredroid_target_slot.env with a complete, hashed partition backup.
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --device) TARGET_DEVICE="$2"; shift 2 ;;
        --slot)   TARGET_SLOT="$2"; shift 2 ;;
        --dry-run) DRY_RUN=true; shift ;;
        --getvars) GETVARS_FILE="$2"; shift 2 ;;
        --force)  FORCE=true; shift ;;
        --both-slots) BOTH_SLOTS=true; shift ;;
        --wipe-userdata) WIPE_USERDATA=true; shift ;;
        --ssh-key) SSH_KEY_FILE="$2"; shift 2 ;;
        --password) INIT_PASSWORD="$2"; shift 2 ;;
        --set-active-after-verify) SET_ACTIVE_AFTER_VERIFY=true; shift ;;
        --help)   show_help; exit 0 ;;
        *) die "Unknown option: $1 (see --help)" ;;
    esac
done

echo -e "${CYAN}======================================================================${NC}"
echo -e "${CYAN}   LibreMobile OS — Factory Fastboot Flasher (fail-closed)             ${NC}"
echo -e "${CYAN}======================================================================${NC}"

if [ "$DRY_RUN" = true ]; then
    warn "DRY-RUN: all simulated device output below is NON-EVIDENCE. No write occurs."
else
    warn "A successful flash writes bytes; it does NOT prove the OS boots."
fi

# --force can no longer suppress a prompt; --both-slots can remove the failsafe.
if [ "$FORCE" = true ]; then
    if [ "$DRY_RUN" = true ]; then
        warn "--force is ignored (dry-run is already non-interactive)."
    else
        warn "--force no longer bypasses safety prompts; confirmation is mandatory."
    fi
fi
if [ "$BOTH_SLOTS" = true ] && [ "$DRY_RUN" = false ]; then
    die "--both-slots is refused in real mode: flashing both slots removes the A/B failsafe (POST_MORTEM #4)."
fi

# 1. Dependency checks
for tool in fastboot python3; do
    command -v "$tool" >/dev/null 2>&1 || die "'$tool' is required but not installed."
done
[ -x "$PREFLIGHT" ] || die "Missing preflight gate: $PREFLIGHT"
[ -f "$VALIDATOR" ] || die "Missing image validator: $VALIDATOR"

# ---------------------------------------------------------------------------
# 2. Resolve the target slot. The safety guard's decision is authoritative.
# ---------------------------------------------------------------------------
GUARD_SLOT=""
if [ -f "$TARGET_SLOT_ENV" ]; then
    raw_guard=$(grep -E '^(SLOT|TARGET_SLOT)=' "$TARGET_SLOT_ENV" | tail -n 1 | sed -E 's/^(SLOT|TARGET_SLOT)=//' | tr -d '\r"' | tr '[:upper:]' '[:lower:]')
    raw_guard="${raw_guard#system_}"
    [[ "$raw_guard" =~ ^[ab]$ ]] || die "Invalid slot '$raw_guard' in $TARGET_SLOT_ENV."
    GUARD_SLOT="$raw_guard"
    ok "Safety-guard target slot honoured: _${GUARD_SLOT}"
fi
if [ -n "$TARGET_SLOT" ] && [ -n "$GUARD_SLOT" ] && [ "$TARGET_SLOT" != "$GUARD_SLOT" ]; then
    die "Requested --slot ${TARGET_SLOT} conflicts with safety-guard slot _${GUARD_SLOT}."
fi

# Capture the device partition map once; reused by preflight and the validator.
TMP_CAPTURE=$(mktemp)
CLEANUP_FILES+=("$TMP_CAPTURE")
if [ "$DRY_RUN" = false ]; then
    fastboot devices | grep -q "fastboot" || die "No device detected in fastboot mode."
    fastboot getvar all > "$TMP_CAPTURE" 2>&1 || warn "fastboot getvar all returned non-zero; the captured map must still parse."
elif [ -n "$GETVARS_FILE" ]; then
    [ -f "$GETVARS_FILE" ] || die "getvars capture not found: $GETVARS_FILE"
    cp "$GETVARS_FILE" "$TMP_CAPTURE"
    warn "Using offline getvar capture (dry-run only): results are NON-EVIDENCE."
else
    : > "$TMP_CAPTURE"  # preflight --emit-getvars fills this
fi

gv_get() {
    local key="$1" file="$2"
    sed -n "s/^(bootloader)[[:space:]]*${key}:[[:space:]]*//p" "$file" | head -n 1
}

CURRENT_SLOT=""
if [ -s "$TMP_CAPTURE" ]; then
    CURRENT_SLOT=$(gv_get "current-slot" "$TMP_CAPTURE" | tr -d '\r')
fi
if [ -z "$CURRENT_SLOT" ]; then
    CURRENT_SLOT="NON_EVIDENCE_SIMULATED"
    [ "$DRY_RUN" = true ] || die "Could not read current-slot from the device."
fi

SLOT="${GUARD_SLOT:-$TARGET_SLOT}"
if [ -z "$SLOT" ]; then
    if [ "$DRY_RUN" = true ]; then
        SLOT="a"
    else
        case "$CURRENT_SLOT" in
            a) SLOT="b" ;;
            b) SLOT="a" ;;
            *) die "Unexpected current-slot '$CURRENT_SLOT'; cannot select a safe fallback." ;;
        esac
    fi
fi
[[ "$SLOT" =~ ^[ab]$ ]] || die "Invalid target slot '$SLOT'."

# Canonicalize codename
CODENAME="${TARGET_DEVICE:-$(gv_get product "$TMP_CAPTURE")}"
case "$CODENAME" in
    vidofnir|X23|volla_x23) CODENAME="vidofnir" ;;
    OP5DA6L1|OPD2304|ossi|oneplus_pad_go) CODENAME="OP5DA6L1" ;;
    "") CODENAME="vidofnir"; warn "No codename supplied; assuming vidofnir for simulation (NON-EVIDENCE)." ;;
    *) warn "Unrecognized codename: '$CODENAME'. Will validate against support matrix." ;;
esac
ok "Hardware: ${CODENAME} | target slot: _${SLOT} | current slot: ${CURRENT_SLOT}"

# Bootloader unlock check (skipped only for the transparent simulation).
IS_UNLOCKED=$(gv_get "unlocked" "$TMP_CAPTURE")
if [ "$DRY_RUN" = false ] && [ "$IS_UNLOCKED" != "yes" ]; then
    die "Bootloader is LOCKED. Unlock device first:\n    fastboot flashing unlock\n    (confirm on physical screen)"
fi

SUPPORT_SCRIPT="${LRD_SUPPORT_MATRIX:-${SCRIPT_DIR}/lrd-support-matrix.py}"
if [ -f "$SUPPORT_SCRIPT" ]; then
    MATRIX_ARGS=(--codename "$CODENAME" --unlocked)
    # The boot artifact is detected below during image resolution; check the
    # canonical locations now so the matrix sees the real bundle.
    for candidate in "${DIST_DIR}/${CODENAME}/boot.img" "${DIST_DIR}/boot-${CODENAME}-libremobile.img" "${DIST_DIR}/legacy-vidofnir/boot-${CODENAME}-libremobile.img" "${SCRIPT_DIR}/boot.img"; do
        [ -s "$candidate" ] && MATRIX_ARGS+=(--has-boot-artifact) && break
    done
    python3 "$SUPPORT_SCRIPT" "${MATRIX_ARGS[@]}" >/dev/null || \
        die "Device failed LibreMobile hardware support matrix check."
    ok "Device checked against the support matrix (tier from device profile)."
fi

# ---------------------------------------------------------------------------
# 3. Resolve REAL image artifacts. No fabricated/empty images in dry-run.
# ---------------------------------------------------------------------------
CANDIDATE_BOOTS=(
    "${SCRIPT_DIR}/boot.img"
    "${DIST_DIR}/${CODENAME}/boot.img"
    "${DIST_DIR}/boot-${CODENAME}-libremobile.img"
    "${DIST_DIR}/legacy-vidofnir/boot-${CODENAME}-libremobile.img"
    "/tmp/dist-boot-${CODENAME}/boot-${CODENAME}-libremobile.img"
    "${REPO_ROOT}/halium-vidofnir/partitions/boot.img"
)
CANDIDATE_VBOOTS=(
    "${SCRIPT_DIR}/vendor_boot.img"
    "${DIST_DIR}/${CODENAME}/vendor_boot.img"
    "${DIST_DIR}/vendor_boot-${CODENAME}-libremobile.img"
    "${DIST_DIR}/legacy-vidofnir/vendor_boot-${CODENAME}-libremobile.img"
    "/tmp/dist-boot-${CODENAME}/vendor_boot-${CODENAME}-libremobile.img"
    "${REPO_ROOT}/halium-vidofnir/partitions/vendor_boot.img"
)
CANDIDATE_ROOTFS=(
    "${SCRIPT_DIR}/rootfs.img"
    "${DIST_DIR}/libremobile-arm64-generic.img"
    "${REPO_ROOT}/output/libremobile-arm64-generic.img"
    "/tmp/dist-rootfs/libremobile-arm64-generic.img"
)
BOOT_IMG=""; VENDOR_BOOT_IMG=""; ROOTFS_IMG=""
for b in "${CANDIDATE_BOOTS[@]}"; do [ -s "$b" ] && BOOT_IMG="$b" && break; done
for vb in "${CANDIDATE_VBOOTS[@]}"; do [ -s "$vb" ] && VENDOR_BOOT_IMG="$vb" && break; done
for r in "${CANDIDATE_ROOTFS[@]}"; do [ -s "$r" ] && ROOTFS_IMG="$r" && break; done
[ -n "$BOOT_IMG" ] || die "Required boot image not found (dist-release). Run scripts/package-libremobile-release.sh first."
[ -n "$VENDOR_BOOT_IMG" ] || die "Required vendor_boot image not found. Run scripts/package-libremobile-release.sh first."

VBMETA_IMG=""
for vm in "${SCRIPT_DIR}/vbmeta.img" "${DIST_DIR}/vbmeta-${CODENAME}.img" "${DIST_DIR}/legacy-vidofnir/vbmeta-${CODENAME}.img"; do
    [ -s "$vm" ] && VBMETA_IMG="$vm" && break
done
[ -n "$VBMETA_IMG" ] || die "Required vbmeta image not found. Run scripts/package-libremobile-release.sh first."

ok "boot_${SLOT} image:        ${BOOT_IMG}"
ok "vendor_boot_${SLOT} image: ${VENDOR_BOOT_IMG}"
ok "vbmeta_${SLOT} image:      ${VBMETA_IMG}"

# ---------------------------------------------------------------------------
# 4. Preflight: slot flags, fallback OS, partition map, f2fs, AVB state.
# ---------------------------------------------------------------------------
say "[1/5] Running fail-closed pre-flight gate..."
PRE_OUT=$(mktemp)
CLEANUP_FILES+=("$PRE_OUT")
PRE_ARGS=(--device "$CODENAME" --slot "$SLOT" --out "$PRE_OUT"
          --image "boot=$BOOT_IMG" --image "vendor_boot=$VENDOR_BOOT_IMG"
          --image "vbmeta=$VBMETA_IMG" --vbmeta "$VBMETA_IMG")
if [ "$DRY_RUN" = true ]; then
    PRE_ARGS+=(--dry-run --emit-getvars "$TMP_CAPTURE")
    [ -n "$SIM_FSTYPE" ] && PRE_ARGS+=(--simulate-fstype "$SIM_FSTYPE")
elif [ -s "$TMP_CAPTURE" ]; then
    PRE_ARGS+=(--getvars "$TMP_CAPTURE")
fi
bash "$PREFLIGHT" "${PRE_ARGS[@]}" || die "Pre-flight gate failed; no device write is permitted."
PF_VALUE() { sed -n "s/^$1=//p" "$PRE_OUT" | head -n 1; }
USERDATA_FSTYPE=$(PF_VALUE USERDATA_FSTYPE)
ROLLBACK_NOW=$(PF_VALUE ROLLBACK_INDEX_CURRENT)
[ "$USERDATA_FSTYPE" = f2fs ] || [ "$USERDATA_FSTYPE" = ext4 ] || die "Unresolved userdata filesystem from preflight."
ok "Preflight PASS: userdata=${USERDATA_FSTYPE}, rollback-index=${ROLLBACK_NOW}"

# ---------------------------------------------------------------------------
# 5. Validate image internals, SHA-256 attestations, signatures and image fit.
#    Fail closed in EVERY mode, including dry-run.
# ---------------------------------------------------------------------------
say "[2/5] Validating images (magic, headers, SHA-256, signatures, image fit)..."
sum_file=""
for s in "${SCRIPT_DIR}/SHA256SUMS" "${DIST_DIR}/legacy-vidofnir/SHA256SUMS.txt" "${DIST_DIR}/SHA256SUMS.txt"; do
    [ -f "$s" ] && sum_file="$s" && break
done
VAL_ARGS=(--boot "$BOOT_IMG" --vendor "$VENDOR_BOOT_IMG" --vbmeta "$VBMETA_IMG"
          --getvars "$TMP_CAPTURE" --slot "$SLOT")
[ -n "$sum_file" ] && VAL_ARGS+=(--sha256sums "$sum_file")
[ -n "$ROOTFS_IMG" ] && VAL_ARGS+=(--rootfs "$ROOTFS_IMG")
if [[ "$ROLLBACK_NOW" =~ ^[0-9]+$ ]]; then VAL_ARGS+=(--rollback-index-current "$ROLLBACK_NOW"); fi
if ! python3 "$VALIDATOR" "${VAL_ARGS[@]}" >/dev/null 2>&1; then
    die "Image validation or image-fit check failed. No device write is permitted."
fi
ok "Image validation passed (magic, header, payload sizes, SHA-256, partition fit)."

# Authenticity gate: pinned release key, independent temporary keyring.
RELEASE_FPR="${RELEASE_FPR:-54485FD232136704BB27AAF48A56867E194EE01A}"
PUBKEY=""
for pub in "${SCRIPT_DIR}/release.pub" "${REPO_ROOT}/keys/release.pub"; do
    [ -f "$pub" ] && PUBKEY="$pub" && break
done
verify_signature() {
    local file="$1" fpr
    [ -f "$file.sig" ] || return 2
    [ -n "$PUBKEY" ] || return 2
    # GPG tolerates trailing garbage after an armored signature; reject it.
    python3 - "$file.sig" <<'PY' || return 2
import sys
data = open(sys.argv[1], "rb").read()
sys.exit(0 if data.endswith(b"-----END PGP SIGNATURE-----\n") else 1)
PY
    local tmp_dir
    tmp_dir=$(mktemp -d)
    chmod 700 "$tmp_dir"
    fpr=$(gpg --homedir "$tmp_dir" --show-keys --with-colons "$PUBKEY" 2>/dev/null | awk -F: '$1=="fpr"{print $10; exit}')
    [ "$fpr" = "$RELEASE_FPR" ] || { rm -rf "$tmp_dir"; return 3; }
    gpg --homedir "$tmp_dir" --dearmor < "$PUBKEY" > "$tmp_dir/release.gpg" 2>/dev/null || { rm -rf "$tmp_dir"; return 4; }
    gpg --homedir "$tmp_dir" --no-default-keyring --keyring "$tmp_dir/release.gpg" \
        --verify "$file.sig" "$file" >/dev/null 2>&1
    local rc=$?
    rm -rf "$tmp_dir"
    return $rc
}
SIG_FILES=("$BOOT_IMG" "$VENDOR_BOOT_IMG" "$VBMETA_IMG")
[ -n "$ROOTFS_IMG" ] && [ -f "$ROOTFS_IMG.sig" ] && SIG_FILES+=("$ROOTFS_IMG")
SIG_FAILED=0
for img in "${SIG_FILES[@]}"; do
    verify_signature "$img" || SIG_FAILED=1
done
[ "$SIG_FAILED" -eq 0 ] || die "Signature verification failed against pinned release key $RELEASE_FPR. Refusing to flash."
ok "Signature verification passed against $RELEASE_FPR."

# ---------------------------------------------------------------------------
# 6. Build the userdata payload with the FILESYSTEM THE DEVICE ACTUALLY USES.
#    Never silently fall back to ext4.
# ---------------------------------------------------------------------------
USERDATA_IMG=""
GENERATED_LRD_PW=""
if [ -n "$ROOTFS_IMG" ] && { [ "$WIPE_USERDATA" = true ] || [ "$DRY_RUN" = true ]; }; then
    USERDATA_STAGE="/tmp/lrd_userdata_stage_$$"
    USERDATA_IMG="/tmp/lrd_userdata_${CODENAME}_${SLOT}.img"
    mkdir -p "$USERDATA_STAGE"
    if [ "$BOTH_SLOTS" = true ]; then
        cp --sparse=always "$ROOTFS_IMG" "$USERDATA_STAGE/root-a.img"
        cp --sparse=always "$ROOTFS_IMG" "$USERDATA_STAGE/root-b.img"
    else
        cp --sparse=always "$ROOTFS_IMG" "$USERDATA_STAGE/root-${SLOT}.img"
    fi
    printf '%s\n' "$SLOT" > "$USERDATA_STAGE/slot"
    for extra in rootfs.verity.img verity-table.json profile.env verity.pub.pem; do
        for d in "$SCRIPT_DIR" "$DIST_DIR"; do
            if [ -f "$d/$extra" ]; then cp "$d/$extra" "$USERDATA_STAGE/"; break; fi
        done
    done
    if [ ! -f "$USERDATA_STAGE/rootfs.verity.img" ] && [ -f "$DIST_DIR/libremobile-arm64-generic.verity.img" ]; then
        cp "$DIST_DIR/libremobile-arm64-generic.verity.img" "$USERDATA_STAGE/rootfs.verity.img"
    fi
    if [ ! -f "$USERDATA_STAGE/profile.env" ] && [ -f "$REPO_ROOT/profiles/${CODENAME}.env" ]; then
        cp "$REPO_ROOT/profiles/${CODENAME}.env" "$USERDATA_STAGE/profile.env"
    fi
    mkdir -p "$USERDATA_STAGE/verity"
    VERITY_SLOTS=("$SLOT")
    [ "$BOTH_SLOTS" = true ] && VERITY_SLOTS=("a" "b")
    for vs in "${VERITY_SLOTS[@]}"; do
        for extra in "lrd-verity_${vs}.json" "lrd-verity_${vs}.json.sig"; do
            for d in "$SCRIPT_DIR/verity" "$SCRIPT_DIR" "$DIST_DIR"; do
                if [ -f "$d/$extra" ]; then cp "$d/$extra" "$USERDATA_STAGE/verity/"; break; fi
            done
        done
    done

    if [ "$DRY_RUN" = false ] && [ "$WIPE_USERDATA" = true ]; then
        if [ -z "$SSH_KEY_FILE" ]; then
            for cand_pub in "${HOME}/.ssh/id_ed25519.pub" "${HOME}/.ssh/id_rsa.pub"; do
                [ -f "$cand_pub" ] && SSH_KEY_FILE="$cand_pub" && break
            done
        fi
        if [ -n "$SSH_KEY_FILE" ] && [ -f "$SSH_KEY_FILE" ]; then
            cp "$SSH_KEY_FILE" "$USERDATA_STAGE/authorized_keys"
            chmod 0644 "$USERDATA_STAGE/authorized_keys"
            ok "Staged SSH key for user 'lrd': ${SSH_KEY_FILE}"
        fi
        if [ -z "$INIT_PASSWORD" ]; then
            if [ -t 0 ]; then
                read -rsp "Set initial password for device user 'lrd' (Enter to auto-generate): " INIT_PASSWORD
                echo ""
            fi
        fi
        if [ -z "$INIT_PASSWORD" ]; then
            GENERATED_LRD_PW=$(python3 -c 'import secrets, string; alpha = string.ascii_letters + string.digits; print("".join(secrets.choice(alpha) for _ in range(12)))')
            INIT_PASSWORD="$GENERATED_LRD_PW"
        fi
        [ "${#INIT_PASSWORD}" -ge 6 ] || die "Password for 'lrd' must be at least 6 characters."
        printf '%s' "$INIT_PASSWORD" | openssl passwd -6 -stdin > "$USERDATA_STAGE/.lrd-shadow"
        chmod 0600 "$USERDATA_STAGE/.lrd-shadow"
    fi

    USERDATA_BYTES=""
    if [ "$DRY_RUN" = true ]; then
        # Synthetic map size (NON-EVIDENCE): cap the staging image like real mode.
        USERDATA_BYTES=$(( 3 * 1024 * 1024 * 1024 ))
    else
        RAW_SIZE=$(gv_get "partition-size:userdata" "$TMP_CAPTURE")
        if [[ "$RAW_SIZE" =~ ^0x[0-9a-fA-F]+$ ]]; then USERDATA_BYTES=$((RAW_SIZE))
        elif [[ "$RAW_SIZE" =~ ^[0-9a-fA-F]+$ ]]; then USERDATA_BYTES=$((16#$RAW_SIZE)); fi
        [ -n "$USERDATA_BYTES" ] || die "Could not read physical userdata partition size (raw='$RAW_SIZE')."
        MAX_INITIAL_USERDATA_BYTES=$((3 * 1024 * 1024 * 1024))
        [ "$USERDATA_BYTES" -le "$MAX_INITIAL_USERDATA_BYTES" ] || USERDATA_BYTES="$MAX_INITIAL_USERDATA_BYTES"
    fi

    rm -f "$USERDATA_IMG"
    if [ "$USERDATA_FSTYPE" = "f2fs" ]; then
        # Fail closed: never build ext4 on an f2fs device.
        if [ "$DRY_RUN" = true ]; then
            warn "DRY-RUN f2fs payload would require mkfs.f2fs; no device write and no evidence."
            : > "$USERDATA_IMG"
        else
            command -v mkfs.f2fs >/dev/null 2>&1 || die "Device userdata is f2fs but mkfs.f2fs is unavailable. Install f2fs-tools; refusing ext4 fallback."
            mkfs.f2fs -f -L LRDDATA -d "$USERDATA_STAGE" "$USERDATA_IMG" "$((USERDATA_BYTES / 4096))" || \
                die "mkfs.f2fs could not build the f2fs userdata payload; refusing ext4 fallback."
        fi
    else
        command -v mke2fs >/dev/null 2>&1 || die "mke2fs is required to build the ext4 userdata payload."
        mke2fs -q -t ext4 -b 4096 -L LRDDATA -d "$USERDATA_STAGE" \
            "$USERDATA_IMG" "$((USERDATA_BYTES / 4096))"
    fi
    ok "userdata payload (${USERDATA_FSTYPE}): ${USERDATA_IMG} (root-${SLOT}.img)"
    CLEANUP_DIRS+=("$USERDATA_STAGE" "$USERDATA_IMG")
elif [ -z "$ROOTFS_IMG" ]; then
    warn "No rootfs image found; this flash writes the bootchain only (NON-EVIDENCE in dry-run)."
else
    warn "Rootfs verified (${ROOTFS_IMG}); skipping userdata payload build without --wipe-userdata."
fi

# ---------------------------------------------------------------------------
# 7. Execute the write. Interactive confirmation is mandatory in real mode.
# ---------------------------------------------------------------------------
say "[3/5] Executing factory flashing sequence..."
if [ "$DRY_RUN" = false ]; then
    [ -t 0 ] || die "Interactive confirmation requires a TTY; --force cannot bypass it."
    echo -e "${YELLOW}${BOLD}WARNING:${NC} This will overwrite slot _${SLOT} on ${CODENAME}."
    read -rp "Proceed with flashing? [y/N]: " confirm
    [[ "$confirm" =~ ^[Yy]$ ]] || die "Flashing aborted by user."
else
    warn "DRY-RUN: the 'fastboot' lines below are SIMULATED and are NON-EVIDENCE."
fi

run_fb() {
    if [ "$DRY_RUN" = true ]; then
        echo -e "    ${CYAN}[DRY-RUN fastboot / NON-EVIDENCE]${NC} $*"
    else
        fastboot "$@"
    fi
}

FLASH_SLOTS=("$SLOT")
[ "$BOTH_SLOTS" = true ] && FLASH_SLOTS=("a" "b")
for fs in "${FLASH_SLOTS[@]}"; do
    say "Flashing boot_${fs} (Halium GKI kernel + deterministic ramdisk)..."
    run_fb flash "boot_${fs}" "$BOOT_IMG"
    say "Flashing vendor_boot_${fs} (MT6789 DTB + Alpha JDI panel module)..."
    run_fb flash "vendor_boot_${fs}" "$VENDOR_BOOT_IMG"
    say "Flashing vbmeta_${fs} (signed AVB descriptors)..."
    run_fb flash "vbmeta_${fs}" "$VBMETA_IMG"
done

if [ -n "$USERDATA_IMG" ] && [ "$WIPE_USERDATA" = true ]; then
    if [ "$DRY_RUN" = false ]; then
        warn "This ERASES all user data on ${CODENAME} to install root-${SLOT}.img."
        read -rp "Type 'WIPE' to continue: " confirm
        [ "$confirm" = "WIPE" ] || die "Userdata install aborted."
    fi
    if [ "$USERDATA_FSTYPE" = "f2fs" ]; then
        say "Formatting userdata as f2fs before flashing the f2fs payload..."
        run_fb format:f2fs userdata
    fi
    say "Flashing userdata with root-${SLOT}.img (Halium initramfs root)..."
    run_fb erase userdata
    run_fb flash userdata "$USERDATA_IMG"
elif [ -n "$USERDATA_IMG" ]; then
    warn "Rootfs payload built but NOT flashed. Pass --wipe-userdata to install it."
fi

# The freshly written slot is UNVERIFIED until it boots successfully. Never
# switch the active slot or clear misc without independent proof for this hash.
BOOT_SHA=$(sha256sum "$BOOT_IMG" | awk '{print $1}')
if [ "$SET_ACTIVE_AFTER_VERIFY" = true ]; then
    PROOF="${LRD_VERIFIED_BOOT_PROOF:-}"
    [ -n "$PROOF" ] && [ -f "$PROOF" ] || die "--set-active-after-verify requires LRD_VERIFIED_BOOT_PROOF (a successful-boot proof file)."
    grep -q "$BOOT_SHA" "$PROOF" || die "Verified-boot proof does not bind boot image SHA-256 $BOOT_SHA."
    [ "$(PF_VALUE FALLBACK_VERIFIED)" = "1" ] || die "Fallback slot is not verified; refusing set_active."
    say "Verified-boot proof binds $BOOT_SHA; activating slot _${SLOT}..."
    run_fb set_active "${SLOT}"
    say "Clearing misc only after verified boot..."
    run_fb erase misc
else
    warn "Slot _${SLOT} is now written but UNVERIFIED. Active slot is left unchanged and misc is NOT cleared."
    say "To test: 'fastboot set_active ${SLOT} && fastboot reboot' — only after adb/dmesg proves this exact boot hash boots."
fi

ok "[4/5] Image-write sequence completed. This is NOT evidence of a working OS."

echo -e "\n${YELLOW}${BOLD}======================================================================${NC}"
echo -e "${YELLOW}   LibreMobile images written to slot _${SLOT} on ${CODENAME}.              ${NC}"
echo -e "${YELLOW}   Boot success has NOT been verified by this script.                   ${NC}"
echo -e "${YELLOW}======================================================================${NC}"
echo "Boot image SHA-256 (bind your boot proof to this): $BOOT_SHA"
if [ "$DRY_RUN" = true ]; then
    warn "DRY-RUN: every line above is a simulation and is NON-EVIDENCE."
fi
if [ -n "$GENERATED_LRD_PW" ]; then
    echo ""
    echo "First-boot credentials (applied once onto userdata):"
    echo "    Username: lrd"
    echo "    Password: ${GENERATED_LRD_PW}"
fi
echo ""
echo "Emergency Rollback (MediaTek MT6789 BROM):"
echo "    If device fails to boot, run:"
echo "    ./scripts/mtk-brom-recovery.sh restore-stock ${CODENAME}"
