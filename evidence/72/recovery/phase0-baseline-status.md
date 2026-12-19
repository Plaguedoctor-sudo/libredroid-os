# Phase 0 baseline status — 2026-12-19

## Completed

- Device booted into fastboot via `adb reboot bootloader` (no writes), captured
  `fastboot getvar all` to `fastboot-baseline-20261219T083033Z.txt`.
- Device returned to Android (`fastboot reboot`); ADB authorized, serial
  `WOXKUCMNQKQWUGTG`.

## Known-good state from the baseline capture

```
current-slot: a
slot-successful:a: yes   slot-unbootable:a: no   slot-retry-count:a: 1
slot-successful:b: yes   slot-unbootable:b: no   slot-retry-count:b: 7
partition-type:userdata: f2fs   has-slot:userdata: no
max-download-size: 0x4000000
unlocked: yes   secure: no
version-bootloader: k6789v1_64_7c880aa_202610301254
```

Earlier capture (`fastboot-getvar-connected.txt`, taken while slot B was active)
reported `version-bootloader: k6789v1_64_7c880aa_202605081321`. Likely
explanation: the reported bootloader version is slot-dependent; verify before
any BROM write. Do not assume slots A and B carry identical bootloader builds.

The stale `slot-retry-count:b: 7` reflects the old failed LibreMobile boot; it
is harmless while slot A is active, but a future switch to B must be preceded
by a verified boot test.

## Backup status (updated 2026-12-19)

Exact matching firmware was subsequently obtained via the third-party OS Updater
app (`com.arjanvlek.oxygenupdater` v7.1.0) on the tablet:
`firmware/OPD2304_14.0.0.3101_EX01_OSUpdater.zip`, 4,873,648,362 bytes,
SHA-256 `0e09599fd2314708d13c0332f5032ea12aa97209baaf0446b9bb3fb473873962`.
ZIP integrity verified; full signed AB OTA for `OPD2304_14.0.0.3101(EX01)`.
All 33 payload images were dumped to `firmware/ota3101/images/` and hashed in
`firmware-3101-images.sha256`. The OTA does **not** contain `init_boot`,
`userdata`, `metadata` or `misc`, so a full device backup is still incomplete.

### Original blocker (fastboot/adb/mtkclient)

A complete backup of `boot_a/b`, `vendor_boot_a/b`, `dtbo_a/b`, `vbmeta*`,
`init_boot*`, `super`, `metadata`, `misc`, `userdata` **could not be made from
the device directly**:

- Tested 2026-12-19: the host `fastboot` binary does support `fetch`, but the
  device bootloader rejects it with `Unable to get max-fetch-size. Device does
  not support fetch command.` So there is no fastboot readback on this target.
  (The safety guard's `fetch` behaviour exists only in a test shim.)
- The device has no root (`adb shell` is `uid=2000(shell)`; `/dev/block/by-name/*`
  is root-owned), so `adb shell dd` on block devices is unavailable.

Decision: **document the gap and pause all device work.** No further device
writes, no temporary root, and no BROM attempt until either a matching stock
firmware package is obtained or an independent, verified backup method is
available. Continue only with offline code/firmware work.

## Next prerequisites before any future device write

1. Obtain exact stock firmware (`OPD2304_14.0.0.3101(EX01)` or newer matching
   the 2026-10-30 bootloader) and verify its checksums.
2. Establish a full partition backup with SHA-256 by an approved method.
3. Re-run `scripts/flash-gate.sh` (must exit 0, no `--force`).
4. Re-capture slot flags and confirm a verified fallback slot.
