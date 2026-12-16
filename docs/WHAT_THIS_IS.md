# What this is — and what it is not

**One-paragraph answer:** this repository contains real OS *building blocks* —
a genuine Debian-based x86_64 live ISO, signed Android `boot`/`vendor_boot`/
`vbmeta` images, dm-verity and AVB metadata, fail-closed flashing tools, and
host-verified cryptography (LUKS, fscrypt, PAM, OTA, AppArmor/seccomp/cgroups).
The user-facing "LibreDroid OS" desktop, however, is a React/TypeScript PWA
served over a Node bridge and displayed in a Chromium kiosk; its more
spectacular features (Apple Darwin/iOS bridge, 5G Rel-17 simulator, telemetry
poisoning, anti-predatory shields, Play Integrity/Widevine L1) are concept UI
or configuration. **No physical device or bare-metal PC has ever booted this
OS.** Treat it as a research prototype.

## It is

- A reproducible build and release pipeline with real Ed25519/RSA signing, a
  transparency log and CycloneDX SBOM.
- A set of host/QEMU-verified security primitives: FDE (`lrd-crypt`), FBE
  (`fscrypt_policy_v2`), PAM `faillock`, strict dm-verity, AppArmor profiles,
  seccomp and cgroup drop-ins, atomic A/B OTA with anti-rollback.
- Flashable Android boot components for two MediaTek MT6789 devices, built from
  locally backed-up stock firmware (vendor blobs are never committed).
- A genuine 1.5 GB x86_64 live ISO at `dist/libredroid-x86_64-0.1.0.iso`.

## It is not

- **Not an Android OS / AOSP distribution.** It does not replace Android's
  vendor HALs; it reuses stock `boot`/`vendor_boot`/`vendor` blobs.
- **Not boot-certified.** `devices/README.md`: `vidofnir` is SUSPENDED
  (missing firmware backup); `OP5DA6L1` is "buildable; on-metal boot pending".
  `docs/INSTALL.md`: "No device in this repository has been booted on metal."
- **Not Play Integrity / Widevine L1 / SafetyNet capable.** All are explicitly
  NOT IMPLEMENTED; `pif.json` is configuration only.
- **Not a native desktop OS experience.** The shipped session is a browser
  kiosk pointing at `http://127.0.0.1:3001/?kiosk=1`.
- **Not Secure Boot ready on x86.** The live ISO is unsigned; Secure Boot must
  be disabled. "Installer Ready" means verified in OVMF QEMU, not on metal.
- **Not production.** 58 of 100 `PRODUCTION_TODO.md` steps are DONE; step 100
  (daily-driver acceptance) is open.

## Where to look for the truth

| Question | File |
|---|---|
| What is actually implemented? | `docs/STATUS.md` |
| What is still blocked? | `PRODUCTION_TODO.md` |
| Can I install it on a PC? | `docs/BARE_METAL_INSTALLATION.md` |
| Can I flash it to a phone? | `docs/INSTALL.md`, `devices/README.md` |
| What must be done before bare-metal readiness? | `BARE_METAL_READINESS_PLAN.md` |

Do not use `README.md`, `ROADMAP.md`, `CHANGELOG.md` or
`APPLICATION_CODE_FOR_AI.md` as readiness evidence.
