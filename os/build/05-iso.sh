#!/usr/bin/env bash
set -euo pipefail
. "$(dirname "$0")/lib/artifact-name.sh"
ISO="${1:-out/$(lrd_iso x86_64)}"
ROOT="${ROOT:-out/rootfs}"
mkdir -p out/iso/live
for m in "$ROOT/boot/memtest86+.bin" "$ROOT/boot/memtest86+.elf" "$ROOT/boot/memtest86+" "$ROOT/usr/lib/memtest86+/memtest.bin" /usr/lib/memtest86+/memtest.bin; do
  if [ -f "$m" ]; then
    cp -L "$m" out/iso/live/memtest86+ 2>/dev/null || true
    break
  fi
done

for req in out/iso/live/vmlinuz out/iso/live/initrd.img out/iso/live/filesystem.squashfs; do
  [ -s "$req" ] || { echo "FAIL: required live ISO payload missing or empty: $req (run 01-bootstrap..04-squashfs first)" >&2; exit 1; }
done
for tool in grub-mkrescue xorriso; do
  command -v "$tool" >/dev/null 2>&1 || { echo "FAIL: required ISO build tool missing: $tool" >&2; exit 1; }
done

mkdir -p out/iso/boot/grub
cat > out/iso/boot/grub/grub.cfg <<'EOF'
set timeout=5
set default=0
menuentry "LibreDroid Live" {
  linux /live/vmlinuz boot=live console=tty1 console=ttyS0,115200n8 quiet loglevel=4
  initrd /live/initrd.img
}
menuentry "Install LibreDroid OS to Hard Disk (Guided Installer)" {
  linux /live/vmlinuz boot=live console=tty1 console=ttyS0,115200n8 quiet libredroid.installer=1
  initrd /live/initrd.img
}
menuentry "LibreDroid Live (safe mode)" {
  linux /live/vmlinuz boot=live console=tty1 console=ttyS0,115200n8 nomodeset systemd.unit=multi-user.target
  initrd /live/initrd.img
}
menuentry "Memtest" { linux /live/memtest86+ ; }
EOF
grub-mkrescue -o "$ISO" out/iso/ -- -volid LIBREDROID
ls -lh "$ISO"
