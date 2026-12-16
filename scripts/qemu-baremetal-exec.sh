#!/usr/bin/env bash
# qemu-baremetal-exec.sh — Run a one-shot verification script inside an ephemeral
# QEMU qcow2 overlay of out/libredroid-baremetal-x86_64.img (never mutates base image).
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BASE_IMG="${LRD_BAREMETAL_IMG:-${REPO_ROOT}/out/libredroid-baremetal-x86_64.img}"
TIMEOUT_SEC=90
EXTRA_DRIVES=()
EXTRA_BINS=()
SCRIPT_PATH=""

usage() {
  cat <<EOF
Usage: $(basename "$0") --script <verify.sh> [--bin <path>]... [--drive <img.raw>]... [--timeout <sec>]
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --script) SCRIPT_PATH="${2:?}"; shift 2 ;;
    --bin) EXTRA_BINS+=("${2:?}"); shift 2 ;;
    --drive) EXTRA_DRIVES+=("${2:?}"); shift 2 ;;
    --timeout) TIMEOUT_SEC="${2:?}"; shift 2 ;;
    --help|-h) usage; exit 0 ;;
    *) echo "Unknown arg: $1" >&2; exit 2 ;;
  esac
done

[ -n "$SCRIPT_PATH" ] && [ -r "$SCRIPT_PATH" ] || { echo "Missing --script" >&2; exit 2; }
[ -r "$BASE_IMG" ] || { echo "Missing base disk image: $BASE_IMG" >&2; exit 1; }
for cmd in qemu-system-x86_64 qemu-img sgdisk debugfs cpio gzip python3; do
  command -v "$cmd" >/dev/null 2>&1 || { echo "Missing tool: $cmd" >&2; exit 1; }
done

export TMPDIR=/tmp
WORK="$(mktemp -d /tmp/lrd-qexec-XXXXXX)"
trap 'rm -rf "$WORK"' EXIT

# Extract kernel + initramfs + root UUID directly from the GPT image
read -r ROOT_UUID < <(python3 - "$BASE_IMG" "$WORK" <<'PY'
import subprocess, sys, os
img, work = sys.argv[1], sys.argv[2]

def part_geom(pnum):
    out = subprocess.check_output(["sgdisk", "-i", str(pnum), img], text=True)
    first = int([l for l in out.splitlines() if "First sector:" in l][0].split(":")[1].split()[0])
    secs = int([l for l in out.splitlines() if "Partition size:" in l][0].split(":")[1].split()[0])
    return first, secs

first2, secs2 = part_geom(2)
boot_ext4 = os.path.join(work, "boot.ext4")
with open(img, "rb") as src, open(boot_ext4, "wb") as dst:
    src.seek(first2 * 512)
    rem = secs2 * 512
    while rem > 0:
        chunk = src.read(min(rem, 4 * 1024 * 1024))
        if not chunk:
            break
        dst.write(chunk)
        rem -= len(chunk)

subprocess.check_call(["debugfs", "-R", f"dump /vmlinuz {work}/vmlinuz", boot_ext4], stderr=subprocess.DEVNULL)
subprocess.check_call(["debugfs", "-R", f"dump /initramfs.img {work}/initramfs.img", boot_ext4], stderr=subprocess.DEVNULL)
grub = subprocess.check_output(["debugfs", "-R", "cat /grub/grub.cfg", boot_ext4], text=True, stderr=subprocess.DEVNULL)
os.remove(boot_ext4)

root_uuid = ""
for tok in grub.split():
    if tok.startswith("root=UUID="):
        root_uuid = tok[len("root=UUID="):]
        break
if not root_uuid:
    raise SystemExit("Failed to parse root=UUID= from grub.cfg")
print(root_uuid)
PY
)

qemu-img create -q -f qcow2 -F raw -b "$BASE_IMG" "$WORK/disk.qcow2"

