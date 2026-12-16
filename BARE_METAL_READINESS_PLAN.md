# Bare-Metal Readiness Execution Plan

**Scope:** turn LibreDroid / LibreMobile OS from the current *prototype with a real
boot/verity core* into something that can honestly be installed on bare metal.

**Source of truth:** `docs/STATUS.md`, `PRODUCTION_TODO.md` and
`docs/BARE_METAL_INSTALLATION.md`.
`README.md`, `ROADMAP.md`, `CHANGELOG.md` and `APPLICATION_CODE_FOR_AI.md`
contain historical marketing claims and must not be used as readiness evidence.

**Artifact primer:** the only substantive x86 live ISO is
`dist/libredroid-x86_64-0.1.0.iso` (1.5 GB squashfs, GRUB, vmlinuz, initrd).
The root-level dev-stage ISO has a ~1 MB squashfs and is a
hollow dev-stage build — `installer/build-iso.sh:35` itself says it is NOT
bare-metal bootable. Do not use it as readiness evidence.

**Governing rules (`docs/ACCEPTANCE.md`):**
1. No signature, no flash.
2. No hardware log, no "supported" claim.
3. No fake verdicts (SIMULATED is never evidence).
4. No vendor blobs in git; every vendor binary in a release is itemized.
5. No silent fallback: missing firmware, key, verity metadata or real modem fails closed.
6. Every check is reproducible from saved evidence.

**Current tally (2026-12-15):** **58 steps DONE, 42 not DONE** (OPEN / BLOCKED
/ PARTIAL). Counted with
`grep -cE '^### [0-9]+\..*DONE' PRODUCTION_TODO.md`. The unproven set is
`32, 33, 36, 37, 40, 44, 45, 50, 51, 54, 55, 57, 58, 60, 69,
70, 71–80, 81–91, 93–96, 100`. Step 100 (daily-driver acceptance) is the gate.
No physical device has ever booted this OS; all "boots" so far are QEMU x86_64
or a fake-fastboot shim.

---

## 0. Guiding constraints

- Treat the two targets separately and never merge their readiness claims:
  - **x86_64 PC** — a real hybrid UEFI/BIOS live ISO exists (`dist/libredroid-x86_64-0.1.0.iso`); FDE/fscrypt/PAM/verity/OTA are proven in QEMU. This is the *easy* target.
  - **MT6789 mobile (OP5DA6L1 / vidofnir)** — images are buildable, but **no device has ever booted on metal**. This is where almost all blockers live.
- "Builds deterministically" ≠ "boots". "Flashed" ≠ "works". Only a signed
  serial/dmesg capture changes a status from PARTIAL to REAL.
- Do not flash a device in Phase 0–3. Every flashing test uses `--dry-run` or a
  fake-fastboot shim until Phase 4.

---

## Phase 0 — Truth and governance repair (do this first; ~3–5 days)

> **PHASE 1 UPDATE (2026-12-16):** a physical OP5DA6L1 is connected
> (`evidence/08/device-identification.txt`) and the complete 6-partition stock
> backup is confirmed (`firmware_sources.py OP5DA6L1 --check` PASS). Read-only
> fastboot getvars captured in `evidence/32/device-getvars.txt`: bootloader
> already unlocked, active slot `a`, **no custom AVB key enrolled**, `secure:
> no`, battery 43% (<50% safety gate). No writes/flashes were performed.
> Still blocked: `aarch64-linux-gnu-gcc` is MISSING (33), `tpm2-tools` MISSING
> and `/dev/tpmrm0` is root/tss-only (51 — checker reports PARTIAL PASS with
> live `tpm2_quote` still BLOCKED), lab CI (71/79). Offline AVB verification of
> the shipped boot/vendor_boot images PASSES (`scripts/check-step-39.sh`).
> Step 32 stays OPEN: `avb_custom_key` is empty and enrollment is a device
> write that was not authorized. Device returned to Android on slot `a`.

