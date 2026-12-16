#!/bin/bash
# ==============================================================================
# LibreDroid OS - Independent Universal Operating System
# Live ISO Image Builder (x86_64 UEFI + BIOS Dual Bootable)
# ==============================================================================

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_DIR="${LRD_WORK_DIR:-/tmp/libredroid-iso-build}"
ROOTFS_DIR="${LRD_ROOTFS_DIR:-/tmp/libredroid-rootfs-stage}"
ISO_NAME="${LRD_ISO_NAME:-${REPO_ROOT}/libredroid-x86_64-0.1.0.iso}"
VERSION="${LRD_VERSION:-1.0.0}"
SIGN_KEY="${LRD_SIGN_KEY:-}"
KERNEL_IMAGE="${LRD_KERNEL:-}"
INITRD_IMAGE="${LRD_INITRD:-}"

ROOTFS_BASE="${LRD_ROOTFS:-}"
ALLOW_OVERLAY_ONLY=0

# Parse command line options
usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

LibreDroid OS Live ISO Image Builder (x86_64 UEFI + BIOS Dual Bootable).

Options:
  --version <ver>      Set OS release version (default: 1.0.0)
  --out <path>         Target output ISO file path
  --rootfs <dir|sqsh>  Bootable Linux rootfs directory or SquashFS base
  --kernel <path>      Explicit path to vmlinuz kernel binary
  --initrd <path>      Explicit path to initrd.img archive
  --key <key-id>       GPG Key ID for signing the ISO checksum
  --allow-overlay-only Explicitly permit overlay-only dev stage (NOT bare-metal bootable)
  --help, -h           Show this help message
EOF
  exit 0
}

while [ $# -gt 0 ]; do
  case "$1" in
    --version) VERSION="$2"; shift 2 ;;
    --key) SIGN_KEY="$2"; shift 2 ;;
    --rootfs) ROOTFS_BASE="$2"; shift 2 ;;
    --kernel) KERNEL_IMAGE="$2"; shift 2 ;;
    --initrd) INITRD_IMAGE="$2"; shift 2 ;;
    --out) ISO_NAME="$2"; shift 2 ;;
    --allow-overlay-only) ALLOW_OVERLAY_ONLY=1; shift ;;
    --help|-h) usage ;;
    *) shift ;;
  esac
done

echo "=================================================================="
echo "  LibreDroid OS — Live ISO Image Builder (x86_64 UEFI + BIOS)"
echo "  Version: ${VERSION}"
echo "=================================================================="

# 1. Check prerequisite tools
echo "[1/6] Verifying build dependencies..."
for cmd in mksquashfs xorriso grub-mkrescue; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Error: Required tool '$cmd' is not installed."
    echo "Install via: sudo apt install squashfs-tools xorriso grub-pc-bin grub-efi-amd64-bin"
    exit 1
  fi
done

# 2. Clean previous staging directories and populate base Linux rootfs
echo "[2/6] Preparing workspace directories and base rootfs..."
rm -rf "${WORK_DIR}" "${ROOTFS_DIR}"
mkdir -p "${WORK_DIR}/boot/grub"
mkdir -p "${WORK_DIR}/live"

if [ -z "${ROOTFS_BASE}" ] && [ -d "${REPO_ROOT}/out/rootfs" ] && [ -e "${REPO_ROOT}/out/rootfs/bin/sh" ]; then
  ROOTFS_BASE="${REPO_ROOT}/out/rootfs"
fi

if [ -n "${ROOTFS_BASE}" ]; then
  if [ -d "${ROOTFS_BASE}" ]; then
    echo "Importing base rootfs tree from ${ROOTFS_BASE}..."
    mkdir -p "${ROOTFS_DIR}"
    cp -a "${ROOTFS_BASE}/." "${ROOTFS_DIR}/"
  elif [ -f "${ROOTFS_BASE}" ]; then
    command -v unsquashfs >/dev/null 2>&1 || { echo "Error: unsquashfs required for ${ROOTFS_BASE}" >&2; exit 1; }
    echo "Extracting base squashfs from ${ROOTFS_BASE}..."
    unsquashfs -f -d "${ROOTFS_DIR}" "${ROOTFS_BASE}" >/dev/null
  else
    echo "Error: specified --rootfs does not exist: ${ROOTFS_BASE}" >&2
    exit 1
  fi
elif [ "${ALLOW_OVERLAY_ONLY}" -eq 1 ]; then
  mkdir -p "${ROOTFS_DIR}"
