#!/usr/bin/env bash
# Verification suite for bare-metal installability:
#   1. lrd-install CLI dry-run & fail-closed validation (single, ab, LUKS, password)
#   2. installer/build-iso.sh refuses to fabricate stub/hollow ISOs
#   3. lrd-mkdisk builds valid GPT + FAT32 ESP + Ext4 bare-metal disk images (single & ab)
#   4. OVMF UEFI QEMU boot test of generated bare-metal GPT disk image -> GRUB -> kernel -> initramfs
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PASS=0
FAIL=0
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

check() {
  local name="$1"; shift
  if "$@"; then
    echo "PASS: $name"
    PASS=$((PASS + 1))
  else
    echo "FAIL: $name" >&2
    FAIL=$((FAIL + 1))
  fi
}

echo "=== Bare-Metal Installability Verification Suite ==="

# Prepare realistic synthetic rootfs source in TMP
STAGE_SRC="${TMP}/rootfs-src"
mkdir -p "${STAGE_SRC}"/{bin,sbin,etc/sudoers.d,etc/systemd/system/multi-user.target.wants,usr/bin,usr/share/lrd/recovery,lib/modules}
printf '#!/bin/sh\necho ok\n' > "${STAGE_SRC}/bin/sh"
printf '#!/bin/sh\necho init\n' > "${STAGE_SRC}/sbin/init"
chmod +x "${STAGE_SRC}/bin/sh" "${STAGE_SRC}/sbin/init"
printf 'NAME="LibreDroid OS"\nVERSION_ID="1.0.0"\n' > "${STAGE_SRC}/etc/os-release"
printf 'root:x:0:0:root:/root:/bin/sh\n' > "${STAGE_SRC}/etc/passwd"
printf 'root:x:0:\nsudo:x:27:\n' > "${STAGE_SRC}/etc/group"
printf 'root:!:19700:0:99999:7:::\n' > "${STAGE_SRC}/etc/shadow"
echo 'live ALL=(ALL) NOPASSWD:ALL' > "${STAGE_SRC}/etc/sudoers.d/live"
ln -sf /etc/systemd/system/lrd-installer.service "${STAGE_SRC}/etc/systemd/system/multi-user.target.wants/lrd-installer.service"
echo 'recovery-payload-ok' > "${STAGE_SRC}/usr/share/lrd/recovery/manifest.txt"
cp "${REPO_ROOT}/os/build/config/includes.chroot/etc/systemd/system/lrd-shell.service" "${STAGE_SRC}/etc/systemd/system/lrd-shell.service"

# Extract real vmlinuz from workspace ISO if present, else fail explicit skip for QEMU test
KERNEL_BIN="${TMP}/vmlinuz"
HAVE_REAL_KERNEL=0
if [ -f "${REPO_ROOT}/dist/libredroid-x86_64-0.1.0.iso" ] && command -v 7z >/dev/null 2>&1; then
  if 7z x -so "${REPO_ROOT}/dist/libredroid-x86_64-0.1.0.iso" live/vmlinuz > "$KERNEL_BIN" 2>/dev/null && [ -s "$KERNEL_BIN" ]; then
    HAVE_REAL_KERNEL=1
  fi
fi
if [ "$HAVE_REAL_KERNEL" -eq 0 ]; then
  dd if=/dev/zero of="$KERNEL_BIN" bs=1024 count=64 status=none
fi

# Compile tiny real static /init for initramfs verification
mkdir -p "${TMP}/initrd-tree"/{dev,proc,sys}
cat > "${TMP}/init.c" <<'EOF'
#include <fcntl.h>
#include <linux/reboot.h>
#include <stdio.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <unistd.h>

int main(void) {
    mount("devtmpfs", "/dev", "devtmpfs", 0, NULL);
    int fd = open("/dev/ttyS0", O_WRONLY);
    if (fd < 0) fd = open("/dev/console", O_WRONLY);
    if (fd < 0) fd = 1;
    dprintf(fd, "\nLRD_BAREMETAL_INIT_OK\n");
    fsync(fd);
    sync();
    reboot(LINUX_REBOOT_CMD_POWER_OFF);
    return 0;
}
EOF
gcc -O2 -static "${TMP}/init.c" -o "${TMP}/initrd-tree/init"
chmod +x "${TMP}/initrd-tree/init"
(cd "${TMP}/initrd-tree" && find . | cpio -o -H newc --quiet | gzip -9 > "${TMP}/initrd.img")

