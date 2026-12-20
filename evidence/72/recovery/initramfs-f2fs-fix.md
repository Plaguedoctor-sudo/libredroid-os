# Initramfs f2fs userdata mount fix — 2026-12-20

## Root cause

`scripts/build-op5-initramfs.py` generated an `/init` that always did:

```
mount -t ext4 -o ro "$UD" /tmpmnt || fail "userdata ext4 mount failed on $UD"
```

The device's `userdata` is **f2fs** (fastboot getvar and rooted `blkid`/backup
confirm). The historical failure in
`evidence/72/cline-initramfs/assessment.txt` was exactly
`mount -t ext4 /dev/sdc73 ... Invalid argument` followed by a 30 s panic.

## Fix

The generated `/init` now detects the filesystem by attempting mounts in order:

```
if mount -t f2fs -o ro "$UD" /tmpmnt; then UD_FSTYPE=f2fs
elif mount -t ext4 -o ro "$UD" /tmpmnt; then UD_FSTYPE=ext4
else fail "userdata mount failed: tried f2fs then ext4 on $UD"
fi
```

- ext4-only `resize2fs`/`e2fsck` path runs only when `UD_FSTYPE=ext4`.
- f2fs path uses a plain rw remount, no ext4 tools.
- Fail-closed message if neither filesystem mounts.

## Verification

- `python3 -m py_compile scripts/build-op5-initramfs.py`: OK
- Built a fresh `/tmp/opencode/initramfs-test/boot.img` (64 MB) from the pinned
  5.10.236 stock kernel; unpacked with `magiskboot`; extracted `/init`.
- Generated `/init` contains the f2fs-first detection and no longer attempts
  ext4 as the first userdata mount. Remaining ext4 mounts are the fallback and
  the ext4 `rootfs` image at `/dev/mapper/...` on `/lower` (correct).
- On-device root check: `/proc/filesystems` contains `f2fs`.
- Offline suite: **36/37 passed, 1 skipped** (new regression test for the
  f2fs-aware initramfs).

No device partition was written for this fix; the tablet remains on stock
Android slot B with Magisk root.

## Not yet proven

This verifies the generated initramfs source and the kernel's f2fs support. It
does **not** prove a full LibreMobile boot on metal — that still requires
flashing a boot image built from this initramfs and observing the boot, which
is a separate, risky task.
