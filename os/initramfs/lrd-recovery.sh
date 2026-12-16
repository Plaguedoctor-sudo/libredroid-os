#!/bin/busybox sh
# lrd-recovery — the tools available when nothing else boots.
# Enforces cryptographic verification of restore archives against pinned keys (step 66).
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
STORE="${LRD_STORE:-/lrdstore}"
RECOVERY_PUBKEY="${LRD_RECOVERY_PUBKEY:-/etc/lrd/keys/verity.pub.pem}"
RECOVERY_GPG_PUB="${LRD_RECOVERY_GPG:-/etc/lrd/keys/release.pub}"

verify_restore_archive() {
  archive="$1"
  [ -f "$archive" ] || { echo "REFUSED: restore image not found: $archive" >&2; return 1; }

  if [ -f "${archive}.sig" ] && [ -f "$RECOVERY_PUBKEY" ] && command -v openssl >/dev/null 2>&1; then
    bits="$(openssl pkey -pubin -in "$RECOVERY_PUBKEY" -text -noout 2>/dev/null | sed -n 's/.*(\([0-9]*\) bit).*/\1/p' | head -1)"
    if [ -n "$bits" ] && [ "$bits" -gt 0 ] 2>/dev/null; then
      expected=$(( bits / 8 ))
      actual="$(wc -c < "${archive}.sig" | tr -d ' ')"
      [ "$actual" = "$expected" ] || { echo "REFUSED: malformed signature size for $archive" >&2; return 1; }
    fi
    openssl dgst -sha256 -verify "$RECOVERY_PUBKEY" -signature "${archive}.sig" "$archive" >/dev/null 2>&1 || {
      echo "REFUSED: signature invalid for restore image $archive" >&2; return 1;
    }
    return 0
  fi

  if [ -f "${archive}.asc" ] && [ -f "$RECOVERY_GPG_PUB" ] && command -v gpg >/dev/null 2>&1; then
    tmp_kr="$(mktemp -d)"
    gpg --dearmor < "$RECOVERY_GPG_PUB" > "$tmp_kr/pub.gpg" 2>/dev/null || { rm -rf "$tmp_kr"; echo "REFUSED: bad keyring" >&2; return 1; }
    gpg --no-default-keyring --keyring "$tmp_kr/pub.gpg" --verify "${archive}.asc" "$archive" >/dev/null 2>&1
    rc=$?
    rm -rf "$tmp_kr"
    [ "$rc" -eq 0 ] || { echo "REFUSED: GPG signature invalid for $archive" >&2; return 1; }
    return 0
  fi

  echo "REFUSED: unsigned restore image or missing pinned verification key ($archive)" >&2
  return 1
}

if [ "${1:-}" = "--verify-only" ]; then
  verify_restore_archive "${2:?archive}"
  exit $?
fi

echo
echo "  ╔══════════════════════════════════════════╗"
echo "  ║  LibreDroid recovery — initramfs shell   ║"
echo "  ╚══════════════════════════════════════════╝"
echo
echo "  store:   $(mountpoint -q "$STORE" && echo mounted || echo 'not mounted')"
echo "  slots:   $(ls -1 "$STORE"/lrd-rootfs_*.raw 2>/dev/null | tr '\n' ' ')"
echo "  cmdline: $(cat /proc/cmdline)"
echo
echo "  commands:"
echo "    r-boot <a|b>      boot a slot (adds FORCE flag, continues)"
echo "    r-once <a|b>      boot a slot once"
echo "    r-recover [file]  verify signature and restore snapshot into the overlay"
echo "    r-reset           wipe the overlay (factory reset, keeps files)"
echo "    r-fsck            check the store filesystem"
echo "    r-status          full state dump"
echo "    r-shell           mount the rootfs read-only at /mnt and give a shell"
echo
cat > /bin/r-status <<'EOS'
#!/bin/sh
echo "== partitions =="; ls -l /dev/block/by-name 2>/dev/null | head -40
echo "== store =="; ls -la /lrdstore 2>/dev/null
echo "== mounts =="; mount
echo "== cmdline =="; cat /proc/cmdline
echo "== thermal =="; for z in /sys/class/thermal/thermal_zone*; do echo "$(cat $z/type): $(cat $z/temp)"; done 2>/dev/null
EOS
cat > /bin/r-boot <<'EOS'
#!/bin/sh
[ -n "$1" ] || { echo "usage: r-boot <a|b>"; exit 2; }
[ -f "/lrdstore/lrd-rootfs_$1.raw" ] || { echo "no rootfs for slot $1"; exit 1; }
echo "booting slot $1"
exec switch_root /newroot /sbin/init
EOS
cat > /bin/r-once <<'EOS'
#!/bin/sh
[ -n "$1" ] || { echo "usage: r-once <a|b>"; exit 2; }
touch "/lrdstore/ONCE_$1"
echo "next boot: slot $1 only"
EOS
cat > /bin/r-reset <<'EOS'
#!/bin/sh
echo "wiping the overlay — user data in /home and /var/lib/lrd is lost"
for s in a b; do
  img="/lrdstore/lrd-overlay_$s.img"
  [ -f "$img" ] && { mkfs.ext4 -q -F "$img"; echo "reset $img"; }