else
  echo "Error: no bootable Linux base rootfs found (pass --rootfs <out/rootfs|base.squashfs> or run os/build/01-bootstrap.sh first)." >&2
  echo "Refusing to fabricate a hollow overlay-only ISO without /bin/sh, libc, or init." >&2
  exit 1
fi

mkdir -p "${ROOTFS_DIR}"/{opt/libredroid,etc/libredroid,usr/local/bin,usr/bin,usr/lib/lrd,proc,sys,dev,run,tmp,mnt,root,home/libredroid}
chmod 1777 "${ROOTFS_DIR}/tmp"

# 3. Build & bundle LibreDroid OS web shell and services
echo "[3/6] Staging LibreDroid web shell, Node.js bridge and installer..."
if [ ! -f "${REPO_ROOT}/dist/index.html" ]; then
  echo "Compiling LibreDroid frontend..."
  (cd "${REPO_ROOT}" && npm run build)
fi

# Copy web shell and Node.js bridge server
mkdir -p "${ROOTFS_DIR}/opt/libredroid/dist" "${ROOTFS_DIR}/opt/libredroid/ui" "${ROOTFS_DIR}/opt/libredroid/shell" \
  "${ROOTFS_DIR}/opt/libredroid/bridge" "${ROOTFS_DIR}/opt/libredroid/os/termux/backends" "${ROOTFS_DIR}/opt/libredroid/backends"
find "${REPO_ROOT}/dist" -mindepth 1 -maxdepth 1 ! -name "*.iso" -exec cp -r {} "${ROOTFS_DIR}/opt/libredroid/dist/" \;
find "${REPO_ROOT}/dist" -mindepth 1 -maxdepth 1 ! -name "*.iso" -exec cp -r {} "${ROOTFS_DIR}/opt/libredroid/ui/" \;
find "${REPO_ROOT}/dist" -mindepth 1 -maxdepth 1 ! -name "*.iso" -exec cp -r {} "${ROOTFS_DIR}/opt/libredroid/shell/" \;
if [ -f "${REPO_ROOT}/server.js" ]; then
  cp "${REPO_ROOT}/server.js" "${ROOTFS_DIR}/opt/libredroid/server.js"
  cp "${REPO_ROOT}/server.js" "${ROOTFS_DIR}/opt/libredroid/bridge/server.js"
fi
[ -d "${REPO_ROOT}/os/termux/backends" ] && cp -r "${REPO_ROOT}/os/termux/backends/." "${ROOTFS_DIR}/opt/libredroid/os/termux/backends/"
[ -d "${REPO_ROOT}/os/termux/backends" ] && cp -r "${REPO_ROOT}/os/termux/backends/." "${ROOTFS_DIR}/opt/libredroid/backends/"
[ -f "${REPO_ROOT}/package.json" ] && cp "${REPO_ROOT}/package.json" "${ROOTFS_DIR}/opt/libredroid/"

# Copy installers & tools
mkdir -p "${ROOTFS_DIR}/opt/libredroid/installer" "${ROOTFS_DIR}/opt/libredroid/bin"
cp -r "${REPO_ROOT}/installer/"* "${ROOTFS_DIR}/opt/libredroid/installer/" 2>/dev/null || true
install -Dm755 "${REPO_ROOT}/os/install/lrd-target-config.sh" "${ROOTFS_DIR}/usr/lib/lrd/lrd-target-config.sh"
for tool in lrd-install lrd-mkdisk lrd-installer lrd-provision lrd-deploy; do
  if [ -f "${REPO_ROOT}/os/install/${tool}" ]; then
    install -Dm755 "${REPO_ROOT}/os/install/${tool}" "${ROOTFS_DIR}/usr/bin/${tool}"
    install -Dm755 "${REPO_ROOT}/os/install/${tool}" "${ROOTFS_DIR}/usr/local/bin/${tool}"
  fi
done
[ -f "${REPO_ROOT}/os/account/lrd-user" ] && install -Dm755 "${REPO_ROOT}/os/account/lrd-user" "${ROOTFS_DIR}/usr/bin/lrd-user"
[ -f "${REPO_ROOT}/os/verify/lrd-verify" ] && install -Dm755 "${REPO_ROOT}/os/verify/lrd-verify" "${ROOTFS_DIR}/usr/bin/lrd-verify"
if [ -f "${REPO_ROOT}/os/desktop/lrd-doctor" ]; then
  cp "${REPO_ROOT}/os/desktop/lrd-doctor" "${ROOTFS_DIR}/usr/local/bin/lrd-doctor"
  chmod 0755 "${ROOTFS_DIR}/usr/local/bin/lrd-doctor"