> **EXECUTED 2026-12-16.** All 12 items (0.1–0.12) completed. Evidence in
> `evidence/00/check.txt` and its referenced files. The release manifest and its
> generator were corrected, the release re-signed and appended to the
> transparency log (9 entries), `check-all-steps.sh` and a hardened
> `check-step.sh` were added, README/UI/docs now carry honest disclaimers,
> step-01 evidence was re-baselined, and the stale step-34 caveat and unusable
> Treble flasher were labelled. **Phase 1+ was not started:** it requires
> physical hardware, firmware backups and a cross-toolchain.

The current release bundle contains claims that contradict the project's own
status register. Fix before any engineering.

| # | Action | Command / check | Evidence |
|---|---|---|---|
| 0.1 | Correct `dist-release/release-manifest.json`: `proprietary_vendor_blobs` is **not** 0, and `vidofnir` is **not** tier T1. Re-sign the manifest and `SHA256SUMS.txt`. | `gpg --verify release-manifest.json.sig release-manifest.json` | `evidence/00/manifest-fix.txt` (old/new JSON, signature output) |
| 0.2 | Rebuild/release so every shipped JSON matches `docs/STATUS.md`. | `python3 scripts/verify-log.py` (transparency chain) | `evidence/00/log-verify.txt` |
| 0.3 | Create the missing `scripts/check-all-steps.sh` required by step 100. | must exit 0 only when all 100 `check-step.sh` checks pass | `evidence/00/check-all.txt` |
| 0.4 | Strengthen `scripts/check-step.sh`: currently it only checks that an evidence dir is non-empty and that the header contains the string `DONE`. Make it validate the step's *actual* check command/expected marker. | inject a regression, confirm failure | `evidence/00/checker-regression.txt` |
| 0.5 | Replace the "✅ Production Implemented" rows in `README.md` with `docs/STATUS.md` states, or add a banner at the top pointing to STATUS. `STATUS.md:46` already lists them as unverified. | `grep -n "Production Implemented" README.md` → each row has a qualifier | `evidence/00/readme-truth.txt` |
| 0.6 | Add a `SIMULATION DISCLAIMER` banner to the PWA UI for all concept services (Darwin bridge, 5G sim, telemetry poisoner, anti-predatory shields). | visual badge present | `evidence/00/ui-badges.txt` |
| 0.7 | Publish a one-page "what this is / is not" statement and link it from `docs/INSTALL.md`. | — | `evidence/00/positioning.txt` |

Additional Phase 0 corrections found in the artifact audit:

| # | Action | Command / check | Evidence |
|---|---|---|---|
| 0.8 | Re-baseline stale evidence: `evidence/01/dist.sha256` hashes no longer match current artifacts (artifacts were regenerated after step 01). Regenerate hashes and `file` inventory for the *current* `dist-release/`. | `sha256sum dist-release/* > evidence/01/dist.sha256`; `for f in dist-release/*.img; do file "$f"; done > evidence/01/files.txt` | `evidence/01/` refreshed |
| 0.9 | Resolve the step 31 / step 34 contradiction: step 34's note says "vbmeta still has no descriptors (step 31 OPEN)" but step 31's header is marked DONE. Confirm real descriptors exist in the shipped `vbmeta-*.img`, then fix the note. | `bash scripts/check-step-31.sh`; `bash scripts/check-step-34.sh` | `evidence/00/step31-34-consistency.txt` |
| 0.10 | Sync the bundled flasher: `dist-release/flash-libremobile.sh` is an older, less-hardened copy (no isolated `GNUPGHOME`/`chmod 700` in signature verification) than `scripts/flash-libremobile.sh`. Replace it with the hardened version and re-sign the bundle. | diff + `gpg --verify` | `evidence/00/flasher-sync.txt` |
| 0.11 | Document that the x86 live ISO is **unsigned** (`docs/BARE_METAL_INSTALLATION.md`: Secure Boot must be disabled) and that "Installer Ready" only means verified via OVMF QEMU — metal pending. Do not call it Secure Boot ready. | grep the doc | `evidence/00/x86-iso-disclosure.txt` |
| 0.12 | Note that `installer/flash-treble-device.sh` points at a `SYSTEM_IMG` (`os/arm/treble/output/libredroid-arm64-treble-system.img` / `system.img`) that does not exist in the tree. Either build it or mark the script unusable. | `ls` of referenced paths | `evidence/00/treble-script.txt` |

