# Supported devices

A device is listed here only when a release image can be built, verified and
flashed without touching vendor-owned firmware partitions. On-metal boot
certification is tracked separately in the status column.

| Slug | Model | Kernel | Boot | Status |
|---|---|---|---|---|
| `vidofnir` | Volla Phone X23 | 5.10.110-gki (Halium 12) | Fastboot A/B, AVB 2.0 | **SUSPENDED — BLOCKED:stock-backup**: only boot/vendor_boot are available; dtbo + 3 vbmeta partitions missing. No release can be built safely. |
| `OP5DA6L1` | OnePlus Pad Go (OPD2304 / ossi) | 5.10.149-android12-9-o (Halium 13) | Fastboot A/B, AVB 2.0 | Buildable; on-metal boot pending |

Both devices use the MediaTek MT6789 (Helio G99) platform. Stock `boot`,
`vendor_boot`, `dtbo` and `vbmeta` partitions must be backed up locally before
flashing; see `docs/INSTALL.md` and
`halium-vidofnir/firmware_sources.py` for the resolver and recovery harness.

Status Honesty: "release image builds + tests pass" means the images are
deterministic and pass local static/image validation. It does **not** mean a
device has booted. No on-metal boot log exists yet. Do not deploy these builds
as a daily driver until a serial/dmesg capture confirms boot on your device.