fi
if [ -f "${REPO_ROOT}/os/settings/print/lrd-print" ]; then
  cp "${REPO_ROOT}/os/settings/print/lrd-print" "${ROOTFS_DIR}/usr/local/bin/lrd-print"
  chmod 0755 "${ROOTFS_DIR}/usr/local/bin/lrd-print"
fi
if [ -f "${REPO_ROOT}/os/telemetry/lrd-telemetry" ]; then
  cp "${REPO_ROOT}/os/telemetry/lrd-telemetry" "${ROOTFS_DIR}/usr/local/bin/lrd-telemetry"
  chmod 0755 "${ROOTFS_DIR}/usr/local/bin/lrd-telemetry"
fi

# Merge live-build chroot overlay files if present
CHROOT_INCLUDES="${REPO_ROOT}/os/build/config/includes.chroot"
if [ -d "${CHROOT_INCLUDES}" ]; then
  echo "Applying chroot system overlay from ${CHROOT_INCLUDES}..."
  cp -a "${CHROOT_INCLUDES}/." "${ROOTFS_DIR}/" 2>/dev/null || true
fi

# Ensure basic OS identity files exist
cat << 'EOF' > "${ROOTFS_DIR}/etc/libredroid/binder.conf"
# Binder & Ashmem kernel modules for native AOSP container runtime
binder_linux
ashmem_linux
EOF

cat << 'EOF' > "${ROOTFS_DIR}/opt/libredroid/launch-desktop.sh"
#!/bin/bash
# Starts local LibreDroid sovereign environment
set -e
echo "Starting LibreDroid Sovereign Desktop..."
cd /opt/libredroid/ui || exit 1
if command -v node >/dev/null 2>&1 && [ -f /opt/libredroid/server.js ]; then
  node /opt/libredroid/server.js &
else
  python3 -m http.server 3001 --bind 127.0.0.1 &
fi
WEB_PID=$!

# Launch Waydroid container bridge in background if available
if command -v waydroid >/dev/null 2>&1; then
  waydroid session start 2>/dev/null &
fi

# Launch Wayland display server and desktop compositor
if command -v labwc >/dev/null 2>&1; then
  export XDG_SESSION_TYPE=wayland
  export XDG_CURRENT_DESKTOP=LibreDroid
  labwc -s /opt/libredroid/launch-desktop.sh &
fi

# Launch shell in lightweight kiosk mode
CHROMIUM_FLAGS="--kiosk --app=http://127.0.0.1:3001 --ozone-platform=wayland --enable-features=UseOzonePlatform --no-first-run --force-dark-mode"
if [ -x /usr/local/bin/lrd-webview ]; then
  /usr/local/bin/lrd-webview "http://127.0.0.1:3001"
elif command -v cage >/dev/null 2>&1 && command -v chromium >/dev/null 2>&1; then
  cage -- chromium $CHROMIUM_FLAGS
elif command -v chromium >/dev/null 2>&1; then
  chromium $CHROMIUM_FLAGS
elif command -v google-chrome >/dev/null 2>&1; then
  google-chrome --kiosk --app=http://127.0.0.1:3001
elif command -v firefox >/dev/null 2>&1; then
  firefox --kiosk http://127.0.0.1:3001
fi

wait $WEB_PID
EOF
chmod +x "${ROOTFS_DIR}/opt/libredroid/launch-desktop.sh"

# 4. Generate compressed Live Root Filesystem (SquashFS)
echo "[4/6] Creating compressed live root filesystem (SquashFS)..."
mksquashfs "${ROOTFS_DIR}" "${WORK_DIR}/live/filesystem.squashfs" -comp xz -b 1048576 -noappend
printf "%s" "$(du -sx --block-size=1 "${ROOTFS_DIR}" | cut -f1)" > "${WORK_DIR}/live/filesystem.size"

# 5. Locate or verify Linux Kernel & Initrd (fail closed unless real kernel + initrd exist)
echo "[5/6] Resolving Linux kernel and live initrd..."
if [ -z "${KERNEL_IMAGE}" ] || [ ! -r "${KERNEL_IMAGE}" ]; then
  for candidate in "${ROOTFS_DIR}/boot/vmlinuz"* /boot/vmlinuz-6* /boot/vmlinuz* /boot/efi/vmlinuz* "${REPO_ROOT}/application/build/out/kernel/x86_64/bzImage"; do
    if [ -r "$candidate" ] && [ ! -d "$candidate" ] && [ -s "$candidate" ]; then
      KERNEL_IMAGE="$candidate"
      break
    fi
  done
