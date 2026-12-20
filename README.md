# LibreDroid OS — honest status

> **Prototype, not a shippable operating system.** This repository contains
> research, a browser-based UI prototype, host-side build/signing tools, and a
> recovery effort for one tablet. It is **not** a production Android successor.
>
> Authoritative documents, read these before trusting any claim:
> [`docs/STATUS.md`](docs/STATUS.md) (generated from checker verdicts),
> [`docs/RELEASE_TRUTH_2026-12-19.md`](docs/RELEASE_TRUTH_2026-12-19.md),
> [`docs/WHAT_THIS_IS.md`](docs/WHAT_THIS_IS.md).

## Verified status

From `docs/STATUS.md` (regenerate with `python3 scripts/generate-status.py`):

| State | Steps |
|---|---|
| DONE (verified) | 32 |
| DEMOTED (checker FAIL) | 26 |
| UNVERIFIED | 12 |
| BLOCKED | 7 |
| OPEN | 23 |

Only **32 of 100 steps are verified**. Checkmarks in `PRODUCTION_TODO.md` are
not evidence. No independent hardware tester key is enrolled, so hardware
steps fail closed. Step 100 (daily-driver acceptance) is OPEN.

## What actually exists

- A **React/TypeScript UI prototype** (`src/`, `application/`) with a host
  bridge (`server/`). It is a browser application, not a native OS shell.
- Host-side tooling: reproducible build scripts, dm-verity, AVB signing,
  GPG release signing, a fail-closed fastboot flasher and preflight gate.
- An **x86_64 live ISO** that boots to `/init` in QEMU (emulation only).
- A **OnePlus Pad Go (`OPD2304`) recovery**: the tablet was restored to stock
  Android 14 build `OPD2304_14.0.0.3101(EX01)`; the exact OTA was obtained, its
  33 images extracted, and an SP Flash Tool restore package validated.
- A rebuilt **`dist-release/` OP5DA6L1 artifact** with a real arm64 userspace
  (phoc, phosh, squeekboard, pipewire, python3 confirmed inside the rootfs).

## What is not true / not verified

- No usable mobile OS has booted on the tablet. A minimal busybox shell booted
  once on slot B; that is not a phone OS.
- The OP5DA6L1 release is **not flashable as a daily driver**: it uses
  `--disable-verity --disable-verification`, has a partial restore set
  (`metadata`, `misc`, `init_boot` missing), and is signed with a **local
  recovery key**, not an air-gapped HSM. No independent tester signed it.
- Hardware support on mobile is SIM/fail-closed: modem/RIL, camera, audio,
  sensors and GPU/HWC are not real. `apply-hybris` reports `DISABLED`.
- Waydroid/APK execution, F-Droid, notifications, Qubes/seL4 isolation,
  Darwin/iOS translation, 5G simulation and Widevine claims are **concept UI,
  configuration, or simulation** — not shipped functionality.
- Signed is **not** verified boot: the bootloader is unlocked, `secure: no`,
  and no custom AVB key is enrolled.
- No boot matrix, power-cut matrix, 7-nightly hardware CI, or OTA+rollback
  cycle on metal has been completed.

## Safe use

- Read `docs/STATUS.md` first. Do **not** flash `dist-release/` artifacts to a
  device you depend on.
- To run the UI prototype: `npm install && npm run dev`.
- To run the offline verification suite: `bash tests/test-foundation-v01.sh`.
- The tablet used for recovery remains on stock Android; no LibreMobile OS
  installation was performed on it.

## License

GPL-3.0-or-later. See [`LICENSE`](LICENSE).