mkdir -p "$WORK/ov/scripts/init-bottom" "$WORK/ov/usr/local/bin"
cp "$SCRIPT_PATH" "$WORK/ov/usr/local/bin/lrd-vm-verify-run"
chmod 0755 "$WORK/ov/usr/local/bin/lrd-vm-verify-run"
if [ "${#EXTRA_BINS[@]}" -gt 0 ]; then
  for b in "${EXTRA_BINS[@]}"; do
    [ -n "$b" ] || continue
    cp "$b" "$WORK/ov/usr/local/bin/$(basename "$b")"
    chmod 0755 "$WORK/ov/usr/local/bin/$(basename "$b")"
  done
fi

cat > "$WORK/ov/scripts/init-bottom/ORDER" <<'EOF'
/scripts/init-bottom/udev "$@"
[ -e /conf/param.conf ] && . /conf/param.conf
/scripts/init-bottom/lrd-vm-verify "$@"
[ -e /conf/param.conf ] && . /conf/param.conf
EOF

cat > "$WORK/ov/scripts/init-bottom/lrd-vm-verify" <<'EOF'
#!/bin/sh
case "${1:-}" in prereqs) echo "udev"; exit 0 ;; esac
[ -n "${rootmnt:-}" ] && [ -d "${rootmnt}/etc/systemd/system" ] || exit 0
mkdir -p "${rootmnt}/usr/local/bin"
cp /usr/local/bin/* "${rootmnt}/usr/local/bin/"
chmod 0755 "${rootmnt}/usr/local/bin/"*

cat > "${rootmnt}/etc/systemd/system/lrd-vm-verify.service" <<'EOS'
[Unit]
Description=LibreDroid Ephemeral VM Verification
After=local-fs.target systemd-user-sessions.service
Before=serial-getty@ttyS0.service

[Service]
Type=oneshot
TimeoutStartSec=180
ExecStart=/usr/local/bin/lrd-vm-verify-run
StandardOutput=journal+console
StandardError=journal+console

[Install]
WantedBy=multi-user.target
EOS
mkdir -p "${rootmnt}/etc/systemd/system/multi-user.target.wants"
ln -sf /etc/systemd/system/lrd-vm-verify.service "${rootmnt}/etc/systemd/system/multi-user.target.wants/lrd-vm-verify.service"
EOF
chmod 0755 "$WORK/ov/scripts/init-bottom/lrd-vm-verify"

(cd "$WORK/ov" && find . | cpio -o -H newc --quiet | gzip -9) > "$WORK/extra.cpio.gz"
cat "$WORK/initramfs.img" "$WORK/extra.cpio.gz" > "$WORK/combined_initrd.img"

KVM_ARGS=(-cpu qemu64)
if [ -r /dev/kvm ] && [ -w /dev/kvm ]; then
  KVM_ARGS=(-enable-kvm -cpu host)
fi

DRIVE_ARGS=(-drive "file=$WORK/disk.qcow2,format=qcow2,if=virtio")
if [ "${#EXTRA_DRIVES[@]}" -gt 0 ]; then
  for d in "${EXTRA_DRIVES[@]}"; do
    [ -n "$d" ] || continue
    DRIVE_ARGS+=(-drive "file=$d,format=raw,if=virtio")
  done
fi

timeout "$TIMEOUT_SEC" qemu-system-x86_64 -M q35 "${KVM_ARGS[@]}" -m 1024 -smp 2 \
  -kernel "$WORK/vmlinuz" \
  -initrd "$WORK/combined_initrd.img" \
  -append "root=UUID=${ROOT_UUID} rw console=ttyS0,115200n8 systemd.unit=multi-user.target" \
  "${DRIVE_ARGS[@]}" \
  -display none -serial file:"$WORK/serial.log" -no-reboot >/dev/null 2>"$WORK/qemu.err" || true

if [ -s "$WORK/qemu.err" ]; then
  cat "$WORK/qemu.err" >&2
fi
cat "$WORK/serial.log"
