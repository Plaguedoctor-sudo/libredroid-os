# OP5DA6L1 release rebuild with real userspace — 2026-12-19

## Build

Rebuilt with `scripts/package-libremobile-release.sh` into a staging directory
first; `dist-release/` was not touched until all verification passed.

```
LRD_RELEASE_DEVICES=OP5DA6L1
LRD_ALLOW_OTA_PARTIAL_RESTORE=1
LRD_STOCK_FIRMWARE_OP5DA6L1=/home/alpha/fkgugal/firmware/ota3101/images
LRD_ROLLBACK_INDEX=0
```

- Stock source: exact `OPD2304_14.0.0.3101(EX01)` OTA images (not the older 2901 set).
- Userspace base: `build/arm64-release-rootfs` (phoc, phosh-session,
  squeekboard, pipewire, python3 — confirmed inside the generated rootfs with
  `debugfs`).
- Rollback index kept at stock `0` instead of raising to 1.
- `metadata`, `misc`, `init_boot` are recorded UNVERIFIED in both
  `stock-partitions.json` and `release-manifest.json`; no fallback to the stale
  `out-pad-go/init_boot_a.img` is claimed.
- dm-verity root hash: `2ff65766c81ec04d38ee3193f12ad2aa42d706e118c5275447658a8be63bb0e6`

## Script fixes required to reach a green build

- `package-libremobile-release.sh`: explicit device scope (`LRD_RELEASE_DEVICES`),
  partial-OTA opt-in with documented gaps, `avbtool info_image` instead of the
  unsupported `print_image`, scope all manifest/itemization steps to selected devices.
- `build-reproducible-rootfs.sh`: drop empty skeleton `bin`/`sbin`/`lib` dirs
  before copying a Debian base that has them as symlinks.

## Verification before promotion

- `python3 -m json.tool release-manifest.json`: valid
- `sha256sum -c SHA256SUMS.txt`: all 9 artifacts OK
- 11 artifacts signed and verified with the new release key
- `scripts/sign-release.sh verify`: see promotion note below

## Key rotation

Original release key `53D33279DD306001CA3C4F0B58ED0D89A92ABAB3` was already
REVOKED and its private key unavailable. New local recovery key:
`54485FD232136704BB27AAF48A56867E194EE01A`. Details in `docs/KEYS.md`.

This release is still a **prototype**, not a factory-complete or production
release: partial restore, no tester signature, AVB key not enrolled.
