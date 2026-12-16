#!/usr/bin/env bash
# Shared bare-metal target filesystem configuration helpers for lrd-install and lrd-mkdisk.
# SPDX-License-Identifier: GPL-3.0-or-later

lrd_part_dev() {
  local dev="$1" num="$2"
  if [[ "$dev" =~ [0-9]$ ]]; then
    echo "${dev}p${num}"
  else
    echo "${dev}${num}"
  fi
}

lrd_validate_username() {
  local u="$1"
  [[ "$u" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || return 1
  [ "$u" != "root" ] || return 1
}

lrd_validate_hostname() {
  local h="$1"
  [[ "$h" =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]{0,62}$ ]]
}

lrd_validate_password() {
  local pw="$1"
  [ "${#pw}" -ge 6 ] || { echo "xx password rejected: minimum length is 6 characters" >&2; return 1; }
  case "$pw" in
    123456|1234567|12345678|000000|111111|password|qwerty|admin|libredroid)
      echo "xx password rejected: trivial or common password" >&2
      return 1 ;;
  esac
  if command -v cracklib-check >/dev/null 2>&1; then
    local res
    res="$(printf '%s\n' "$pw" | cracklib-check 2>/dev/null || true)"
    if [ -n "$res" ] && echo "$res" | grep -qv ': OK$'; then
      echo "xx password rejected by quality policy ($res)" >&2
      return 1
    fi
  fi
  return 0
}

lrd_write_identity() {
  local target="$1" host="$2" layout="$3" luks="$4" recovery="$5"
  mkdir -p "${target}/etc/lrd"
  echo "$host" > "${target}/etc/hostname"
  printf '127.0.0.1\tlocalhost\n127.0.1.1\t%s\n' "$host" > "${target}/etc/hosts"
  cat > "${target}/etc/lrd/install.info" <<EOF
LRD_INSTALLED=$(date -Is 2>/dev/null || date -u +%Y-%m-%dT%H:%M:%SZ)
LRD_LAYOUT=$layout
LRD_LUKS=$luks
LRD_RECOVERY=$recovery
EOF
}

lrd_write_fstab() {
  local target="$1" rootuuid="$2" bootuuid="$3" efiuuid="$4" storeuuid="$5" overuuid="$6" datauuid="$7" luks="$8"
  local data_opts="defaults,noatime"
  [ "$luks" = "1" ] && data_opts="defaults,noatime,x-systemd.device-timeout=30s"
  mkdir -p "${target}/etc"
  {
    echo "UUID=${rootuuid}  /          ext4  rw,noatime,errors=remount-ro 0 1"
    echo "UUID=${bootuuid}  /boot      ext4  defaults,noatime             0 2"
    echo "UUID=${efiuuid}   /boot/efi  vfat  umask=0077                   0 2"
    if [ -n "$storeuuid" ]; then echo "UUID=${storeuuid} /store     ext4  defaults,noatime,nofail      0 2"; fi
    if [ -n "$overuuid" ];  then echo "UUID=${overuuid}  /overlay   ext4  defaults,noatime,nofail      0 2"; fi
    if [ -n "$datauuid" ];  then echo "UUID=${datauuid}  /data      ext4  ${data_opts}                 0 2"; fi
    echo "tmpfs           /tmp       tmpfs defaults,nosuid,nodev,size=2G 0 0"
  } > "${target}/etc/fstab"
}

lrd_write_crypttab() {
  local target="$1" datauuidraw="$2"
  mkdir -p "${target}/etc"
  echo "lrd-data UUID=${datauuidraw} none luks,discard" > "${target}/etc/crypttab"
}

