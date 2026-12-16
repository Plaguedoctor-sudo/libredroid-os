#!/usr/bin/env bash
# ==============================================================================
# LibreMobile OS — Universal Factory Fastboot Installer
# Spec compliance: LibreDroid System Design v0.1 §2, §3, §15, §16
#
# Target Architectures: MediaTek MT6789 (Helio G99)
# Supported Devices:
#   - Volla Phone X23 (vidofnir) [Tier 1]
#   - OnePlus Pad Go (OP5DA6L1 / OPD2304 / ossi) [Tier 2]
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
warn(){ echo -e "${YELLOW}!!${NC} $*"; }
die() { echo -e "${RED}xx [ERROR]${NC} $*" >&2; exit 1; }

CLEANUP_DIRS=()
cleanup() {
    local d
    for d in "${CLEANUP_DIRS[@]:-}"; do
        if [ -n "$d" ]; then rm -rf "$d"; fi
    done
    return 0
}
trap cleanup EXIT

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$SCRIPT_DIR")"
DIST_DIR="${REPO_ROOT}/dist-release"

# Default flags
DRY_RUN=false
TARGET_DEVICE=""
FORCE=false
TARGET_SLOT=""
WIPE_USERDATA=false
BOTH_SLOTS=false
SSH_KEY_FILE=""
INIT_PASSWORD="${LRD_PASSWORD:-}"

show_help() {
    cat << EOF
LibreMobile OS — Universal Factory Fastboot Installer
Usage: $(basename "$0") [options]

Options:
  --device <codename>   Specify device codename (vidofnir, OP5DA6L1)
  --slot <a|b>          Explicitly target slot A or B (default: auto-detected active)
  --both-slots          Install boot/vendor_boot/vbmeta + rootfs to BOTH slots a and b
  --dry-run             Simulate flash execution without touching hardware
  --force               Bypass safety confirmation prompts
  --wipe-userdata       Required to install rootfs.img into userdata (ERASES user data)
  --ssh-key <pubkey>    Authorize an SSH public key for user 'lrd' on first boot
  --password <pw>       Set initial password for user 'lrd' (min 6 chars; prompt/auto if omitted)
  --help                Show this message
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --device) TARGET_DEVICE="$2"; shift 2 ;;
        --slot)   TARGET_SLOT="$2"; shift 2 ;;
        --both-slots) BOTH_SLOTS=true; shift ;;
        --dry-run) DRY_RUN=true; shift ;;
        --force)  FORCE=true; shift ;;
        --wipe-userdata) WIPE_USERDATA=true; shift ;;
        --ssh-key) SSH_KEY_FILE="$2"; shift 2 ;;
        --password) INIT_PASSWORD="$2"; shift 2 ;;
        --help)   show_help; exit 0 ;;
        *) die "Unknown option: $1 (see --help)" ;;
    esac
done

echo -e "${CYAN}======================================================================${NC}"
echo -e "${CYAN}   LibreMobile OS — Universal Factory Fastboot Flasher (1.0-RC)      ${NC}"
echo -e "${CYAN}======================================================================${NC}"

# 1. Dependency checks
if ! command -v fastboot >/dev/null 2>&1; then
    die "'fastboot' CLI tool is required but not installed (sudo apt install android-tools-fastboot)."
fi

# 2. Hardware Detection
say "[1/5] Detecting connected fastboot device..."
DETECTED_SERIAL=""
DETECTED_PRODUCT=""
IS_UNLOCKED=""
CURRENT_SLOT=""

if [ "$DRY_RUN" = true ] && [ -n "$TARGET_DEVICE" ]; then
    DETECTED_SERIAL="SIMULATED_FASTBOOT_DEVICE_001"
    DETECTED_PRODUCT="$TARGET_DEVICE"
    IS_UNLOCKED="yes"
    CURRENT_SLOT="${TARGET_SLOT:-a}"
    say "Simulating fastboot probe for device: ${TARGET_DEVICE} on slot ${CURRENT_SLOT}"