fi

if [ -z "${INITRD_IMAGE}" ] || [ ! -r "${INITRD_IMAGE}" ]; then
  for candidate in "${ROOTFS_DIR}/boot/initrd.img"* /boot/initrd.img-6* /boot/initrd.img* /boot/initramfs*.img /boot/efi/initrd.img*; do
    if [ -r "$candidate" ] && [ ! -d "$candidate" ] && [ -s "$candidate" ]; then
      INITRD_IMAGE="$candidate"
      break
    fi
  done
fi

if [ -n "${KERNEL_IMAGE:-}" ] && [ -r "${KERNEL_IMAGE}" ] && [ -n "${INITRD_IMAGE:-}" ] && [ -r "${INITRD_IMAGE}" ]; then
  echo "Using kernel: ${KERNEL_IMAGE}"
  echo "Using initrd: ${INITRD_IMAGE}"
  cp -L "${KERNEL_IMAGE}" "${WORK_DIR}/live/vmlinuz"
  cp -L "${INITRD_IMAGE}" "${WORK_DIR}/live/initrd.img"
else
  echo "Error: real Linux kernel and initrd image are required (pass --kernel <vmlinuz> --initrd <initrd.img> or provide a populated --rootfs)." >&2
  echo "Refusing to fabricate an unbootable zeroed stub vmlinuz." >&2
  exit 1
fi

# 6. Configure GRUB2 EFI & BIOS Bootloader
echo "[6/6] Generating GRUB2 Dual EFI/BIOS bootloader menu..."
cat << 'EOF' > "${WORK_DIR}/boot/grub/grub.cfg"
set default="0"
set timeout=5

insmod efi_gop
insmod efi_uga
insmod video_bochs
insmod video_cirrus
insmod all_video
insmod font

set menu_color_normal=white/black
set menu_color_highlight=black/light-gray

menuentry "LibreDroid OS Universal (Live Session - Try without installing)" --class os {
    linux /live/vmlinuz boot=live components quiet splash waydroid.enable=1 systemd.unified_cgroup_hierarchy=1
    initrd /live/initrd.img
}

menuentry "LibreDroid OS Universal (Copy to RAM - Fast Live Mode)" --class os {
    linux /live/vmlinuz boot=live components toram quiet splash
    initrd /live/initrd.img
}

menuentry "Install LibreDroid OS to Hard Disk (Guided Installer)" --class os {
    linux /live/vmlinuz boot=live components quiet splash libredroid.installer=1
    initrd /live/initrd.img
}

menuentry "LibreDroid OS (Safe Graphics Mode - Nomodeset)" --class os {
    linux /live/vmlinuz boot=live components nomodeset
    initrd /live/initrd.img
}
EOF

# 7. Create Hybrid Bootable ISO with grub-mkrescue
mkdir -p "$(dirname "${ISO_NAME}")"
if [ -s "${WORK_DIR}/live/vmlinuz" ] && [ -s "${WORK_DIR}/live/initrd.img" ]; then
  echo "Building hybrid ISO image with grub-mkrescue..."
  grub-mkrescue -o "${ISO_NAME}" "${WORK_DIR}" -- -volid "LIBREDROID_OS"
  if [ -n "${SIGN_KEY}" ] && command -v gpg >/dev/null 2>&1; then
    sha256sum "${ISO_NAME}" > "${ISO_NAME}.sha256"
    gpg --batch --yes --armor --detach-sign --local-user "${SIGN_KEY}" "${ISO_NAME}.sha256" || true
  fi
  echo "=================================================================="
  echo "✓ SUCCESS: LibreDroid Universal Bootable ISO created at:"
  echo "  ${ISO_NAME}"
  ls -lh "${ISO_NAME}"
  echo "=================================================================="
else
  echo "=================================================================="
  echo "✓ Live squashfs staged successfully at:"
  echo "  ${WORK_DIR}/live/filesystem.squashfs ($(du -h "${WORK_DIR}/live/filesystem.squashfs" | cut -f1))"
  echo "To package into final ISO on a host with installed kernel:"
  echo "  ./installer/build-iso.sh --kernel /path/to/vmlinuz --initrd /path/to/initrd.img"
  echo "=================================================================="
fi