lrd_write_boot_configs() {
  local target="$1" version="$2" bootuuid="$3" rootarg="$4" rootuuid="$5" efidir="${6:-${target}/boot/efi}" bootdir="${7:-${target}/boot}" grub_timeout="${8:-5}"
  mkdir -p "${target}/etc/default" "${efidir}/loader/entries" "${bootdir}/grub" "${bootdir}/extlinux" "${efidir}/EFI/BOOT"

  cat > "${target}/etc/default/grub" <<EOF
# LibreDroid OS Default GRUB Configuration
GRUB_DEFAULT=0
GRUB_TIMEOUT=5
GRUB_DISTRIBUTOR="LibreDroid"
GRUB_CMDLINE_LINUX_DEFAULT="quiet splash console=tty1 console=ttyS0,115200n8"
GRUB_CMDLINE_LINUX="${rootarg}"
GRUB_DISABLE_OS_PROBER=false
EOF

  cat > "${efidir}/loader/loader.conf" <<EOF
default libredroid.conf
timeout 3
console-mode max
editor no
EOF

  cat > "${efidir}/loader/entries/libredroid.conf" <<EOF
title LibreDroid ${version}
linux /vmlinuz
initrd /initramfs.img
options ${rootarg} console=tty1 console=ttyS0,115200n8 quiet splash lrd.root=UUID=${rootuuid}

title LibreDroid ${version} (safe graphics nomodeset)
linux /vmlinuz
initrd /initramfs.img
options ${rootarg} console=tty1 console=ttyS0,115200n8 nomodeset

title LibreDroid ${version} (safe mode)
linux /vmlinuz
initrd /initramfs.img
options ${rootarg} console=tty1 console=ttyS0,115200n8 systemd.unit=lrd-safe.target
EOF

  cat > "${bootdir}/grub/grub.cfg" <<EOF
set default="0"
set timeout=${grub_timeout}

serial --speed=115200 --unit=0 --word=8 --parity=no --stop=1
terminal_input --append serial
terminal_output --append serial

if [ "\$grub_platform" = "efi" ]; then
    insmod efi_gop
    insmod efi_uga
fi
insmod video_bochs
insmod video_cirrus
insmod all_video
insmod font
insmod ext2
insmod part_gpt

set menu_color_normal=white/black
set menu_color_highlight=black/light-gray

menuentry "LibreDroid OS ${version}" --class os {
    search --no-floppy --fs-uuid --set=root ${bootuuid}
    linux /vmlinuz ${rootarg} console=tty1 console=ttyS0,115200n8 quiet splash
    initrd /initramfs.img
}

menuentry "LibreDroid OS ${version} (Safe Graphics - nomodeset)" --class os {
    search --no-floppy --fs-uuid --set=root ${bootuuid}
    linux /vmlinuz ${rootarg} console=tty1 console=ttyS0,115200n8 nomodeset
    initrd /initramfs.img
}

menuentry "LibreDroid OS ${version} (Safe Mode Recovery)" --class os {
    search --no-floppy --fs-uuid --set=root ${bootuuid}
    linux /vmlinuz ${rootarg} console=tty1 console=ttyS0,115200n8 systemd.unit=lrd-safe.target
    initrd /initramfs.img
}
EOF

  cp -f "${bootdir}/grub/grub.cfg" "${efidir}/EFI/BOOT/grub.cfg"

  cat > "${bootdir}/extlinux/extlinux.conf" <<EOF
timeout 20
default libredroid

label libredroid
    menu label LibreDroid OS ${version} (Mainline ARM64)
    linux /vmlinuz
    initrd /initramfs.img
    append ${rootarg} quiet splash
EOF
}

