#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 46 (wire FDE via lrd-crypt, active by default).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/46"
mkdir -p "$EVIDENCE_DIR"
TMP="$(mktemp -d /tmp/lrd-step46-XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

{
    printf '# Step 46 check — FDE wired via lrd-crypt (initramfs, installer default, live dmsetup ls)\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    echo "--- Check 1: lrd-install enables LUKS2 FDE by default ---"
    dry_out=$(bash "${REPO_ROOT}/os/install/lrd-install" --dry-run --disk /dev/sda --layout single --recovery 1 --source "$REPO_ROOT/os" 2>&1 || true)
    echo "$dry_out"
    echo "$dry_out" | grep -q 'LUKS2 Crypt:  yes'

    set +e
    auto_out=$(bash "${REPO_ROOT}/os/install/lrd-install" --dry-run --auto --disk /dev/sda 2>&1)
    auto_rc=$?
    set -e
    echo "auto without password rc=$auto_rc ($auto_out)"
    [ "$auto_rc" -ne 0 ]

    echo "--- Check 2: os/initramfs/build-initramfs stages lrd-crypt, dmsetup, cryptsetup, bash, env ---"
    mkdir -p "$TMP/mods"
    : > "$TMP/mods/modules.dep"
    : > "$TMP/mods/modules.alias"
    : > "$TMP/mods/modules.builtin"
    OUT="$TMP/initramfs-out" MODDIR="$TMP/mods" LRD_VERITY_KEYS="${REPO_ROOT}/keys" \
        bash "${REPO_ROOT}/os/initramfs/build-initramfs" >/dev/null
    [ -x "$TMP/initramfs-out/sbin/lrd-crypt" ]
    [ -x "$TMP/initramfs-out/sbin/lrd-crypt-policy" ]
    [ -e "$TMP/initramfs-out/sbin/dmsetup" ]
    [ -e "$TMP/initramfs-out/sbin/cryptsetup" ]
    [ -e "$TMP/initramfs-out/sbin/veritysetup" ]
    [ -e "$TMP/initramfs-out/sbin/bash" ] || [ -e "$TMP/initramfs-out/bin/bash" ]
    [ -e "$TMP/initramfs-out/usr/bin/env" ]
    grep -q '/sbin/lrd-crypt open-data' "${REPO_ROOT}/os/initramfs/init"
    grep -q '"dataCrypt":"\$DATA_CRYPT"' "${REPO_ROOT}/os/initramfs/init"
    echo "initramfs contains lrd-crypt + dmsetup + cryptsetup + FDE init wiring."

    echo "--- Check 3: lrd-crypt syntax and rootfs staging ---"
    bash -n "${REPO_ROOT}/os/crypt/lrd-crypt"
    grep -q 'lrd-crypt' "${REPO_ROOT}/scripts/build-reproducible-rootfs.sh"
    grep -q 'lrd-crypt' "${REPO_ROOT}/os/build/02-overlay.sh"

    echo "--- Check 4: live QEMU kernel FDE format-data / open-data / dmsetup ls verification ---"
    truncate -s 48M "$TMP/data-fde.img"
    printf 'SovFdePass!2026' > "$TMP/pass.txt"
    printf 'WrongPass!9999' > "$TMP/wrong.txt"
    LRD_LUKS_MEMORY=8192 LRD_LUKS_PARALLEL=1 bash "${REPO_ROOT}/os/crypt/lrd-crypt" format-data \
        "$TMP/data-fde.img" --passphrase-file "$TMP/pass.txt" --no-mkfs >/dev/null
    cryptsetup isLuks "$TMP/data-fde.img"
    echo "Host LUKS2 header verified on data-fde.img"

    cat > "$TMP/vm-46.sh" <<'EOS'
#!/bin/bash
set -euo pipefail
exec > /dev/ttyS0 2>&1
echo "=== STEP46_QEMU_BEGIN ==="
printf 'SovFdePass!2026' > /tmp/pass.txt
printf 'WrongPass!9999' > /tmp/wrong.txt

if /usr/local/bin/lrd-crypt open-data /dev/vdb lrd-data --passphrase-file /tmp/wrong.txt 2>/dev/null; then
  echo "ERROR: wrong passphrase unlocked LUKS2!"
  exit 1
fi
echo "wrong passphrase rejected (fail-closed)"

/usr/local/bin/lrd-crypt open-data /dev/vdb lrd-data --passphrase-file /tmp/pass.txt
dmsetup ls
dmsetup ls --target crypt | grep -q '^lrd-data'
mkfs.ext4 -q -F -L LRD-DATA /dev/mapper/lrd-data
mkdir -p /mnt/fde-data
mount /dev/mapper/lrd-data /mnt/fde-data
echo "fde-active-ok" > /mnt/fde-data/probe.txt
sync
umount /mnt/fde-data
/usr/local/bin/lrd-crypt close-data lrd-data

echo "STEP46_QEMU_PASS"
echo "=== STEP46_QEMU_END ==="
systemctl poweroff --force --force || poweroff -f
EOS
    chmod 0755 "$TMP/vm-46.sh"
    serial_out="$(bash "${REPO_ROOT}/scripts/qemu-baremetal-exec.sh" \
        --script "$TMP/vm-46.sh" --bin "${REPO_ROOT}/os/crypt/lrd-crypt" --drive "$TMP/data-fde.img" --timeout 60)"
    echo "$serial_out" | sed -n '/=== STEP46_QEMU_BEGIN ===/,/=== STEP46_QEMU_END ===/p'
    echo "$serial_out" | grep -q 'lrd-data'
    echo "$serial_out" | grep -q 'STEP46_QEMU_PASS'

    echo ""
    echo "PASS: FDE wired via lrd-crypt (default enabled in lrd-install, staged in initramfs & rootfs, dmsetup ls verified in QEMU)."
} | tee "${EVIDENCE_DIR}/check.txt"