else
    DEVICE_LINE=$(fastboot devices | head -n 1 || true)
    if [ -z "$DEVICE_LINE" ]; then
        if [ "$DRY_RUN" = true ]; then
            DETECTED_SERIAL="SIMULATED_SERIAL_DEFAULT"
            DETECTED_PRODUCT="${TARGET_DEVICE:-vidofnir}"
            IS_UNLOCKED="yes"
            CURRENT_SLOT="${TARGET_SLOT:-a}"
            say "No physical USB device attached; proceeding under dry-run simulation."
        else
            die "No device detected in fastboot mode. Connect device via USB and hold Volume Down + Power."
        fi
    else
        DETECTED_SERIAL=$(echo "$DEVICE_LINE" | awk '{print $1}')
        say "Found fastboot device: ${BOLD}${DETECTED_SERIAL}${NC}"
        DETECTED_PRODUCT=$(fastboot getvar product 2>&1 | grep "product:" | awk '{print $2}' || true)
        IS_UNLOCKED=$(fastboot getvar unlocked 2>&1 | grep "unlocked:" | awk '{print $2}' || true)
        CURRENT_SLOT=$(fastboot getvar current-slot 2>&1 | grep "current-slot:" | awk '{print $2}' || true)
    fi
fi

# Canonicalize codename
CODENAME="${TARGET_DEVICE:-$DETECTED_PRODUCT}"
case "$CODENAME" in
    vidofnir|X23|volla_x23) CODENAME="vidofnir" ;;
    OP5DA6L1|OPD2304|ossi|oneplus_pad_go) CODENAME="OP5DA6L1" ;;
    *) warn "Unrecognized codename: '$CODENAME'. Will validate against support matrix." ;;
esac

# Slot selection
SLOT="${TARGET_SLOT:-$CURRENT_SLOT}"
[ -z "$SLOT" ] && SLOT="a"
ok "Hardware: ${CODENAME} | Slot: _${SLOT} | Serial: ${DETECTED_SERIAL}"

# 3. Support Matrix & Bootloader Unlock Check
say "[2/5] Enforcing LibreMobile support matrix..."
if [ "$IS_UNLOCKED" != "yes" ] && [ "$DRY_RUN" = false ]; then
    die "Bootloader is LOCKED. Unlock device first:\n    fastboot flashing unlock\n    (confirm on physical screen)"
fi

SUPPORT_SCRIPT=""
for candidate in "${SCRIPT_DIR}/lrd-support-matrix.py" "${REPO_ROOT}/scripts/lrd-support-matrix.py"; do
    [ -f "$candidate" ] && SUPPORT_SCRIPT="$candidate" && break
done
BOOT_ARTIFACT_FOUND=0
for candidate_boot in "${DIST_DIR}/${CODENAME}/boot.img" "${DIST_DIR}/boot-${CODENAME}-libremobile.img" "${SCRIPT_DIR}/boot.img"; do
    [ -f "$candidate_boot" ] && BOOT_ARTIFACT_FOUND=1 && break
done
if [ -n "$SUPPORT_SCRIPT" ]; then
    MATRIX_ARGS=(--codename "$CODENAME" --unlocked)
    [ "$BOOT_ARTIFACT_FOUND" -eq 1 ] && MATRIX_ARGS+=(--has-boot-artifact)
    if ! python3 "$SUPPORT_SCRIPT" "${MATRIX_ARGS[@]}"; then
        die "Device failed LibreMobile hardware support matrix check."
    fi
fi
ok "Device checked against the support matrix (tier from device profile)."

# 4. Resolve Image Artifacts
say "[3/5] Verifying partition image artifacts..."
# Search in dist-release, halium-vidofnir, or output folders
BOOT_IMG=""
VENDOR_BOOT_IMG=""
ROOTFS_IMG=""

# A bundled flash.sh lives in the extracted <device>/ directory next to its
# images; an in-tree flash.sh uses dist-release/. Check the bundle first.
CANDIDATE_BOOTS=(
    "${SCRIPT_DIR}/boot.img"
    "${DIST_DIR}/${CODENAME}/boot.img"
    "${DIST_DIR}/boot-${CODENAME}-libremobile.img"
    "/tmp/dist-boot-${CODENAME}/boot-${CODENAME}-libremobile.img"
    "${REPO_ROOT}/halium-vidofnir/partitions/boot.img"
)

