# Exact stock firmware acquired — 2026-12-19

## Source

Third-party **OS Updater** app on the tablet: `com.arjanvlek.oxygenupdater`
v7.1.0 (installed 2026-12-19 14:33 IST). It downloaded a full OTA to
`/storage/emulated/0/fe1b30208f5f4d0a8d4ed5dd6f9fa94c.zip`.

The file was pulled to the host with a resumable 256 MiB chunked ADB read
(plain `adb pull` reset mid-transfer). First attempt was corrupted by
overlapping chunk retries and discarded; second pull used exact chunk offsets.

## Package

| Field | Value |
|---|---|
| Local file | `firmware/OPD2304_14.0.0.3101_EX01_OSUpdater.zip` |
| Size | 4,873,648,362 bytes |
| SHA-256 | `0e09599fd2314708d13c0332f5032ea12aa97209baaf0446b9bb3fb473873962` |
| ZIP integrity | `unzip -t`: no errors, all 5 entries OK |
| `version_name` | `OPD2304_14.0.0.3101(EX01)` |
| `ota-id` | `OPD2304_11.C.70_1700_202611021000` |
| `post-build` | `OnePlus/OPD2304/OP5DA6L1:14/UKQ1.230924.001/T.R4T1.26ba649_1:user/release-keys` |
| Security patch | 2026-11-01 |
| Project | 23974 (`mt6789`, `k6789v1_64`) |
| OTA type | `AB`, `patch_type=1` (full), `wipe=0` |

The `post-build` matches the tablet's recorded build exactly
(`evidence/08/device-identification.txt`), so this is the correct firmware.

## Extracted images

- `payload.bin` extracted from the OTA to `firmware/ota3101/payload.bin`
- 33 images dumped by `payload_dumper.py` to `firmware/ota3101/images/`
- SHA-256 manifest: `evidence/72/recovery/firmware-3101-images.sha256`

Images: boot, vendor_boot, dtbo, vbmeta, vbmeta_system, vbmeta_vendor, system,
system_ext, product, vendor, odm, odm_dlkm, vendor_dlkm, my_* partitions,
preloader_raw, lk, gz, tee, scp, sspm, mcupm, spmfw, dpm, pi_img, md1img,
cdt_engineering.

Not present in the OTA: `init_boot`, `userdata`, `metadata`, `misc`. These
remain backup gaps; do not claim a full device backup yet.

All key boot-chain images differ from the older 2901 set used in the 2026-12-19
repair (boot, vendor_boot, dtbo, vbmeta*, preloader_raw, lk all DIFF). Any
future full restore must use this 3101 set, not the 2901 images.