lrd_write_baremetal_hw_config() {
  local target="$1"
  mkdir -p "${target}/etc/modules-load.d" "${target}/etc/udev/rules.d" \
    "${target}/etc/NetworkManager/system-connections" "${target}/var/lib/lrd"

  cat > "${target}/etc/modules-load.d/baremetal.conf" <<'EOF'
# Core storage controllers
nvme
ahci
vmd
sd_mod
usb_storage
uas
xhci_pci
ehci_pci

# eMMC Flash & SD card controllers (laptops, convertibles, SBCs)
mmc_core
mmc_block
sdhci
sdhci_pci
sdhci_acpi

# Filesystem and device mapper
ext4
vfat
squashfs
overlay
dm_mod
dm_crypt
dm_verity

# Virtualized fallback
virtio_blk
virtio_pci
virtio_scsi
virtio_net
virtio_gpu

# Input devices & touchscreens
hid_generic
usbhid
i2c_hid
i2c_hid_acpi
i2c_designware_platform
hid_multitouch
atkbd
psmouse

# Sound
snd_hda_intel
snd_usb_audio

# Wired network
e1000e
e1000
igb
igc
r8169
tg3
alx

# Wireless network
iwlwifi
rtw88_core
rtw89_core
ath9k
ath10k_core
EOF

  cat > "${target}/etc/udev/rules.d/99-baremetal.rules" <<'EOF'
KERNEL=="card*", SUBSYSTEM=="drm", GROUP="video", MODE="0660"
KERNEL=="renderD*", SUBSYSTEM=="drm", GROUP="render", MODE="0666"
KERNEL=="event*", SUBSYSTEM=="input", GROUP="input", MODE="0660"
KERNEL=="mouse*|mice", SUBSYSTEM=="input", GROUP="input", MODE="0660"
KERNEL=="js*", SUBSYSTEM=="input", GROUP="input", MODE="0660"
KERNEL=="fb*", GROUP="video", MODE="0660"
KERNEL=="rtc0", GROUP="root", MODE="0664"
EOF

  cat > "${target}/etc/NetworkManager/system-connections/Wired-Ethernet.nmconnection" <<'EOF'
[connection]
id=Wired Ethernet
type=ethernet
autoconnect=true

[ipv4]
method=auto

[ipv6]
method=auto
EOF
  chmod 0600 "${target}/etc/NetworkManager/system-connections/Wired-Ethernet.nmconnection"
  echo "drm-atomic" > "${target}/var/lib/lrd/display.variant"
}

lrd_finalize_installed_system_users() {
  local target="$1" username="$2"
  rm -f "${target}/etc/sudoers.d/live"
  rm -f "${target}/etc/systemd/system/multi-user.target.wants/lrd-installer.service"
  if [ -f "${target}/etc/pam.d/common-password" ] && ! find "${target}/usr/lib" "${target}/lib" -name "pam_pwquality.so" 2>/dev/null | grep -q .; then
    sed -i '/pam_pwquality\.so/d' "${target}/etc/pam.d/common-password"
  fi

  mkdir -p "${target}/etc/sudoers.d"
  chmod 0750 "${target}/etc/sudoers.d"
  cat > "${target}/etc/sudoers.d/lrd-user" <<EOF
%sudo ALL=(ALL:ALL) ALL
${username} ALL=(ALL) NOPASSWD: /usr/bin/lrd-install, /usr/bin/lrd-reset, /usr/bin/systemctl, /usr/bin/journalctl, /sbin/reboot, /sbin/poweroff, /sbin/shutdown
EOF
  chmod 0440 "${target}/etc/sudoers.d/lrd-user"

  if [ -d "${target}/etc/systemd/system" ]; then
    mkdir -p "${target}/etc/systemd/system/getty@tty1.service.d" "${target}/etc/systemd/system/serial-getty@ttyS0.service.d"
    cat > "${target}/etc/systemd/system/getty@tty1.service.d/autologin.conf" <<EOF
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin ${username} --noclear %I \$TERM
EOF
    cat > "${target}/etc/systemd/system/serial-getty@ttyS0.service.d/autologin.conf" <<EOF
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin ${username} --noclear 115200 %I \$TERM
EOF
    for unit in "${target}/etc/systemd/system/lrd-shell.service" "${target}/etc/systemd/system/lrd-bridge.service"; do
      if [ -f "$unit" ]; then
        sed -i "s/^User=.*/User=${username}/" "$unit"
      fi
    done
  fi
  return 0
}