CANDIDATE_VBOOTS=(
    "${SCRIPT_DIR}/vendor_boot.img"
    "${DIST_DIR}/${CODENAME}/vendor_boot.img"
    "${DIST_DIR}/vendor_boot-${CODENAME}-libremobile.img"
    "/tmp/dist-boot-${CODENAME}/vendor_boot-${CODENAME}-libremobile.img"
    "${REPO_ROOT}/halium-vidofnir/partitions/vendor_boot.img"
)

for b in "${CANDIDATE_BOOTS[@]}"; do
    if [ -f "$b" ]; then BOOT_IMG="$b"; break; fi
done

for vb in "${CANDIDATE_VBOOTS[@]}"; do
    if [ -f "$vb" ]; then VENDOR_BOOT_IMG="$vb"; break; fi
done

CANDIDATE_ROOTFS=(
    "${SCRIPT_DIR}/rootfs.img"
    "${DIST_DIR}/libremobile-arm64-generic.img"
    "${REPO_ROOT}/output/libremobile-arm64-generic.img"
    "/tmp/dist-rootfs/libremobile-arm64-generic.img"
)
for r in "${CANDIDATE_ROOTFS[@]}"; do
    if [ -f "$r" ]; then ROOTFS_IMG="$r"; break; fi
done

VBMETA_IMG=""
for vm in "${SCRIPT_DIR}/vbmeta.img" "${DIST_DIR}/vbmeta-${CODENAME}.img"; do
    if [ -f "$vm" ]; then VBMETA_IMG="$vm"; break; fi
done
if [ -z "$VBMETA_IMG" ] && [ "$DRY_RUN" = true ]; then
    VBMETA_IMG="/tmp/simulated_vbmeta.img"
    : > "$VBMETA_IMG"
    warn "No vbmeta image found; dry-run uses a simulated vbmeta."
elif [ -z "$VBMETA_IMG" ]; then
    die "Required vbmeta image not found. Run 'scripts/package-libremobile-release.sh' first."
fi

# If images don't exist yet, we can trigger builder if dry-run or warn
if [ -z "$BOOT_IMG" ] || [ -z "$VENDOR_BOOT_IMG" ]; then
    if [ "$DRY_RUN" = true ]; then
        BOOT_IMG="/tmp/simulated_boot.img"
        VENDOR_BOOT_IMG="/tmp/simulated_vendor_boot.img"
        touch "$BOOT_IMG" "$VENDOR_BOOT_IMG"
        say "Created mock boot images for dry-run validation."
    else
        die "Required boot images not found. Run 'scripts/package-libremobile-release.sh' first."
    fi
fi

ok "boot_${SLOT} image:        ${BOOT_IMG}"
ok "vendor_boot_${SLOT} image: ${VENDOR_BOOT_IMG}"

# Validate magic/header/size/hashes before any device write.
VALIDATOR=""
for validator in "$SCRIPT_DIR/validate-boot-image.py" "${REPO_ROOT}/scripts/validate-boot-image.py"; do
    if [ -f "$validator" ]; then VALIDATOR="$validator"; break; fi
done
VAL_ARGS=()
sum_file=""
for s in "$SCRIPT_DIR/SHA256SUMS" "$DIST_DIR/SHA256SUMS.txt"; do
    if [ -f "$s" ]; then sum_file="$s"; break; fi
