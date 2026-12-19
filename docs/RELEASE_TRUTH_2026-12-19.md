# Brutally honest status — 2026-12-19

This document overrides optimistic claims in `README.md`, `ROADMAP.md`,
`CHANGELOG.md`, `APPLICATION_CODE_FOR_AI.md` and `llms.txt` where they disagree.

## What is actually true right now

- The OnePlus Pad Go (`OPD2304`, serial `WOXKUCMNQKQWUGTG`) is **booting stock
  Android 14**, build `OPD2304_14.0.0.3101(EX01)`, on slot A, ADB authorized.
- It was recovered from a logo/orange brick by flashing the **older 2901**
  stock boot chain to both slots, erasing `misc`, setting slot A active, and
  disabling verity/verification. That repair is in
  `evidence/72/recovery/fastboot-repair-20261219T080140Z.log`.
- The exact `3101` OTA was later obtained from the third-party OS Updater app
  and verified; all 33 images were extracted. Evidence:
  `evidence/72/recovery/firmware-3101-acquired.md`.
- An offline SP Flash Tool restore package was built and validated (44 download
  entries, 0 problems): `firmware/restore3101/`,
  `evidence/72/recovery/restore3101-validation.txt`.
- A new OP5DA6L1 release was built in `dist-release/` from the exact 3101
  images, with a **real arm64 userspace** (phoc, phosh, squeekboard, pipewire,
  python3 confirmed inside the rootfs). Commit `e7163ee`.

## What is NOT true

- **It is not a production release.** It is a prototype with a real boot/verity
  core. Public description must remain "prototype".
- **No independent tester signature exists.** `keys/INDEPENDENT_TESTERS` is
  empty; the agent-generated tester key is SIMULATED and rejected. Steps 72,
  75, 80 and 100 fail closed.
- **Signed is not verified boot.** The bootloader is unlocked, `secure: no`,
  no custom AVB key is enrolled, and this build explicitly uses
  `--disable-verity --disable-verification`. Rollback index is kept at stock 0.
- **The restore is partial.** `metadata`, `misc` and `init_boot` are absent from
  the OTA and unreadable from the device without root/BROM; they are marked
  UNVERIFIED. There is no factory-complete restore path.
- **BROM/firmware extraction from the device failed.** Fastboot `fetch` is
  unsupported by the target, ADB shell is unprivileged, and mtkclient preloader
  handshake failed. Device-side full backup does not exist.
- **The release signing key is a locally generated recovery key**, not the
  documented air-gapped HSM/2-of-3 key. Fingerprint
  `54485FD232136704BB27AAF48A56867E194EE01A`. The original key was already
  revoked; its private half was unavailable.
- **Hardware support is not real.** Modem/RIL, camera, audio, sensors, GPU/HWC
  are SIM/fail-closed paths gated behind `LRD_SIMULATE=1`. `apply-hybris`
  writes `status:DISABLED`. There is no `renderD128` and no libhybris `.so`.
- **Waydroid/APK runtime is not real** — wrappers and simulated images, no
  arm64 Waydroid image, no F-Droid APK, no notifications implementation.
- **No daily-driver acceptance.** No boot matrix (step 73), no power-cut matrix
  (step 74), no 7 consecutive nightly hardware-CI runs, no OTA+rollback cycle
  on metal. No two-host reproducibility proof for this exact build.
- **The last verified status register** (`docs/STATUS.md`) showed 32 DONE,
  26 DEMOTED, 12 UNVERIFIED, 7 BLOCKED, 23 OPEN. Do not treat header checkmarks
  in `PRODUCTION_TODO.md` as evidence.
- **The tablet was flashed, but nothing from this new release was flashed to
  it.** The device remains on stock Android. No new OS installation has been
  attempted since the recovery.

## Bottom line

We recovered the tablet and built a better, honestly-labelled prototype. We did
not produce a shippable Android successor, and no user should flash this build
expecting a working phone.
