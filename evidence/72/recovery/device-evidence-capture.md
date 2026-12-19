# Read-only device evidence capture — 2026-12-19 16:10 UTC

Purpose: gather current stock-device facts using ADB/developer options **without
any partition writes**. Raw outputs are in
`device-evidence-20261219T161003Z/` with a SHA-256 manifest.

## Successful captures

- `build_props.txt` — 1858 lines, including:
  - `ro.build.fingerprint=OnePlus/OPD2304/OP5DA6L1:14/UKQ1.230924.001/T.R4T1.26ba649_1:user/release-keys`
  - `ro.build.version.release=14`
  - `ro.boot.slot_suffix=_a`
  - `ro.treble.enabled=true`, `ro.boot.dynamic_partitions=true`
- `boot_slot.txt` — `_a`
- `fingerprint.txt` — matches the exact 3101 build we acquired
- `by_name.txt` — 82 block-device symlinks
- `battery.txt` — 37%, USB powered, charging
- `df.txt`, `third_party_packages.txt`, `kernel_version.txt`, `stay_awake.txt`

`stay_on_while_plugged_in` now reads `15` (enabled). An earlier attempt to set
it via `adb shell settings put` was denied (`WRITE_SECURE_SETTINGS`); the value
was later observed as 15, so no further change was made.

## Denied reads (recorded verbatim, not fabricated)

- `/sys/class/android_usb/android0/iSerial` — Permission denied
- `/proc/partitions` — Permission denied
- `/proc/cmdline` — Permission denied
- `dmesg` — `klogctl: Permission denied`

These are expected SELinux restrictions for the unprivileged `shell` user on
stock Android. Partition layout was already captured separately via fastboot
`getvar all` in `fastboot-baseline-20261219T083033Z.txt`.

## Safety

No flashing, formatting, wiping, `set_active`, or system-property writes were
performed. The only state change attempted was the reversible stay-awake
setting, which is already enabled. ADB remained connected throughout with
retries for intermittent USB resets.
