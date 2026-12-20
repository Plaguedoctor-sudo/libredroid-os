# Root access and full critical-partition backup — 2026-12-20

## Result

- Magisk 31.1 is installed and active on **slot B**; `adb shell su -c id`
  returns `uid=0(root) ... context=u:r:magisk:s0`.
- Slot A was never written. Dumped `boot_a` SHA-256 is
  `720bad38f56feaf5784323f4c717066a4edd022a3330f1a93642190af4cf765f`,
  the stock 2901 boot image used in the earlier repair.
- `boot_b` was re-patched by Magisk during its one-time additional setup, so it
  differs from the image we initially flashed; that is expected.
- Device remains booted and usable; battery ≥50% throughout.

## What was backed up

Raw dumps of every small critical partition are in
`root-backup-20261220T091354Z/partitions/`:

- `init_boot_a.img`, `init_boot_b.img` (both SHA-256
  `2daeb1f36095b44b318410b3f4e8b5d989dcc7bb023d1426c492dab0a3053e74`)
- `metadata.img` SHA-256 `539968457cafd5dc955e22d570a0e603d541371aed23b7fde3a854cc2e6958f1`
- `misc.img` SHA-256 `3300baa6fb4a6465045292f1546dc4a9253182f891dacce35058ce9a92a8ff35`
- `boot_a/b`, `vendor_boot_a/b`, `dtbo_a/b`, `vbmeta_a/b`,
  `vbmeta_system_a/b`, `vbmeta_vendor_a/b`

This closes the backup gap previously recorded for `metadata`, `misc` and
`init_boot`. `super` and `userdata` were deliberately NOT dumped (10.5 GB and
114 GB); their images already exist in the verified 3101 OTA for `super`, and
`userdata` is still a gap that requires a much larger backup.

## Logs captured

`root-backup-20261220T091354Z/logs/` contains:

- `dmesg.txt` — 19,625 lines (previously unreadable)
- `console-ramoops-0.txt` — 2,616 lines of pstore console
- `cmdline.txt`, `partitions.txt`, `mounts.txt`, `getprop.txt`
- `pstore-list.txt`, `pmsg-ramoops-0.txt` (binary pmsg preserved verbatim)
- `id.txt`, `magisk-version.txt` (`31.1:MAGISK:R`)

Kernel cmdline confirms `oplusboot.verifiedbootstate=orange` (unlocked device,
expected) and `ramoops` regions present.

All files are hashed in `SHA256SUMS.txt`. No partition writes were performed
during this capture — only `dd` reads to `/sdcard`.

## Rollback

To return to stock slot A: hold Volume Down + Power into fastboot, then
`fastboot set_active a && fastboot reboot`.