**Exit criterion:** no shipped artifact or top-level doc contradicts `docs/STATUS.md`.

---

## Phase 1 — Remove the resource blockers (~1–3 weeks, hardware dependent)

These are the reasons steps remain `BLOCKED:*`. Nothing in Phases 2–8 can start
until they are resolved.

| Blocker | Step(s) | Resolution | Done when |
|---|---|---|---|
| **Complete stock firmware backup** | 08, 67 | For `OP5DA6L1`, back up all six partitions. `vidofnir` is SUSPENDED because `dtbo` + 3 `vbmeta` partitions are missing. | `python3 halium-vidofnir/firmware_sources.py OP5DA6L1 --check` passes; hashes in `evidence/08/check.txt`. vidofnir re-opened only with a full backup. |
| **Physical MT6789 device + USB + serial capture** | 32, 36, 37, 40, 44, 45, 50, 51, 54, 55, 57, 58, 60, 69, 70, 71–80 | Procure one test unit (OP5DA6L1) dedicated to flashing, with serial/uart capture and a known-good stock backup. | `fastboot devices` shows a serial; first dmesg captured. |
| **aarch64 cross toolchain + GKI kernel rebuild** | 33 | Install pinned `aarch64-linux-gnu-gcc` (GCC 13.3.0 per `build/toolchain.lock`). Set `CONFIG_DM_VERITY_VERIFY_ROOTHASH_SIG=y` (already set) **and** compile a trusted key into `CONFIG_SYSTEM_TRUSTED_KEYS`, then rebuild the GKI kernel. | verified kernel image exists; key compiled in; `evidence/33/check.txt` no longer says BLOCKED. |
| **TPM2 device or swtpm** | 51 | Attach `/dev/tpmrm0` or install `swtpm` + `tpm2-tools`. | live `tpm2_quote` with pinned AK and nonce replay rejection. |
| **Lab automation** | 71, 79 | Author a LAVA job (or minimal serial-logging CI rig) for the test device. A template now exists at `lava/libredroid-mt6789-boot.yaml` — it is NOT validated and does not close step 71. | job uploads logs automatically; 7 consecutive passes. |
| **x86 real-hardware test bed** | 72 (x86) | One spare PC/VM with serial or kernel log capture for the ISO. | dmesg from a real boot of the ISO. |
| **x86 ISO signing / Secure Boot** | x86 installer | The live ISO is currently unsigned and Secure Boot must be disabled. Either sign the GRUB/shim/kernel chain with enrollment instructions, or keep Secure Boot explicitly marked unsupported. | ISO verifies against a published key, or `docs/BARE_METAL_INSTALLATION.md` states the limitation without euphemism. |

**Exit criterion:** every `BLOCKED:<resource>` above has a named resource, owner and date; no step is blocked by an unnamed cause.

---

## Phase 2 — Verified boot chain on metal (steps 32–40)

Goal: the device trusts *our* key, not the stock key, and rejects tampering.

