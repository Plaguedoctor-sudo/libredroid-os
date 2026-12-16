# LibreMobile Verified Status Register

Updated 2026-12-15 against `PRODUCTION_TODO.md`. States are evidence-based,
not aspiration-based. See `evidence/` and `scripts/check-step-*.sh` for verification logs.

Legend: **REAL** = code + shipped/verified artifact; **PARTIAL** = real code but hardware/metal gate open;
**SIM** = simulation/state machine (gated behind `LRD_SIMULATE=1`); **CFG** = configuration only;
**ABSENT** = no implementation; **STALE** = claimed completed but deleted from tree.

**Device scope (step 08):** `OP5DA6L1` is the only buildable target. `vidofnir` is
**SUSPENDED — BLOCKED:stock-backup** (dtbo + 3 vbmeta partitions absent from all
local sources). The `os/adapt/vbmeta_stock.img` candidate is Pad Go firmware
(2023-09-05 security patch string also present in Pad Go stock boot) and was
deliberately NOT reused for vidofnir.

| Subsystem | State | Evidence / note |
|---|---|---|
| Boot image rebuild (boot/vendor_boot, header v4) | REAL | `halium-vidofnir/build_halium_boot.py:165-175,279-302` |
| Byte-exact unpack/repack | REAL | `tests/test-foundation-v01.sh` tests 9,12,25 |
| dm-verity hash tree & initramfs enforcement | PARTIAL | real crypto, deterministic salt/UUID, strict initramfs policy, signed `lrd-verity_{a,b}.json` + `.sig` verified (steps 41–43 DONE); on-device tamper boot (step 44) open |
| Rootfs (ARM64 Debian, pinned snapshot) | PARTIAL | Pinned Bookworm arm64 snapshot + `build/arm64-base-packages.txt`; target live image assembly & metal boot pending |
| Egress firewall / DoT config | REAL | `egress/nftables/lrd-egress.nft`; live netns `unshare` packet tests require kernel `CLONE_NEWNET` (blocked in sandbox) |
| Firmware resolver + pre-flash validator | REAL | `halium-vidofnir/firmware_sources.py`, `scripts/validate-boot-image.py` |
| Compositor / shell (phoc, phosh, cage) | ABSENT (mobile) / x86_64 | desktop live image uses Cage; mobile compositor binaries not yet built for arm64 target |
| Hardware daemons (`android/*`, `os/settings/*`, `os/audio/*`, `application/*`) | SIM (Opt-In `LRD_SIMULATE=1`) | Step 92 DONE: all simulated paths fail closed without real hardware unless `LRD_SIMULATE=1`; ARM64 ELFs not cross-compiled on x86_64 host |
| Biometrics | PARTIAL | Marker-file bypass deleted (`lrd-security` fails closed without `fprintd`, step 48 DONE); real sensor on metal pending |
| Waydroid / APK runtime | ABSENT | Wrappers only; x86_64 fetch script; ARM64 target image pending |
| PIM Sync (Contacts / Calendar) | REAL | Step 97 DONE: hardcoded defaults deleted; bidirectional CardDAV/CalDAV sync implemented and verified |
| Runtime Per-App Permissions & SBOM | REAL | Step 98 DONE: fail-closed `camera`/`mic`/`location` toggles + revocation, `scripts/generate-sbom.py` (132 CycloneDX components) & Settings UI |
| Release signing / key custody | PARTIAL | Release Ed25519 + verity RSA-4096 + AVB RSA-4096 keys, transparency log (`keys/FINGERPRINTS.txt`), `package-libremobile-release.sh` signatures (steps 21, 26 DONE) |
| AVB verified boot | PARTIAL | Signed vbmeta/boot/vendor_boot footers & device matrix (steps 31, 34, 38, 39 DONE); on-device key enrollment, kernel rebuild, boot probe, tamper test BLOCKED (32, 33, 36, 37) |
| FDE / FBE / PAM / TPM2 | PARTIAL/DONE (QEMU x86_64) | Steps 46 (`dmsetup ls` `lrd-data`), 47 (`-O encrypt` ext4 `fscrypt_policy_v2`), 49 (root PAM `faillock` lockout), 52, 53 verified; Step 51 live `tpm2_quote` `BLOCKED:tpm2-device` |
| AppArmor / SELinux / seccomp / cgroups | PARTIAL | `BoardConfig.mk` fixed (step 56 DONE); 11 AppArmor profiles, `--jitless` seccomp, cgroup drop-ins verified in QEMU x86_64; MT6789 target boot open (54, 55, 57, 58) |
| OTA atomic update / anti-rollback | DONE (host/QEMU) | Steps 61–68 DONE: unified `rollbackIndex`, immutable AVB/cmdline rollback floor, mobile `misc` bootcount gate, 10x atomic power-cut writes, bridge `/api/ota/*` & Settings UI |
| CI & Static Linter | REAL | Step 99 DONE: `.github/workflows/ci.yml` + `build-and-ci.yml`, `lrd-lint --strict` (0 failures), `npm test`, behavioral security & REUSE metadata |
| Hardware-in-the-loop tests | ABSENT | No LAVA job or attached physical MT6789 device in working tree |
| Multi-party reproducible rebuild | STALE | `freestack/` deleted from working tree |
| "zero proprietary blobs" release claim | FALSE | Corrected in `docs/GOVERNANCE.md`; `boot`/`vendor_boot` carry stock vendor `.ko` modules & blobs |

## Resolved Documentation & UI Audit Claims (2026-12-15)

- Removed from `README.md`, `android/README.md`, `ROADMAP.md`, `CHANGELOG.md`, `docs/GOVERNANCE.md`, and `SettingsApp.tsx`:
  - "48/48 mobile verification suites" -> updated to reflect the 5 host verification suites (`run-all-tests.sh`).
  - "Full Integrity Passing / Widevine L1 Hardware TEE / 100% De-Googled" -> replaced in `SettingsApp.tsx` & docs with honest `UNKNOWN - no attestation performed`, `Widevine L1 NOT IMPLEMENTED`, and vendor-blob disclosure.
  - Removed FreeStack "Completed" tables from `ROADMAP.md` and `CHANGELOG.md` (marked as deleted/not shipped in tree).
  - Remaining historical audit notes (`docs/SECURITY.md` PGP reference, `docs/BUILD.md` ownership check note, `docs/ARTIFACTS.md` `-rc` naming, `Production Implemented` matrix rows lacking MT6789 metal evidence, and UI concept components such as Apple Darwin / Waydroid / 5G sim UI badges) remain unverified on mobile hardware.
