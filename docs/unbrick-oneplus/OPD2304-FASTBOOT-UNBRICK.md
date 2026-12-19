# OPD2304 (OnePlus Pad Go) unbrick — successful fastboot boot-chain repair

Recorded 2026-12-19 after a successful recovery. This is the method that worked;
keep it for the next time this tablet is flashed into an orange/bootloop state.

## 1. Device identity

| Field | Value |
|---|---|
| Model | OnePlus Pad Go `OPD2304` / `OP5DA6L1` / `ossi` |
| Chipset | MediaTek Helio G99, `MT6789`, project `k6789v1_64` (scatter project 23974) |
| Serial | `WOXKUCMNQKQWUGTG` |
| Bootloader | `k6789v1_64_7c880aa_202605081321` (dated 2026-05-08) |
| Device build | `OPD2304_14.0.0.3101(EX01)`, security patch `2026-11-01` |
| Fingerprint | `OnePlus/OPD2304/OP5DA6L1:14/UKQ1.230924.001/T.R4T1.26ba649_1:user/release-keys` |

Build identity came from `evidence/00/phase1-status.txt` and
`evidence/08/device-identification.txt`.

## 2. The brick

From `docs/POST_MORTEM.md` and `evidence/72/recovery/root-cause-brick.txt`:
LibreMobile flashing wrote an **ext4 `userdata`** over the device's expected
**f2fs** partition and used `set_active b`. Stock slot A failed to mount
`userdata` and was marked `unbootable`; slot B (the custom images) also failed.
Result: logo/orange status loop, `current-slot: b`, `slot-retry-count:b: 7`.

Fastboot state captured before repair
(`evidence/72/recovery/fastboot-getvar-connected.txt`):

```
current-slot: b
slot-unbootable:a: yes      slot-successful:a: no
slot-unbootable:b: no       slot-successful:b: yes
slot-retry-count:b: 7
partition-type:userdata: f2fs
unlocked: yes               secure: no
max-download-size: 0x4000000   (64 MB)
```

`userdata` was already correctly f2fs (an earlier `fastboot format:f2fs userdata`
had taken), so the remaining fault was the boot chain plus slot flags.

## 3. What did NOT work (do not repeat blindly)

1. **SP Flash Tool GUI scatter load** — the tool wanted
   `./download_agent/flash.xml`, not the `.txt` scatter. We built that layout
   and got `XML schema validation passed!`, but:
   - BROM entry was unreliable. Holding Vol Up + Vol Down while plugging
     produced `0e8d:201c` (**fastboot**), not the required `0e8d:0003` (**BROM**),
     and the device dropped off USB within seconds.
   - Power loss and harness restarts closed the GUI several times.
   - The prepared scatter/preloader came from Android 13 A.30 (2023) while the
     bootloader is from 2026 — anti-rollback risk.
2. **`fastboot boot boot.img`** (non-destructive test) — image transferred
   (`OKAY`) but the bootloader rejected the command:
   `FAILED (remote: 'unknown command')`. This bootloader does not support it.
3. **Newer firmware download** — exact build `14.0.0.3101` is not publicly
   indexed. Closest public package is
   `OPD2304export_11_14.0.0.801EX01_2024052822520094.zip` (2024-05-05, 4.82 GB)
   at `https://rootkaro.com/firmware-file/oneplus/c0f0fd1b-94b0-22bc-d4a2-76df11821e54`,
   but it is password-gated. The visible "Lock message `LUND`" is only a hint;
   submitting it returns `Incorrect password`. No direct file URL is exposed.
4. **Root** — not a recovery path. You cannot root a device that cannot boot.
   The bootloader is already unlocked, so rooting is easy *after* recovery.

## 4. Working procedure — fastboot boot-chain repair

No newer firmware was needed. The images came from the already-extracted
Android 14 OTA `OPD2304_14.0.0.2901_OTA.zip` at `firmware/stock/images/`.
All boot-chain images are ≤64 MB, so they fit `max-download-size`.

**Prerequisites:** device in fastboot, `fastboot devices` shows the serial.
Log everything:
```
LOG=evidence/72/recovery/fastboot-repair-$(date -u +%Y%m%dT%H%M%SZ).log
```

Commands used (all returned `OKAY`):

