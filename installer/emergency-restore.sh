#!/usr/bin/env bash
# ==============================================================================
# LibreDroid OS — Emergency Stock Rollback (explicit, device-aware)
# Restores stock boot partitions from a local verified backup and switches to
# the inactive slot. Recovery is only as good as the backup supplied by the owner.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEVICE="${1:-OP5DA6L1}"
DRY_RUN=0
[ "${2:-}" = "--dry-run" ] && DRY_RUN=1

say() { printf ':: %s\n' "$*"; }
die() { printf 'xx %s\n' "$*" >&2; exit 1; }

if ! command -v fastboot >/dev/null 2>&1 && [ "$DRY_RUN" -eq 0 ]; then
    die "fastboot binary required."
fi

case "$DEVICE" in
    vidofnir|X23|volla_x23) DEVICE="vidofnir" ;;
    OP5DA6L1|OPD2304|ossi) DEVICE="OP5DA6L1" ;;
    *) die "Unknown device: $DEVICE" ;;
esac

VIEW_DIR="/tmp/lrd_restore_view_$$"
cleanup() { rm -rf "$VIEW_DIR"; }
trap cleanup EXIT

STOCK_DIR=$(python3 "$REPO_ROOT/halium-vidofnir/firmware_sources.py" "$DEVICE" --view "$VIEW_DIR") || \
    die "No local verified stock backup for $DEVICE (see resolver output)."
say "Verified backup source: $STOCK_DIR"

if [ "$DRY_RUN" -eq 1 ]; then
    CURRENT="${LRD_DRY_SLOT:-a}"
    say "DRY-RUN: no device writes."
else
    CURRENT=$(fastboot getvar current-slot 2>&1 | sed -n 's/.*current-slot:[[:space:]]*//p' | head -n 1)
    [ -n "$CURRENT" ] || die "Could not read current slot."
fi
case "$CURRENT" in
    a|_) TARGET="b" ;;
    b) TARGET="a" ;;
    *) die "Unexpected slot value: $CURRENT" ;;
esac
say "Active slot: $CURRENT -> rollback target slot: $TARGET"

fb() {
    if [ "$DRY_RUN" -eq 1 ]; then
        say "[DRY-RUN fastboot] $*"
    else
        fastboot "$@"
    fi
}

for part in boot vendor_boot vbmeta dtbo; do
    image="$STOCK_DIR/${part}.img"
    [ -s "$image" ] || die "Missing verified stock image: $image"
    fb flash "${part}_${TARGET}" "$image"
done

fb set_active "$TARGET"
fb reboot
say "Rollback targeted slot $TARGET. Verify the device boots stock Android before using it."