1. **32** Enroll AVB custom key: `fastboot getvar avb_custom_key` must match `keys/avb-release-rsa.pub.pem`. Publish the key hash in `evidence/32/`.
2. **33** Rebuild GKI kernel with compiled trusted key (Phase 1). Confirm verity root-hash signature enforcement, not just the grep.
3. **34** Confirm `vbmeta.img` is unpacked into each release bundle and the flasher writes `vbmeta_${SLOT}`. (Script logic is done; re-verify on a real fastboot session.)
4. **35** Confirm no boot-state spoofing anywhere: source + rebuilt images + generated docs contain zero `ro.boot.flash.locked 1` / `verifiedbootstate green` / `veritymode enforcing` assignments.
5. **36** On-device boot-state probe: compare `lrd-boot-integrity` output with `fastboot getvar verified`. No false green when unlocked; `yellow` allowed when locked.
6. **37** AVB tamper test: flip one byte of `boot.img` on the device, attempt boot, capture RED/orange refusal log.
7. **38** Keep `docs/AVB.md` truthful; update from "NOT VERIFIED" only after 32–37 pass.
8. **39** Re-verify all 8 boot/vendor_boot images against the pinned AVB key: `bash scripts/check-step-39.sh`.
9. **40** Collect chained evidence; `bash scripts/check-step.sh 40` passes only when 31–39 are auditable.

**Exit criterion:** the device refuses a tampered boot and reports the real state.
No flash of the full rootfs before this passes.

---

## Phase 3 — Integrity, encryption, MAC and OTA assurance (steps 41–70)

Most host-side logic is DONE; these are the **on-metal** confirmations.

**Verified boot / integrity (host work 41–43 is DONE):**
- **44** Flip a byte in `root-a.img`, boot, capture abort-before-`switch_root` serial log.
- **45** Save both success and tamper logs, signed verity metadata, key fingerprint.
- **46–50** Encryption acceptance: `lrd-crypt` FDE (LUKS header + KDF params), `fscrypt_policy_v2` (policy + key), PAM lockout, TPM quote (51), auth matrix. Save under `evidence/50/`.
- **54–58** MAC at runtime: `aa-status` with profiles attached to daemon PIDs; `systemctl is-enabled lrd-apparmor.service` after reboot; `Seccomp: 2` in Chromium status; `systemd-cgtop` showing `MemoryMax`/`TasksMax`; AppArmor/SELinux/seccomp verdicts on device.
- **59–60** Per-app tokens and least privilege on target; collect full security acceptance evidence.

**OTA / rollback:**
- **61–68** Host/QEMU logic is DONE; re-run `bash scripts/check-step-{61..68}.sh` against the *device* build.
- **69** Rollback drill: force a bad update, verify automatic fallback to old slot with user data intact.
- **70** Save signed OTA, power-cut logs and counter state.

**Exit criterion:** `evidence/60/` and `evidence/70/` are signed and reproducible; a tampered rootfs and a bad OTA both fail closed on metal.

---

## Phase 4 — First real boot and hardware assurance (steps 71–80)

This is the single most important phase: it converts "it builds" into "it boots".

1. **72** Flash the signed release to one OP5DA6L1 and capture serial/dmesg from power-on: kernel init → dm-verity enforced → systemd start → no panic. *This is the first time the claim "it boots" becomes true.*
   > **ATTEMPTED TWICE 2026-12-16 — FAILED BOTH TIMES.** Full signed images were flashed to slot B (boot, vendor_boot, vbmeta, userdata with root-b.img) and slot B was activated. Both attempts fell back to stock slot A. With ADB enabled on stock Android, the full `console-ramoops-0` was recovered from `/sys/fs/pstore/`. Two root causes found: (1) a shell syntax error (`el` instead of `else`, unclosed `if`) in the Halium initramfs script — FIXED, boot/vbmeta rebuilt and re-signed; (2) **after that fix**, kernel panic at 0.48 s: `Failed to execute /init (error -8)`; `/init` is a `#!/bin/sh` script but `/bin/sh` and `/sbin/init` are 0-byte files in the generic ramdisk, and the stock vendor ramdisk supplies no shell. The boot image mixes a Halium generic ramdisk with the stock OP5DA6L1 vendor ramdisk — no coherent initramfs exists for this device. A static aarch64 busybox (`scripts/base/arm64-busybox`) could enable a repair, but that is real Phase 4/5 work. Step 72 remains OPEN. Full analysis: `evidence/72/diagnostics/ROOT_CAUSE.txt`.