```bash
IMG=firmware/stock/images

fastboot flash boot_a "$IMG/boot.img"
fastboot flash boot_b "$IMG/boot.img"
fastboot flash vendor_boot_a "$IMG/vendor_boot.img"
fastboot flash vendor_boot_b "$IMG/vendor_boot.img"
fastboot flash dtbo_a "$IMG/dtbo.img"
fastboot flash dtbo_b "$IMG/dtbo.img"
fastboot flash vbmeta_a       --disable-verity --disable-verification "$IMG/vbmeta.img"
fastboot flash vbmeta_b       --disable-verity --disable-verification "$IMG/vbmeta.img"
fastboot flash vbmeta_system_a --disable-verity --disable-verification "$IMG/vbmeta_system.img"
fastboot flash vbmeta_system_b --disable-verity --disable-verification "$IMG/vbmeta_system.img"
fastboot flash vbmeta_vendor_a --disable-verity --disable-verification "$IMG/vbmeta_vendor.img"
fastboot flash vbmeta_vendor_b --disable-verity --disable-verification "$IMG/vbmeta_vendor.img"

fastboot erase misc          # clears slot-unbootable/retry flags
fastboot set_active a        # boot the repaired stock slot
fastboot reboot
```

Why these choices:

- Both slots are repaired so no LibreMobile boot image remains in the inactive
  slot.
- `--disable-verity --disable-verification` prevents AVB hash mismatch: our
  images are build 2901 while the device's `super`/system is build 3101.
- `erase misc` is what clears `slot-unbootable:a: yes` and the retry counter.
- `userdata` and `super` are **not** touched — data is preserved, and neither
  fits/`is needed` in fastboot (`super` is 0x2a0000000, far above the 64 MB
  limit).
- No `preloader`/`lk` are written, so the 2026 bootloader and its rollback
  fuses are left alone.

The fail-fast runner used (recreate in `/tmp` if needed):

```bash
#!/usr/bin/env bash
set -uo pipefail
ROOT=/home/alpha/fkgugal
IMG="$ROOT/firmware/stock/images"
LOG="$ROOT/evidence/72/recovery/fastboot-repair-$(date -u +%Y%m%dT%H%M%SZ).log"
exec > >(tee -a "$LOG") 2>&1
die() { echo "ABORT: $*"; exit 1; }
check() { fastboot devices 2>/dev/null | grep -q . || die "device left fastboot"; }
run() { echo "## fastboot $*"; check; timeout 90 fastboot "$@" || die "failed: $*"; }
# ... run each command above ...
```

## 5. Result and verification

- After `fastboot reboot`, the tablet booted; the user confirmed **OS booting**.
- ADB then showed `WOXKUCMNQKQWUGTG  unauthorized` — expected. Accept the
  "Allow USB debugging" prompt on the tablet before using `adb shell`.
- Successful run log:
  `evidence/72/recovery/fastboot-repair-20261219T080140Z.log`
- Failed non-destructive test:
  `evidence/72/recovery/boot-test-fastboot-output.log`

## 6. Caveats / next time

- This is a **boot-chain repair, not a factory restore**. The device still runs
  its original 3101 `super`/system; only boot/vendor_boot/dtbo/vbmeta were
  replaced with build-2901 images and verification was disabled.
- For a genuine factory restore, obtain the exact `14.0.0.3101(EX01)` package
  (or newer matching the 2026 bootloader) **before** flashing again, and use
  the SP Flash Tool BROM path in `docs/RECOVERY_RUNBOOK.md`.
- If the orange loop returns, do **not** repeat blind flashes. Capture
  `getvar all`, slot flags and `pstore`, then compare with section 2 above.
- Root after recovery: with `unlocked: yes`, patch `boot.img` (e.g. Magisk) and
  flash the patched image to the active slot. Root does not fix a bootloop.
- If fastboot flashes are interrupted, re-check `fastboot devices` before every
  command; the device dropped intermittently during earlier attempts.

## 7. Evidence index

| File | Purpose |
|---|---|
| `evidence/72/recovery/fastboot-repair-20261219T080140Z.log` | Successful repair, every command |
| `evidence/72/recovery/fastboot-getvar-connected.txt` | Pre-repair `getvar all` |
| `evidence/72/recovery/fastboot-diagnostics-*20261219T063119Z.txt` | Extra diagnostics |
| `evidence/72/recovery/boot-test-fastboot-output.log` | `fastboot boot` unsupported |
| `evidence/72/recovery/spftool-sequence-*.log` | BROM/fastboot USB timeline |
| `evidence/72/recovery/root-cause-brick.txt` | Original root cause |
| `docs/RECOVERY_RUNBOOK.md` | SP Flash Tool full-restore route (fallback) |
| `docs/POST_MORTEM.md` | Why the original guard/recovery failed |