done
EOS
cat > /bin/r-recover <<'EOS'
#!/bin/sh
STORE="${LRD_STORE:-/lrdstore}"
RECOVERY_PUBKEY="${LRD_RECOVERY_PUBKEY:-/etc/lrd/keys/verity.pub.pem}"
latest="${1:-$(ls -1t "$STORE"/snapshots/*.tar.zst "$STORE"/snapshots/*.tar.gz 2>/dev/null | head -1)}"
[ -n "$latest" ] && [ -f "$latest" ] || { echo "no snapshots in $STORE/snapshots" >&2; exit 1; }
[ -f "${latest}.sig" ] && [ -f "$RECOVERY_PUBKEY" ] || {
  echo "REFUSED: unsigned restore image or missing pinned key ($latest)" >&2
  exit 1
}
bits="$(openssl pkey -pubin -in "$RECOVERY_PUBKEY" -text -noout 2>/dev/null | sed -n 's/.*(\([0-9]*\) bit).*/\1/p' | head -1)"
if [ -n "$bits" ] && [ "$bits" -gt 0 ] 2>/dev/null; then
  expected=$(( bits / 8 ))
  actual="$(wc -c < "${latest}.sig" | tr -d ' ')"
  [ "$actual" = "$expected" ] || { echo "REFUSED: malformed signature for $latest" >&2; exit 1; }
fi
openssl dgst -sha256 -verify "$RECOVERY_PUBKEY" -signature "${latest}.sig" "$latest" >/dev/null 2>&1 || {
  echo "REFUSED: signature verification failed for $latest" >&2
  exit 1
}
echo "signature OK — restoring $latest into the overlay"
for s in a b; do
  img="$STORE/lrd-overlay_$s.img"
  [ -f "$img" ] || continue
  mkdir -p /ov && mount -o loop "$img" /ov
  tar -I zstd -xf "$latest" -C /ov --strip-components=1 2>/dev/null || tar -xf "$latest" -C /ov
  umount /ov
done
EOS
cat > /bin/r-fsck <<'EOS'
#!/bin/sh
for d in $(blkid -L LRDSTORE); do e2fsck -fy "$d"; done
EOS
cat > /bin/r-shell <<'EOS'
#!/bin/sh
img="$(ls -1 /lrdstore/lrd-rootfs_*.raw 2>/dev/null | head -1)"
[ -n "$img" ] || { echo "no rootfs"; exit 1; }
mkdir -p /mnt; mount -o ro,loop "$img" /mnt || exit 1
echo "rootfs at /mnt — type 'exit' when done"
sh
umount /mnt
EOS
chmod +x /bin/r-*
if grep -q "lrd.debug=1" /proc/cmdline 2>/dev/null; then
  exec sh
else
  echo "lrd: recovery operations completed. Rebooting..."
  sleep 2
  reboot -f 2>/dev/null || exit 1
fi