2. **73** Boot matrix: every supported device × both slots.
3. **74** Power-cut matrix: 10 power cuts during boot/update per device; no unrecoverable brick.
4. **75** Hardware subsystem harness: modem, Wi-Fi, camera, audio, sensors report real IDs, not simulator flags.
5. **76** Sign every hardware log with the tester key (`gpg --verify` passes).
6. **77** Tier promotion rules: no T1 without 72–75 passing.
7. **78** Firmware version tracking in the release manifest.
8. **79** Nightly hardware CI, 7 consecutive green runs.
9. **80** Signed hardware readiness statement per device.

**Also re-do the x86 target here:**
- Boot `dist/libredroid-x86_64-0.1.0.iso` (the real 1.5 GB live ISO) on real hardware and capture the kernel log. Ignore the root-level dev-stage ISO — its squashfs is ~1 MB and it is not bare-metal bootable.
- Keep the Cage/native-shell (not the 900 MB Chromium kiosk) as the default session. The shipped desktop currently launches `node /opt/libredroid/server.js` and a Chromium `--kiosk --app=http://127.0.0.1:3001/?kiosk=1`; the built JS even contains hardcoded `mockProcesses`. Prove the native shell path is what actually starts.
- Record whether Secure Boot is off or the chain is signed; do not claim Secure Boot support while the ISO is unsigned.

**Exit criterion:** `evidence/72/` exists, is tester-signed, and shows a clean boot with verity enforced.

---

## Phase 5 — Userspace, display and input (steps 81–86)

All currently OPEN. Need a configured (not merely extracted) userspace on the arm64 target.

- **81** Use the mmdebstrap base from step 15 in the release builder; remove the static-busybox fallback from the release path. Check: `dpkg/status` non-empty, systemd units present.
- **82** Package phoc/phosh or cage+panel for arm64; `systemctl is-active lrd-shell.service` = active; Wayland socket exists.
- **83** `graphical.target` default; real user session with home/permissions.
- **84** libinput/seatd + udev rules; `libinput list-devices` shows the panel; tap/swipe register.
- **85** squeekboard/wvkbd; keyboard appears on focus and types.
- **86** Ship `lrd-adapt-common.deb`; wire phoc to vendor HWC/Mali via libhybris; `eglinfo` reports Mali-G57, no software fallback.

**Exit criterion:** the device presents a usable graphical UI with working touch and input.

---

## Phase 6 — Hardware subsystems (steps 87–93)

Delete simulator fallbacks as real implementations land (they are already gated behind `LRD_SIMULATE=1` by step 92).

- **87** PipeWire/WirePlumber + ALSA UCM2 + vendor audio HAL; `pactl list sinks` shows earpiece/speaker.
- **88** ModemManager/ofono + vendor RIL/IMS (replace `lrd-telephonyd` simulator); real SIM registers; `mmcli -m 0` shows operator/IMS; VoLTE call works.
- **89** libcamera or vendor camera HAL; delete synthetic PPM/JPEG fallback; capture a real photo from both cameras with matching EXIF dimensions.
- **90** iio-sensor-proxy; real sysfs wakelock/charge paths; rotation changes UI; charging limit writes to vendor node.
- **91** NetworkManager, BlueZ, GNSS; real AP/BT scan results and GPS fix; remove hardcoded SSID/device output.
- **92** Keep simulator paths opt-in and labelled (DONE — do not regress).
- **93** Save per-subsystem hardware logs.

**Exit criterion:** every subsystem reports real hardware state and `evidence/93/` is signed.

---

## Phase 7 — App runtime and daily-driver services (steps 94–96)