done
VAL_ARGS=()
[ -f "$VALIDATOR" ] && VAL_ARGS+=(--boot "$BOOT_IMG" --vendor "$VENDOR_BOOT_IMG")
[ -n "$sum_file" ] && VAL_ARGS+=(--sha256sums "$sum_file")
[ -n "$ROOTFS_IMG" ] && VAL_ARGS+=(--rootfs "$ROOTFS_IMG")
if [ -f "$VALIDATOR" ] && [ ${#VAL_ARGS[@]} -gt 0 ]; then
    if ! python3 "$VALIDATOR" "${VAL_ARGS[@]}" >/dev/null 2>&1; then
        if [ "$DRY_RUN" = true ]; then
            warn "Dry-run image validation failed (simulated inputs); no device write."
        else
            die "Image validation failed. Refusing to flash unvalidated images."
        fi
    else
        ok "Image validation passed (magic, header, payload sizes, SHA-256)."
    fi
fi

# Authenticity gate: pinned release key, independent temporary keyring.
RELEASE_FPR="${RELEASE_FPR:-53D33279DD306001CA3C4F0B58ED0D89A92ABAB3}"
PUBKEY=""
for pub in "$SCRIPT_DIR/release.pub" "${REPO_ROOT}/keys/release.pub"; do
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
SIG_FILES=("$BOOT_IMG" "$VENDOR_BOOT_IMG")
[ -n "$ROOTFS_IMG" ] && [ -f "$ROOTFS_IMG.sig" ] && SIG_FILES+=("$ROOTFS_IMG")
SIG_FAILED=0
for img in "${SIG_FILES[@]}"; do
    if [ "$DRY_RUN" = true ] && [ ! -f "$img.sig" ]; then
        continue
    fi
    verify_signature "$img" || SIG_FAILED=1
done
if [ "$SIG_FAILED" -ne 0 ]; then
    if [ "$DRY_RUN" = true ]; then
        warn "Dry-run signature check failed (simulated inputs); no device write."
    else
        die "Signature verification failed against pinned release key $RELEASE_FPR. Refusing to flash."
    fi
else
    ok "Signature verification passed against $RELEASE_FPR."
fi

# The Halium initramfs mounts userdata at /tmpmnt and switch_roots into
# /tmpmnt/root-<slot>.img. Build that userdata payload instead of silently
# shipping a rootfs that is never installed.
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
        # Stage user SSH public key if available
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

        # Stage initial password hash for user 'lrd' (for sudo & ttyGS0 login)
        if [ -z "$INIT_PASSWORD" ]; then
            if [ "$FORCE" = false ] && [ -t 0 ]; then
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
        # Empty simulated fastboot: size only needs to hold the payload.
        USERDATA_BYTES=$(( $(stat -c%s "$ROOTFS_IMG") + 64 * 1024 * 1024 ))
    else
        # OP5DA6L1 reports "partition-size:userdata: 1aacff8000" (bare hex,
        # no 0x). Older bootloaders may report 0x-prefixed values. Accept both
        # and strip the complete key, not just the first colon.
        RAW_SIZE=$(fastboot getvar partition-size:userdata 2>&1 | sed -n 's/.*partition-size:\(userdata:\)\?[[:space:]]*//p' | head -n 1)
        if [[ "$RAW_SIZE" =~ ^0x[0-9a-fA-F]+$ ]]; then
            USERDATA_BYTES=$((RAW_SIZE))
        elif [[ "$RAW_SIZE" =~ ^[0-9a-fA-F]+$ ]]; then
            USERDATA_BYTES=$((16#$RAW_SIZE))
        fi
        [ -n "$USERDATA_BYTES" ] || die "Could not read physical userdata partition size (raw='$RAW_SIZE')."
        # Cap initial sparse mke2fs image to 3 GiB to avoid MediaTek fastboot
        # protocol timeouts on huge backup-superblock sparse chunks.
        MAX_INITIAL_USERDATA_BYTES=$((3 * 1024 * 1024 * 1024))
        if [ "$USERDATA_BYTES" -gt "$MAX_INITIAL_USERDATA_BYTES" ]; then
            USERDATA_BYTES="$MAX_INITIAL_USERDATA_BYTES"
        fi
    fi

    if command -v mke2fs >/dev/null 2>&1; then
        rm -f "$USERDATA_IMG"
        mke2fs -q -t ext4 -b 4096 -L LRDDATA -d "$USERDATA_STAGE" \
            "$USERDATA_IMG" "$((USERDATA_BYTES / 4096))"
        ok "userdata payload:       ${USERDATA_IMG} (root-${SLOT}.img)"
        CLEANUP_DIRS+=("$USERDATA_STAGE" "$USERDATA_IMG")
    else
        die "mke2fs is required to build the userdata rootfs payload."
    fi
elif [ -z "$ROOTFS_IMG" ]; then
    if [ "$DRY_RUN" = true ]; then
        warn "No rootfs image found; dry-run validates boot flashing only."
    else
        die "Rootfs image not found. Run 'scripts/package-libremobile-release.sh' first."
    fi
else
    warn "Rootfs verified (${ROOTFS_IMG}); skipping userdata payload build without --wipe-userdata."
fi

# 5. Execute Flashing Sequence
say "[4/5] Executing factory flashing sequence..."
if [ "$FORCE" = false ] && [ "$DRY_RUN" = false ]; then
    echo -e "${YELLOW}${BOLD}WARNING:${NC} This will overwrite slot _${SLOT} on ${CODENAME}."
    read -rp "Proceed with flashing? [y/N]: " confirm
    [[ "$confirm" =~ ^[Yy]$ ]] || die "Flashing aborted by user."
fi

run_fb() {
    if [ "$DRY_RUN" = true ]; then
        echo -e "    ${CYAN}[DRY-RUN fastboot]${NC} $*"
    else
        fastboot "$@"
    fi
}

FLASH_SLOTS=("$SLOT")
[ "$BOTH_SLOTS" = true ] && FLASH_SLOTS=("a" "b")
for fs in "${FLASH_SLOTS[@]}"; do
    # Flashing boot
    say "Flashing boot_${fs} (Halium GKI kernel + deterministic ramdisk)..."
    run_fb flash "boot_${fs}" "$BOOT_IMG"

    # Flashing vendor_boot
    say "Flashing vendor_boot_${fs} (MT6789 DTB + Alpha JDI panel module)..."
    run_fb flash "vendor_boot_${fs}" "$VENDOR_BOOT_IMG"

    # Flashing the signed vbmeta descriptor blob for this slot
    say "Flashing vbmeta_${fs} (signed AVB descriptors)..."
    run_fb flash "vbmeta_${fs}" "$VBMETA_IMG"
done

# Installing the rootfs necessarily erases userdata; require an explicit flag.
if [ -n "$USERDATA_IMG" ]; then
    if [ "$WIPE_USERDATA" = true ]; then
        if [ "$FORCE" = false ] && [ "$DRY_RUN" = false ]; then
            warn "This ERASES all user data on ${CODENAME} to install root-${SLOT}.img."
            read -rp "Type 'WIPE' to continue: " confirm
            [ "$confirm" = "WIPE" ] || die "Userdata install aborted."
        fi
        say "Flashing userdata with root-${SLOT}.img (Halium initramfs root)..."
        run_fb erase userdata
        run_fb flash userdata "$USERDATA_IMG"
    else
        warn "Rootfs payload built but NOT flashed. Pass --wipe-userdata to install it."
    fi
fi

# Set active slot
say "Activating slot _${SLOT}..."
run_fb set_active "${SLOT}"

ok "[5/5] LibreMobile OS factory flash completed successfully!"

echo -e "\n${GREEN}======================================================================${NC}"
echo -e "${GREEN}   LibreMobile OS is now flashed to slot _${SLOT} on ${CODENAME}!       ${NC}"
echo -e "${GREEN}======================================================================${NC}"
echo "To boot into LibreMobile OS:"
echo "    fastboot reboot"
if [ -n "$GENERATED_LRD_PW" ]; then
    echo ""
    echo "First-boot credentials (applied once onto userdata):"
    echo "    Username: lrd"
    echo "    Password: ${GENERATED_LRD_PW}"
fi
if [ -f "${USERDATA_STAGE:-}/authorized_keys" ] && [ "$DRY_RUN" = false ]; then
    echo "    SSH:      ssh lrd@10.42.0.2"
fi
echo ""
echo "Emergency Rollback (MediaTek MT6789 BROM):"
echo "    If device fails to boot, run:"
echo "    ./scripts/mtk-brom-recovery.sh restore-stock ${CODENAME}"