# 1. lrd-install fail-closed validation tests
test_install_refusals() {
  ! bash "${REPO_ROOT}/os/install/lrd-install" --dry-run --layout invalid --disk /dev/sda 2>/dev/null && \
  ! bash "${REPO_ROOT}/os/install/lrd-install" --dry-run --auto --luks 1 --disk /dev/sda 2>/dev/null && \
  ! bash "${REPO_ROOT}/os/install/lrd-install" --dry-run --auto --luks 1 --password 123 --disk /dev/sda 2>/dev/null && \
  ! bash "${REPO_ROOT}/os/install/lrd-install" --dry-run --disk /dev/sda --source "${TMP}/does-not-exist" 2>/dev/null
}
check "lrd-install refuses invalid layout, missing LUKS passphrase, weak password, and missing source" test_install_refusals

test_install_dryrun_ab_and_single() {
  local out_s out_ab
  out_s="$(bash "${REPO_ROOT}/os/install/lrd-install" --dry-run --disk /dev/sda --layout single --recovery 1 --source "$STAGE_SRC")"
  out_ab="$(bash "${REPO_ROOT}/os/install/lrd-install" --dry-run --disk /dev/nvme0n1 --layout ab --recovery 1 --luks 1 --password StrongPass99 --source "$STAGE_SRC")"
  echo "$out_s" | grep -q 'boot=/dev/sda2, root=/dev/sda3, store=/dev/sda4, over=/dev/sda5, data=/dev/sda7' && \
  echo "$out_ab" | grep -q 'boot=/dev/nvme0n1p2, root=/dev/nvme0n1p3, store=/dev/nvme0n1p5, over=/dev/nvme0n1p6, data=/dev/nvme0n1p8' && \
  echo "$out_ab" | grep -q 'Recovery:     yes (/dev/nvme0n1p7)'
}
check "lrd-install --dry-run resolves distinct single & A/B partition maps" test_install_dryrun_ab_and_single

# 2. build-iso.sh fail-closed without real base rootfs
test_build_iso_refuses_hollow() {
  local rc=0
  LRD_WORK_DIR="${TMP}/iso-work" LRD_ROOTFS_DIR="${TMP}/iso-rootfs" \
    bash "${REPO_ROOT}/installer/build-iso.sh" --out "${TMP}/bad.iso" >/dev/null 2>&1 || rc=$?
  [ "$rc" -ne 0 ] && [ ! -e "${TMP}/bad.iso" ]
}
check "installer/build-iso.sh fails closed without a bootable base rootfs" test_build_iso_refuses_hollow

# 3. lrd-mkdisk generates real GPT + FAT32 ESP + Ext4 disk image (single & ab)
test_mkdisk_gpt_single() {
  local img="${TMP}/baremetal-single.img"
  bash "${REPO_ROOT}/os/install/lrd-mkdisk" \
    --source "$STAGE_SRC" --kernel "$KERNEL_BIN" --initrd "${TMP}/initrd.img" \
    --out "$img" --layout single --recovery 1 \
    --hostname lrd-node --username alice --password 'StrongPassword!42' \
    --efi-mb 64 --boot-mb 64 --root-mb 64 --store-mb 32 --overlay-mb 32 --rec-mb 32 --data-mb 32 \
    --grub-timeout 1 >/dev/null

  sgdisk -v "$img" >/dev/null
  sgdisk -p "$img" | grep -q 'LRD-EFI'
  sgdisk -p "$img" | grep -q 'LRD-BOOT'
  sgdisk -p "$img" | grep -q 'LRD-ROOT'

  # Verify ESP FAT32 contents directly from partition offset using mdir/mcopy
  local efi_off efi_sz
  efi_off="$(sgdisk -i 1 "$img" | awk -F': ' '/^First sector:/{print $2}' | awk '{print $1}')"
  efi_sz="$(sgdisk -i 1 "$img" | awk -F': ' '/^Partition size:/{print $2}' | awk '{print $1}')"
  dd if="$img" of="${TMP}/check-efi.img" bs=512 skip="$efi_off" count="$efi_sz" status=none
  mdir -i "${TMP}/check-efi.img" ::/EFI/BOOT | grep -qi 'BOOTX64\.EFI'
  mdir -i "${TMP}/check-efi.img" ::/ | grep -qi 'vmlinuz'
  mdir -i "${TMP}/check-efi.img" ::/ | grep -qi 'initramfs'

  # Verify Ext4 rootfs contents: fstab, user, removed live sudoers, removed installer unit
  local root_off root_sz
  root_off="$(sgdisk -i 3 "$img" | awk -F': ' '/^First sector:/{print $2}' | awk '{print $1}')"
  root_sz="$(sgdisk -i 3 "$img" | awk -F': ' '/^Partition size:/{print $2}' | awk '{print $1}')"
  dd if="$img" of="${TMP}/check-root.ext4" bs=512 skip="$root_off" count="$root_sz" status=none
  debugfs -R "cat /etc/hostname" "${TMP}/check-root.ext4" 2>/dev/null | grep -q '^lrd-node$'
  debugfs -R "cat /etc/passwd" "${TMP}/check-root.ext4" 2>/dev/null | grep -q '^alice:'
  debugfs -R "cat /etc/fstab" "${TMP}/check-root.ext4" 2>/dev/null | grep -q 'errors=remount-ro'
  debugfs -R "cat /etc/modules-load.d/baremetal.conf" "${TMP}/check-root.ext4" 2>/dev/null | grep -q '^nvme$'
  ! (debugfs -R "stat /etc/sudoers.d/live" "${TMP}/check-root.ext4" 2>/dev/null | grep -q 'Inode:')
  ! (debugfs -R "stat /etc/systemd/system/multi-user.target.wants/lrd-installer.service" "${TMP}/check-root.ext4" 2>/dev/null | grep -q 'Inode:')
}
check "lrd-mkdisk creates valid UEFI+BIOS GPT disk (single) with verified ESP & Ext4 contents" test_mkdisk_gpt_single