- **94** Ship arm64 Waydroid image + LXC config; remove x86_64 fetch script from release; `waydroid session start` succeeds and `waydroid prop get` reports arm64; install and launch a real APK on device.
- **95** Bundle F-Droid client; verify APK signatures before install; a tampered APK is rejected.
- **96** D-Bus notifications + layer-shell UI + UnifiedPush client; a notification appears on screen.

**Exit criterion:** a user can install a signed app and receive notifications without Google FCM.

---

## Phase 8 — Final acceptance (step 100)

- All 99 prior steps DONE with evidence; **no step marked BLOCKED**.
- Signed release built from reproducible sources, verified on two independent hosts and on real devices.
- 7 consecutive days of nightly hardware CI with no failures; one full OTA + rollback cycle on metal.
- `bash scripts/check-all-steps.sh` exits 0 (Phase 0.3).
- `evidence/100/ACCEPTANCE.sig` verifies.
- `docs/STATUS.md` has no SIM subsystem marked ready.
- Optionally: change `VERSION` from `0.1.0` and `release-manifest.json` from `1.0-RC` only *after* this gate passes.

**Exit criterion:** you can honestly call this an Android successor for the listed devices. Until then it stays a prototype.

---

## Minimum path to "one device boots reliably" (if time is limited)

If the goal is a single credible boot rather than full production, do this subset in order:

1. Phase 0 (truth repair) — non-negotiable, cheap.
2. Phase 1 firmware backup + physical device + serial capture (the true bottleneck).
3. Steps 32, 33, 36, 37 (verified boot) and 44 (tamper).
4. Step 72 (first real boot log) — **the key milestone**.
5. Steps 73, 74, 69, 70 (matrix, power cuts, rollback).
6. Steps 81–86 (usable UI/touch).
7. Steps 94–95 (one real app runs).
8. Then decide whether to continue to full production.

Do **not** skip Phase 0 or the firmware backup: without a complete stock backup
there is no safe rollback, and without truthful manifests the signing gate is
meaningless.

---

## Risk register

| Risk | Mitigation |
|---|---|
| Bricking the only test device | Dedicated unit; complete six-partition stock backup; `mtk-brom-recovery.sh` restore rehearsed in dry-run first; A/B slot isolation; one slot untouched. |
| Vendor blob/licence contamination | Keep blobs in gitignored local backups; itemize every binary in the release manifest; fix the false `proprietary_vendor_blobs: 0` claim (Phase 0). |
| Fake green/success status | Fail closed everywhere; every "verified" verdict must come from a reproducible check with evidence; `SIMULATED` never counts. |
| Docs drift back to marketing | Treat `docs/STATUS.md` as the only source of truth; add CI lint that fails on unqualified "Production Implemented" rows. |
| No independent reproduce | Two-host container build proof (step 20) must be repeated for the final release, not just the intermediate one. |
| Hardware tests never happen | Put the device in a lab with scheduled logging (step 71/79) and a named owner; BLOCKED reasons must have owners and dates. |
| Kiosk/mock UI mistaken for a real desktop | Replace the Chromium kiosk + hardcoded `mockProcesses` with the native Wayland shell as the shipped default (Phase 4, step 82). |
| Unsigned ISO / Secure Boot implied | Publish the signing state honestly; either sign the boot chain or mark Secure Boot unsupported. Never describe the OVMF-QEMU-only verification as metal readiness. |
| Stale evidence reused as proof | Regenerate `evidence/01` and any hashes whose artifacts were rebuilt (Phase 0.8); signatures and hashes must bind to the *current* bytes. |

---

## Definition of done (one sentence)

A signed, reproducible release boots on a real OP5DA6L1 with verified boot and
dm-verity enforced, passes a tamper test and an OTA rollback cycle, presents a
usable touch UI, runs at least one real APK, and every one of the 100 steps has
reproducible evidence — with the README and manifest saying exactly the same
thing as `docs/STATUS.md`.