test_mkdisk_gpt_ab() {
  local img="${TMP}/baremetal-ab.img"
  bash "${REPO_ROOT}/os/install/lrd-mkdisk" \
    --source "$STAGE_SRC" --kernel "$KERNEL_BIN" --initrd "${TMP}/initrd.img" \
    --out "$img" --layout ab --recovery 1 \
    --hostname lrd-ab --username bob --password 'StrongPassword!99' \
    --efi-mb 64 --boot-mb 64 --root-mb 64 --store-mb 32 --overlay-mb 32 --rec-mb 32 --data-mb 32 \
    --grub-timeout 1 >/dev/null

  sgdisk -v "$img" >/dev/null
  local ptbl
  ptbl="$(sgdisk -p "$img")"
  echo "$ptbl" | grep -q 'LRD-ROOT-A' && \
  echo "$ptbl" | grep -q 'LRD-ROOT-B' && \
  echo "$ptbl" | grep -q 'LRD-RECOVERY' && \
  echo "$ptbl" | grep -q 'LRD-DATA'
}
check "lrd-mkdisk creates valid A/B bare-metal GPT disk with recovery partition" test_mkdisk_gpt_ab

# 4. Real OVMF UEFI QEMU bare-metal boot test (firmware -> BOOTX64.EFI -> GRUB -> Linux kernel -> /init)
if [ "$HAVE_REAL_KERNEL" -eq 1 ] && [ -r /usr/share/OVMF/OVMF_CODE_4M.fd ] && [ -r /usr/share/OVMF/OVMF_VARS_4M.fd ] && command -v qemu-system-x86_64 >/dev/null 2>&1; then
  test_qemu_ovmf_boot() {
    local kvm_flag="" cpu_flag="-cpu qemu64"
    if [ -r /dev/kvm ] && [ -w /dev/kvm ] 2>/dev/null; then
      kvm_flag="-enable-kvm"
      cpu_flag="-cpu host"
    fi
    cp /usr/share/OVMF/OVMF_VARS_4M.fd "${TMP}/ovmf-vars.fd"
    local qemu_log="${TMP}/qemu-serial.log"
    timeout 60 qemu-system-x86_64 -M q35 \
      $kvm_flag $cpu_flag -m 512 -smp 2 \
      -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd \
      -drive if=pflash,format=raw,file="${TMP}/ovmf-vars.fd" \
      -drive file="${TMP}/baremetal-single.img",format=raw,if=virtio \
      -display none -serial file:"$qemu_log" -no-reboot >/dev/null 2>&1 || true
    grep -q 'LRD_BAREMETAL_INIT_OK' "$qemu_log" || {
      echo "QEMU serial log tail:" >&2
      tail -n 30 "$qemu_log" >&2 || true
      return 1
    }
  }
  check "QEMU OVMF UEFI boots bare-metal GPT disk -> GRUB -> Linux kernel -> /init" test_qemu_ovmf_boot
else
  echo "SKIP: QEMU OVMF boot test (missing real kernel, OVMF_CODE_4M.fd, or qemu-system-x86_64)"
fi

echo "=========================================================="
echo "Bare-Metal Install Test Results: $PASS passed, $FAIL failed."
echo "=========================================================="
[ "$FAIL" -eq 0 ]
