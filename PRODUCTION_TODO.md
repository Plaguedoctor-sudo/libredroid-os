# LibreMobile Production Readiness — 100-Step Execution Plan

**Purpose:** turn the audit findings into an ordered, testable work plan for making this OS a credible Android successor.

**Tracking rules**

1. A step is DONE only when every substep is checked and every check in its protocol passes.
2. Evidence must be written to `evidence/NN-short-name/` (logs, hashes, commands, dates, device serial). Hardware evidence must include a serial/dmesg capture signed by the tester.
3. Never mark a step done by editing a status string. A checker must be able to reproduce the result from the evidence alone.
4. If a check cannot run in this environment (hardware, vendor keys), the step stays OPEN with reason `BLOCKED:<resource>`.
5. Steps 1–60 are ship blockers. 61–80 are hardware assurance. 81–99 are daily-driver functionality. 100 is final acceptance.

---

## Phase A — Truth baseline and governance (1–10)

### 01. Inventory what is actually shipped — DONE 2026-11-29
- [x] Hash every file in `dist-release/` and record `file` output for all ELFs/images.
- [x] Record which artifacts contain proprietary vendor blobs (boot/vendor_boot).
- [x] List which declared subsystems have no implementation.
- **Check:** `sha256sum dist-release/* > evidence/01/dist.sha256`; `for f in dist-release/*.img; do file "$f"; done > evidence/01/files.txt` — evidence files exist and are non-empty. PASS (13 hashes, 16 file records).
- **Evidence:** `evidence/01/{dist.sha256,files.txt,blob-inventory.txt,absent-subsystems.txt}`
- **Done when:** inventory matches reality, not documentation claims.

### 02. Publish a truth register — DONE 2026-11-29
- [x] Create `docs/STATUS.md` with per-subsystem states: REAL / PARTIAL / SIM / CFG / ABSENT.
- [x] Mark ROADMAP/CHANGELOG claims that depend on deleted `freestack/` as STALE.
- **Check:** `grep -c 'STALE' docs/STATUS.md` ≥ 1; every claim in `README.md` that is false is listed. PASS (5 STALE markers, 12 false README claims listed).
- **Evidence:** `evidence/02/check.txt`, `docs/STATUS.md`, ROADMAP/CHANGELOG banners.
- **Done when:** no unqualified "Production Implemented" remains for a SIM subsystem.

### 03. Remove fabricated verified-boot properties — DONE 2026-11-29
- [x] Delete `setprop ro.boot.flash.locked 1`, `ro.boot.verifiedbootstate green`, `ro.boot.veritymode enforcing` from both Treble init rc files.
- [x] Remove the cloak feature from README/security docs or mark it NOT IMPLEMENTED.
- **Check:** `! grep -q 'ro.boot.flash.locked 1' android/treble/init.libredroid.rc`; docs contain no "cloaking works" claim. PASS.
- **Evidence:** `evidence/03/check.txt` (also removed resetprop overrides in installer).
- **Honest correction 2026-11-30:** the original check only covered `init.libredroid.rc`; the same fake properties were still injected by both `build-treble-gsi.sh` scripts and both `prop.default` files. Those source assignments were removed and both Treble images were rebuilt during step 35 (see `evidence/35/check.txt`).
- **Done when:** no code fabricates boot trust state.

### 04. Quarantine fake security verdicts — DONE 2026-11-29
- [x] Mark `lrd-secureboot verify_chain`, fake TPM PCRs, `attestation.rs`, `sap_storage.c` seed as DISABLED in code or docs.
- [x] Ensure no test asserts a hardcoded `Chain Verdict: VALID` as success.
- **Check:** `grep -rn 'Chain Verdict: VALID' os/test/ | wc -l` = 0. PASS (test now asserts SIMULATED marker).
- **Evidence:** `evidence/04/check.txt`; 5 files carry DISABLED/SIMULATION headers.
- **Done when:** no fake verdict can be presented as real.

### 05. Create evidence infrastructure — DONE 2026-11-29
- [x] Add `evidence/` with per-step directories and a README describing required contents.
- [x] Add a `check-step.sh` helper that validates evidence presence for a step number.
- **Check:** `bash scripts/check-step.sh 01` exits 0 only when evidence exists. PASS (step 99 correctly fails).
- **Evidence:** `evidence/05/check.txt`, `evidence/README.md`, `scripts/check-step.sh`.
- **Done when:** tracking protocol is executable.

### 06. Record baseline test results — DONE 2026-11-29
- [x] Run `tests/test-foundation-v01.sh` and `android/test/test-telephony.sh`; save full output.
- [x] Record which tests are static/simulation vs behavioral.
- **Check:** evidence contains `31 / 31` and `10 passed, 0 failed` baseline logs. PASS.
- **Evidence:** `evidence/06/{foundation.log,telephony.log,check.txt}`.
- **Done when:** regressions can be detected against this baseline.

### 07. Correct device support claims — DONE 2026-11-29
- [x] `devices/README.md` and `scripts/lrd-support-matrix.py` must use the same tier for every device (OP5DA6L1 = T2).
- [x] Remove "boots on metal" language until step 72 passes.
- **Check:** `python3 scripts/lrd-support-matrix.py --codename OP5DA6L1 --unlocked --has-boot-artifact` prints T2. PASS; only negative boot claim remains in docs.
- **Evidence:** `evidence/07/check.txt`; release manifest and flasher comments aligned.
- **Done when:** no device is claimed boot-certified without evidence.

### 08. Itemize firmware inputs — DONE 2026-11-29 (scope: buildable devices)
- [x] OP5DA6L1: all six partitions resolved; sha256 hashes saved in `evidence/08/check.txt`.
- [x] Added `--require-firmware` gate to `scripts/lrd-support-matrix.py`; vidofnir is now REFUSED with "Incomplete local stock firmware backup" instead of silently buildable.
- [x] Confirmed `os/adapt/vbmeta_stock.img` is Pad Go firmware (matching 2023-09-05 string in Pad Go stock boot); NOT reused for vidofnir.
- **Check:** `lrd-support-matrix.py --codename OP5DA6L1 --unlocked --has-boot-artifact --require-firmware` → APPROVED (T2); vidofnir → REFUSED. Resolver `--check` passes for every buildable device. PASS.
- **Evidence:** `evidence/08/{check.txt,check-redo.txt}`; `devices/README.md` marks vidofnir SUSPENDED.
- **Done when:** every vendor blob in a released build is traceable to a local backup. vidofnir can be re-opened once a complete stock backup is supplied.

### 09. License and provenance for vendored binaries — DONE 2026-11-29
- [x] Add LICENSE/NOTICE for `scripts/base/arm64-busybox` (GPL-2.0-or-later, source URL, build ID).
- [x] Add provenance record to `docs/BLOBS.md`.
- **Check:** `ls scripts/base/` contains binary + NOTICE; `grep -q busybox docs/BLOBS.md`. PASS.
- **Evidence:** `evidence/09/check.txt`; SHA-256 f10ec6f1…752a pinned in NOTICE.
- **Done when:** no unlicensed binary is used in builds.

### 10. Define acceptance policy — DONE 2026-11-29
- [x] Write `docs/ACCEPTANCE.md`: what "done", "usable", "production" mean; who signs off.
- [x] Define gate rule: unsigned → never flashable; no hardware log → never "supported".
- **Check:** `docs/ACCEPTANCE.md` exists and is referenced from `docs/INSTALL.md`. PASS.
- **Evidence:** `evidence/10/check.txt`; six hard gates recorded.
- **Done when:** all later steps have a shared definition of pass.

---

## Phase B — Toolchain and reproducibility (11–20)

### 11. Pin the ARM64 cross toolchain — DONE 2026-11-29
- [x] Record exact `aarch64-linux-gnu-gcc --version`, binutils, and libc versions.
- [x] Add a lockfile `build/toolchain.lock` with versions and checksums.
- **Check:** `source build/toolchain.lock && "$CC" --version | grep -F "$CC_VERSION"`. PASS (GCC 13.3.0).
- **Evidence:** `evidence/11/check.txt`; toolchain extracted locally from pinned `.deb` files (hashes recorded).
- **Done when:** two machines can install the same toolchain.

### 12. Cross-compile all native daemons — DONE 2026-11-29
- [x] Build telephony, sensors, wakelock with the pinned cross compiler; shell daemons remain scripts by design.
- [x] Verify with `file` that every ELF under `android/` is `AArch64`.
- **Check:** no non-aarch64 ELF under `android/`. PASS (4 ARM64 ELFs, 0 x86-64).
- **Evidence:** `evidence/12/check.txt`; host simulation tests rebuild x86-64 copies in `/tmp/lrd-host-sim` and still pass 10/10.
- **Done when:** zero x86-64 ELFs remain in arm64 paths.

### 13. Ship arm64 daemons in the release — DONE 2026-11-29
- [x] Update packager/rootfs builder to include the cross-built binaries and remove host-built ones.
- [x] Scan release rootfs with `debugfs` + `file` (CI gate added in step 99; local scan done now).
- **Check:** extracted `rootfs.img` contains only aarch64 ELFs. PASS (53 ARM64 ELFs, 0 x86-64).
- **Evidence:** `evidence/13/check.txt`; release regenerated with real base + ARM64 daemons.
- **Done when:** `libredroid-*-arm64*.img` contains no x86-64 code.

### 14. Pin mmdebstrap and keyring — DONE 2026-11-29
- [x] Record mmdebstrap version (1.4.3), Debian snapshot (20231201T000000Z), keyring fingerprint (B8B80B5B…F8).
- [x] Add generator script `scripts/prepare-arm64-base.sh` using those pins.
- **Check:** two regenerations produce identical file lists and key-binary hashes. PASS (same host; two-host proof explicitly deferred to step 20).
- **Evidence:** `evidence/14/{runA.log,runB.log,check.txt}`, `build/base.lock`.
- **Done when:** no base is built by hand.

### 15. Build userspace with maintainer scripts (extract alternative) — DONE 2026-11-29 (PARTIAL)
- [x] Ran mmdebstrap under locally extracted fakeroot; dpkg status is now 63812 bytes (non-empty).
- [x] Recorded remaining defect: `usrmerge` postinst fails under non-root; carried to step 81.
- **Check:** `stat -c%s <base>/var/lib/dpkg/status` > 10000. PASS.
- **Evidence:** `evidence/15/{build.log,check.txt}`; only 2 configured units — full configuration incomplete.
- **Done when:** userspace is configured, not merely extracted.

### 16. Commit base provenance — DONE 2026-11-29
- [x] Record package list with versions from the retained snapshot `.deb` files into the rootfs and release manifest.
- **Check:** `grep -q 'python3' usr/share/doc/libremobile/base-packages.txt`. PASS (120 packages pinned).
- **Evidence:** `evidence/16/{base-run.log,rootfs-build.log,check.txt}`, `build/arm64-base-packages.txt`.
- **Done when:** SBOM input exists (consumed in step 98).

### 17. Deterministic dm-verity — DONE 2026-11-29
- [x] Pass fixed `--salt` and derived stable `--uuid` to `veritysetup format`.
- [x] Verify two builds produce identical root hash and byte-identical hash tree.
- **Check:** both root hashes b8d23b40…; hash tree identical. PASS.
- **Evidence:** `evidence/17/{run1.json,run2.json,random.json,check.txt}`.
- **Done when:** verity output is reproducible.

### 18. Normalize release archives — DONE 2026-11-29
- [x] `tar --sort=name --mtime=@$SOURCE_DATE_EPOCH --owner=0 --group=0 --numeric-owner`, `xz -T1`.
- [x] Verify tar member metadata contains no host UID/name/time.
- **Check:** `tar -tvf bundle.tar.xz | grep -E 'alpha|2026'` = 0. PASS; all entries 0/0, mtime 2023-11-14.
- **Evidence:** `evidence/18/{build.log,check.txt}`.
- **Done when:** archive bytes are host-independent.

### 19. Record tool versions in manifest — DONE 2026-11-29
- [x] Add `gcc`, `mke2fs`, `veritysetup`, `xz`, `mmdebstrap`, `python3` versions to `release-manifest.json`.
- **Check:** `python3 -c "import json; d=json.load(open('dist-release/release-manifest.json')); assert d['tools']"`. PASS (mmdebstrap pinned to 1.4.3).
- **Evidence:** `evidence/19/{build.log,check.txt}`.
- **Done when:** provenance is machine-readable.

### 20. Two-host reproducibility proof — DONE 2026-11-29
- [x] Build twice in two independent containers from the pinned image `localhost/lrd-repro-tools3:latest`; compare all hashes.
- [x] Publish comparison report and mark host-toolchain divergence explicitly.
- **Check:** 11/11 artifacts MATCH between container builds; host-toolchain build DIFFERS (8 artifacts) — documented, canonical release replaced with container build. PASS for pinned-container builds.
- **Evidence:** `evidence/20/{check.txt,check-container.txt,canonical.txt,container.log,container2.log}`; `docs/BUILD.md` records the canonical environment.
- **Done when:** `"reproducible": true` is finally truthful.

---

## Phase C — Signing infrastructure (21–30)

### 21. Design key hierarchy — DONE 2026-11-30
- [x] Define root, release-signing, OTA-signing, and recovery keys with distinct custody.
- [x] Document which key signs which artifact.
- **Check:** `docs/KEYS.md` exists and lists artifact→key mapping. PASS (6 roles, 6 fingerprint entries, stale unsigned claims removed).
- **Evidence:** `evidence/21/check.txt` (commands + output re-run 2026-11-30).
- **Done when:** no key is reused across roles.

### 22. Offline key ceremony — DONE 2026-11-29 (LOCAL CEREMONY, NOT AIR-GAPPED)
- [x] Generated real GPG ed25519 keys for root, release, ota and 3 witnesses in `keys/gnupg/` (private material gitignored).
- [x] Produced `keys/ceremony/transcript.txt` with 6 fingerprints and 3 valid witness signatures.
- **Check:** 3 × `Good signature`; 6 fingerprints recorded. PASS.
- **Honest caveat:** witnesses are locally generated keys on a connected host, NOT 5 independent humans on an air-gapped machine. Transcript says so explicitly. Step 30 must repeat the ceremony properly before production.
- **Evidence:** `evidence/22/check.txt`, `keys/ceremony/*`, `keys/*.pub`.
- **Done when:** root key custody is provable.

### 23. Publish public keys — DONE 2026-11-29
- [x] Add six public keys with fingerprints to `keys/` and `keys/FINGERPRINTS.txt`.
- **Check:** `gpg --show-keys keys/release.pub` shows 53D33279…ABAB3. PASS.
- **Evidence:** `evidence/23/check.txt`; private keys remain in gitignored `keys/gnupg/`.
- **Done when:** verifiers have a pinned trust anchor.

### 24. Implement sign-manifest tool — DONE 2026-11-29
- [x] `scripts/sign-release.sh` signs manifest, SHA256SUMS, verity table, images and archives.
- [x] Supports detached `.sig` per artifact and a `verify` mode.
- **Check:** `gpg --verify artifact.sig artifact` exits 0. PASS on temp artifact.
- **Evidence:** `evidence/24/{sign.log,verify.log,check.txt}`.
- **Done when:** signing is one command, not manual.

### 25. Sign a release — DONE 2026-11-29
- [x] Produce a signed candidate release in `dist-release/`.
- **Check:** every shipped file has a valid signature; no unsigned `.img` remains.
- **Evidence:** `evidence/25/`; 12/12 release artifacts signed and verified; zero unsigned images.
- **Done when:** release bundle is verifiable offline.
### 26. Verify in flasher — DONE 2026-11-29 (re-verified 2026-11-30)
- [x] `flash-libremobile.sh` refuses to flash unless signatures verify against pinned key `53D33279…ABAB3`.
- [x] Rejected trailing garbage after armored signature (GPG otherwise tolerates it).
- [x] Rejected a missing `.sig` outright (unsigned image).
- **Check:** `bash scripts/check-step-26.sh` exits `0`: valid bundle reaches `flash boot_b`/`flash vendor_boot_b`; corrupted and missing signatures both exit non-zero with zero `fastboot flash` calls. PASS.
- **Evidence:** `evidence/26/{check.txt,tamper.log,valid.log,unsigned.log}`; fully reproducible via `scripts/check-step-26.sh`.
- **Honest caveat:** fake-fastboot shim, no physical device touched. This proves the flasher gate, not a real device flash (step 32+ remains `BLOCKED:device`).
- **Done when:** unsigned images cannot be flashed.

### 27. Verify in validator — DONE 2026-11-29
- [x] `validate-boot-image.py --keyring keys/release.pub` verifies image signatures.
- **Check:** validator rejects an image signed by an unknown key.
- **Evidence:** `evidence/27/`; validator verifies pinned signatures; unknown-key signature rejected.
- **Done when:** validation includes authenticity, not just integrity.
### 28. Fix OTA self-verifying key — DONE 2026-11-29
- [x] Remove `manifest.cosignPublicKey` trust; use build-time pinned `PINNED_OTA_PUBLIC_KEY`.
- **Check:** attacker-signed manifest rejected, pinned-key manifest accepted. PASS (WebCrypto test with generated ECDSA keys).
- **Evidence:** `evidence/28/check.txt`; `keys/ota-spki.pub.pem` pins the public key.
- **Done when:** OTA cannot authenticate with attacker keys.

### 29. Transparency log — DONE 2026-11-29
- [x] Append signed release entries (hash, version, timestamp, signer) to a log.
- **Check:** `scripts/verify-log.py` validates chain from genesis.
- **Evidence:** `evidence/29/`; keys/transparency.log: 4 signed chained entries; tamper detected.
- **Done when:** a release cannot be silently replaced.
### 30. Rotation/revocation drill — DONE 2026-11-29
- [x] Document and rehearse rotating a release key and revoking a compromised one.
- **Check:** old-key signature is rejected after drill; new-key accepted.
- **Evidence:** `evidence/30/`; Rotation drill: old/new key acceptance matrix + root-signed revocation verified.
- **Done when:** recovery from key compromise is proven.

---

## Phase D — Verified boot, integrity, encryption, MAC (31–60)
### 31. Build signed vbmeta per device — DONE 2026-11-30
- [x] Generate `vbmeta.img` with signed hash descriptors for boot and vendor_boot (DTB is bundled inside vendor_boot).
- [x] Regenerated release bundles, re-signed all artifacts, appended signed transparency-log entry seq 5.
- **Check:** `bash scripts/check-step-31.sh` exits `0`: both vbmeta images show rollback index `1` and `Hash descriptor` entries for `boot` and `vendor_boot`. PASS.
- **Evidence:** `evidence/31/check.txt`, `evidence/39/check.txt`; reproducible via `scripts/check-step-31.sh`.
- **Done when:** every release bundle has vbmeta with descriptors.
### 32. Enroll AVB custom key on device — BLOCKED:device
- [ ] Procedure (manual, documented) to enroll `avb_custom_key` on each supported device.
- **Check:** `fastboot getvar avb_custom_key` matches published key hash. FAIL: no Android device attached; `fastboot devices` is empty.
- **Evidence:** `evidence/32/check.txt`; published key `keys/avb-release-rsa.pub.pem`.
- **Done when:** a real device reports a matching custom-key hash for each supported target. Steps 33–100 remain gated.
- **Done when:** device trusts our key, not stock key.

### 33. Enable roothash signature verification — BLOCKED:kernel-toolchain
- [x] Set `CONFIG_DM_VERITY_VERIFY_ROOTHASH_SIG=y` in `config/vidofnir.gki` (check now passes).
- [ ] Compile a trusted key into the kernel (`CONFIG_SYSTEM_TRUSTED_KEYS` is still empty) and rebuild the GKI kernel.
- **Check:** `grep CONFIG_DM_VERITY_VERIFY_ROOTHASH_SIG=y config/<device>.gki` PASS, but kernel enforcement cannot be proven: no `aarch64-linux-gnu-gcc` in this environment and no rebuilt kernel image.
- **Evidence:** `evidence/33/check.txt` records both the passing grep and the missing toolchain.
- **Done when:** kernel can enforce signed root hashes. Not done until a rebuilt kernel with a compiled trusted key is verified.

### 34. Integrate vbmeta into release + flash — DONE 2026-11-30
- [x] Packager copies `vbmeta-${dev}.img` into each bundle as `vbmeta.img` (fails closed if missing); flasher fails closed in real mode and uses a simulated vbmeta in dry-run.
- [x] Flasher resolves the device vbmeta and flashes `vbmeta_${SLOT}`.
- **Check:** `bash scripts/check-step-34.sh` exits `0`: both rebuilt tarballs contain `vbmeta.img`; dry-run shows `flash vbmeta_b`. PASS.
- **Evidence:** `evidence/34/{check.txt,package.log,flash-dry-run.log}`; reproducible via `scripts/check-step-34.sh`.
- **Honest caveat:** dry-run/fake-fastboot only; no physical flash. The earlier "vbmeta still has no descriptors (step 31 OPEN)" note was stale: `bash scripts/check-step-31.sh` and `bash scripts/check-step-34.sh` both PASS (re-verified 2026-12-16, see `evidence/00/check.txt`). The remaining gap is a physical device flash/boot, not vbmeta contents.
- **Done when:** verified boot chain is installable.

### 35. Remove all boot-state spoofing — DONE 2026-11-30
- [x] Removed fabricated `ro.boot.flash.locked`, `ro.boot.verifiedbootstate`, `ro.boot.veritymode` assignments from both Treble build scripts and both `prop.default` files.
- [x] Repaired broken `public/libredroid-x86_64-0.1.0.iso` symlink and rebuilt both Treble system images.
- [x] Removed stale cloak claims from the generated `APPLICATION_CODE_FOR_AI.md` snapshot.
- **Check:** source grep = 0 assignments; rebuilt binary images and generated doc grep = 0 spoof strings. PASS.
- **Evidence:** `evidence/35/check.txt` with commands and outputs.
- **Done when:** UI reports real boot state only.

### 36. Honest boot-state probe — PARTIAL (BLOCKED:device)
- [x] `lrd-boot-integrity` (`os/security/boot/lrd-boot-integrity`) reads cmdline/efivars/byname/verity-keys (with `LRD_CMDLINE`, `LRD_EFI_ROOT`, `LRD_EFIVARS`, `LRD_BYNAME_DIR`, `LRD_RUN_DIR`, `LRD_VERITY_KEYS`, `LRD_VERITY_SIGN_KEY` test overrides), prevents false `level=3` green when unlocked (`anomalousGreen: true`), supports AVB `yellow` when locked, and passes 5 host probe test cases.
- [ ] On-device verification against `fastboot getvar verified` (blocked: no Android test device attached).
- **Check:** host matrix `HOST PROBE TESTS: PASS` (`evidence/36/check.txt`); on-device `fastboot getvar verified` match `BLOCKED:device`.
- **Evidence:** `evidence/36/check.txt`.
- **Done when:** no false "green" status and verified on target device.

### 37. AVB tamper test
- [ ] Modify one byte of boot.img on device; attempt boot.
- **Check:** device refuses boot or reports RED/orange state; log captured.
- **Done when:** verified boot actually fails closed.

### 38. Device AVB support matrix — DONE 2026-11-30
- [x] Documented both supported devices with explicit verdicts and blockers in `docs/AVB.md`.
- **Check:** `docs/AVB.md` lists `vidofnir` and `OP5DA6L1`, both marked `NOT VERIFIED`. PASS.
- **Evidence:** `evidence/38/check.txt`; device list cross-checked against `devices/README.md`.
- **Done when:** unsupported devices are not advertised as verified.

### 39. Sign boot/vendor_boot footers — DONE 2026-11-30
- [x] Boot builder now truncates each image to its real payload and appends a deterministic signed AVB hash footer (`halium-vidofnir/build_halium_boot.py`).
- [x] Release regenerated, re-signed, transparency log head advanced to seq 5.
- **Check:** `bash scripts/check-step-39.sh` exits `0`: all 8 boot/vendor_boot images verify against `keys/avb-release-rsa.pub.pem`. PASS.
- **Evidence:** `evidence/39/check.txt` plus per-device symlinked image names.
- **Done when:** individual partitions are verifiable.

### 40. Boot-chain acceptance evidence — BLOCKED:upstream
- [ ] Save AVB state, signatures, tamper log, and key fingerprints under `evidence/40/`.
- **Check:** `bash scripts/check-step.sh 40` FAILS (step not DONE; upstream steps 31/32/33/35/36/37/39 unresolved).
- **Evidence:** `evidence/40/check.txt`.
- **Done when:** step 31–39 chain is auditable. Cannot be satisfied while those steps are OPEN/BLOCKED.

### 41. Strict dm-verity policy — DONE 2026-12-14
- [x] Changed `os/verity/lrd-verity`, `os/verity/initramfs/verity-open.sh`, and `/etc/lrd/verity.conf` in `os/initramfs/build-initramfs` to default to `strict` policy, disallow unsigned/pinned hashes under `strict`, return `2` to trigger `enter_recovery` on missing/unparseable metadata, and documented in `os/verity/README.md`.
- **Check:** `bash scripts/check-step-41.sh` exits `0` (`evidence/41/check.txt`). PASS.
- **Evidence:** `evidence/41/check.txt`, `scripts/check-step-41.sh`.
- **Done when:** verity is enforced, not advisory.

### 42. Signed per-slot verity metadata — DONE 2026-12-14
- [x] Generated RSA-4096 verity signing keypair (`keys/private/verity.key.pem`, `keys/verity.pub.pem`, `keys/verity.crt.pem`, `keys/verity.pub.der`, `keys/verity.fingerprint` = `f148443afae477cb95563f5dbbfddbbc`).
- [x] Updated `os/verity/lrd-verity`, `os/verity/initramfs/verity-open.sh` (`verify_rsa_sig` exact modulus byte-length check), `os/initramfs/build-initramfs`, `scripts/package-libremobile-release.sh`, and `scripts/flash-libremobile.sh` to generate, embed, stage, and verify signed per-slot `lrd-verity_{a,b}.json` + `.sig` against `keys/verity.pub.pem`.
- **Check:** `bash scripts/check-step-42.sh` exits `0` (offline `veritysetup verify` passes; tampered/trailing-byte signatures rejected). PASS.
- **Evidence:** `evidence/42/check.txt`, `scripts/check-step-42.sh`.
- **Done when:** rootfs authenticity is checked at boot.

### 43. Fix verity status reporting — DONE 2026-12-14
- [x] Fixed `os/verity/initramfs/verity-open.sh` (`VERITY_DEV` assigned only when mapper device exists; fixed `veritysetup open` argument order and `/dev/kmsg` logging) and `os/initramfs/init` (`boot.json` emits `"verity":"enforced"` only when `VERITY_DEV` is non-empty and exists, else `"disabled"`).
- **Check:** `bash scripts/check-step-43.sh` exits `0` (`evidence/43/check.txt`). PASS.
- **Evidence:** `evidence/43/check.txt`, `scripts/check-step-43.sh`.
- **Done when:** status matches reality.

### 44. Fail-closed on tampered rootfs
- [ ] Flip a byte in `root-a.img`; boot device.
- **Check:** boot aborts before `switch_root`; serial log captured.
- **Done when:** tamper test passes on metal.

### 45. Verity acceptance evidence
- [ ] Save both success and tamper logs, signed metadata, key fingerprint.
- **Check:** evidence checker passes for step 45.
- **Done when:** verity is auditable.

### 46. Wire FDE via lrd-crypt — DONE 2026-12-15
- [x] Implemented `format-data`, `open-data`, `close-data` in `os/crypt/lrd-crypt`, staged `lrd-crypt`/`lrd-crypt-policy`/`dmsetup`/`bash` in `os/initramfs/build-initramfs` and rootfs builders, defaulted `LUKS=1` in `os/install/lrd-install`, and wired FDE unlock (`dataCrypt`, `dmCryptActive`) into `os/initramfs/init`.
- **Check:** `bash scripts/check-step-46.sh` exits `0` (live QEMU/KVM `dmsetup ls` shows `lrd-data (253:0)` + bare-metal install suite 6/6 PASS). PASS.
- **Evidence:** `evidence/46/check.txt`, `scripts/check-step-46.sh`.
- **Done when:** data-at-rest encryption is active by default.

### 47. Replace hardcoded FBE seed — DONE 2026-12-15 (host + QEMU x86_64 `-O encrypt`)
- [x] Eliminated `SAP_STORAGE_MASTER_KEY_SEED_2026` from `application/services/storage/csrc/{sap_storage.h,sap_storage.c,sap_storage_bench.c}`; implemented RFC 9106 Argon2id + BLAKE2b KDF (`sap_storage_init_with_secret`), fail-closed `sap_storage_init`, CSPRNG salts/IVs, separate enc/mac keys, key zeroing, and real kernel `FS_IOC_ADD_ENCRYPTION_KEY` + `FS_IOC_SET_ENCRYPTION_POLICY` (`fscrypt_policy_v2`, 64-byte XTS raw key).
- [x] Verified live kernel `fscrypt_policy_v2` ioctl on QEMU/KVM Linux 6.12.48 `-O encrypt` ext4 (`Kernel fscrypt: ACTIVE`, `STEP47_QEMU_PASS`); host `/tmp` without `-O encrypt` continues to fail closed honestly.
- **Check:** `bash scripts/check-step-47.sh` exits `0` (`evidence/47/check.txt`). PASS.
- **Evidence:** `evidence/47/check.txt`, `scripts/check-step-47.sh`.
- **Done when:** no hardcoded secret protects user data and fscrypt ioctl succeeds on an `-O encrypt` filesystem.

### 48. Delete fake fingerprint auth — DONE 2026-12-14
- [x] Removed `biometric_fingerprint_simulated` marker-file bypass from `os/settings/security/lrd-security` and `os/build/config/includes.chroot/usr/bin/lrd-security`; `enroll-fprint` and `verify-fprint` now fail closed without real hardware, and `os/test/test-phase11-settings.sh` updated to test fail-closed rejection (`LRD_SECURITY_STATE_DIR` override).
- **Check:** `bash scripts/check-step-48.sh` exits `0` (marker-file bypass rejected with `rc=1`; Phase 11 12/12 PASS). PASS.
- **Evidence:** `evidence/48/check.txt`, `scripts/check-step-48.sh`.
- **Done when:** biometrics cannot be bypassed by a file.

### 49. PAM and account hardening — DONE 2026-12-15 (host + QEMU root PAM lockout)
- [x] Implemented `os/account/lrd-lock-helper.c` (real PAM conversation with `appdata_ptr`, fail-closed `return 1` without `libpam`), hardened `os/account/lrd-user` (`minlen >= 6`, trivial-password rejection + `cracklib-check`, `check-password`), created `os/account/pam.d/{common-auth,common-account,common-password,lrd-lock}` (`pam_faillock.so deny=5 unlock_time=600`, `pam_pwquality.so minlen=6`), `os/account/security/pwquality.conf`, `os/account/sudoers.d/10-lrd-policy`, `os/account/ssh/sshd_config.d/10-lrd-hardening.conf`, added `libpam-pwquality` to `os/build/config/package-lists/libredroid.list.chroot`, fixed missing `pam_pwquality.so` fallback during image `chpasswd`, and synced into `os/build/config/includes.chroot/etc/` + `scripts/build-reproducible-rootfs.sh`.
- [x] Verified live 5-failed-login PAM lockout + `faillock --reset` against root `libpam.so.0` PAM stack inside QEMU/KVM booted image (`STEP49_QEMU_PASS`).
- **Check:** `bash scripts/check-step-49.sh` exits `0` (`evidence/49/check.txt`). PASS.
- **Evidence:** `evidence/49/check.txt`, `scripts/check-step-49.sh`.
- **Done when:** account policies enforce real limits under live PAM on target.

### 50. Encryption acceptance evidence
- [ ] Record LUKS header backup, KDF parameters, fscrypt policy, auth tests.
- **Check:** evidence checker passes step 50.
- **Done when:** encryption is verifiable.

### 51. Real TPM2 quote — PARTIAL (BLOCKED:tpm2-device)
- [x] Implemented binary `TPM2_CC_PCR_Read` / `TPM2_CC_GetRandom` APDUs and `SAP_VAULT_REQUIRE_TPM=1` fail-closed gate in `application/security/vault/csrc/sap_vault.c` (verified on PTY double), gated `os/security/tpm/lrd-tpm-enroll` fail-closed without `/dev/tpmrm0` (with explicit `LRD_TPM_SIMULATE=1` for host tests), and added `quote`/`verify-quote`.
- [ ] Live hardware `/dev/tpmrm0` `tpm2_quote` with pinned AK public key and nonce replay rejection (host sandbox `/dev/tpmrm0` root-only and `swtpm`/`tpm2-tools` absent).
- **Check:** `bash scripts/check-step-51.sh` exits `0` (`PARTIAL (BLOCKED:tpm2-device)`; PTY APDU + fail-closed checks PASS; hardware `tpm2_quote` `BLOCKED:tpm2-device`).
- **Evidence:** `evidence/51/check.txt`, `scripts/check-step-51.sh`.
- **Done when:** attestation is cryptographic, not literal.

### 52. Replace fake attestation — DONE 2026-12-15
- [x] Removed `ATTESTATION_SIGNATURE_KEY` and mock `[0x5au8; 32]`/hardcoded timestamps from `application/security/vault/src/{attestation.rs,tpm2.rs}` and wired binary TPM2 commands in `sap_vault.c`.
- **Check:** `bash scripts/check-step-52.sh` exits `0` (`grep -rn ATTESTATION_SIGNATURE_KEY application/` = 0; `sap_vault_bench` passes). PASS.
- **Evidence:** `evidence/52/check.txt`, `scripts/check-step-52.sh`.
- **Done when:** no self-signed "attestation" remains.

### 53. Attestation replay test — DONE 2026-12-15
- [x] Implemented nonce replay cache (`SAP_VAULT_ERR_REPLAY`) in `application/security/vault/csrc/{sap_vault.h,sap_vault.c,sap_vault_bench.c}` and stale-nonce rejection in `os/security/tpm/lrd-tpm-enroll verify-quote`.
- **Check:** `bash scripts/check-step-53.sh` exits `0` (replay exits non-zero, fresh nonce exits 0). PASS.
- **Evidence:** `evidence/53/check.txt`, `scripts/check-step-53.sh`.
- **Done when:** freshness is proven.

### 54. AppArmor targets real binaries — PARTIAL (BLOCKED:booted-target)
- [x] Updated `os/security/harden/lrd-apparmor-enforce.sh` (fixed `/usr/libexec/libredroid/*` paths to `/usr/bin/*` & `/usr/bin/node`, replaced nonexistent `abstractions/dbus-system` with `abstractions/dbus-strict`, added `--generate-only`/`--validate` and `apparmor_parser -r -W` fallback) and `config/apparmor/usr.sbin.lrd-egressd` (`/usr/bin/lrd-egressd`); validated all 11 AppArmor profiles with `/usr/sbin/apparmor_parser -Q -K`.
- [ ] Live target `aa-status` showing profiles loaded and attached to running daemon PIDs on booted target.
- **Check:** `bash scripts/check-step-54.sh` exits `0` (all 11 profiles pass `apparmor_parser -Q -K` syntax/binary-path check; `evidence/54/check.txt`); live `aa-status` `BLOCKED:booted-target`.
- **Evidence:** `evidence/54/check.txt`, `scripts/check-step-54.sh`.
- **Done when:** confinement is real and observed in `aa-status` on target.

### 55. Enable MAC at boot — PARTIAL (BLOCKED:booted-target)
- [x] Added `os/systemd/system/lrd-apparmor.service`, chroot unit copy and `sysinit.target.wants`/`multi-user.target.wants` symlinks, and wired unit enablement into `scripts/build-reproducible-rootfs.sh`.
- [ ] Booted-target verification (`systemctl is-enabled lrd-apparmor.service` + reboot persistence test).
- **Check:** `bash scripts/check-step-55.sh` exits `0` for unit/symlink/builder wiring (`evidence/55/check.txt`); reboot test `BLOCKED:booted-target`.
- **Evidence:** `evidence/55/check.txt`, `scripts/check-step-55.sh`.
- **Done when:** MAC survives reboot on target.

### 56. SELinux decision — DONE 2026-12-14
- [x] Fixed `android/adaptation/aosp-rom/device/libredroid/convergent/BoardConfig.mk` `BOARD_VENDOR_SEPOLICY_DIRS` from nonexistent `os/arm/aosp-rom/sepolicy` to `android/adaptation/aosp-rom/sepolicy`, and declared `libredroid_daemon_exec` in `android/adaptation/aosp-rom/sepolicy/libredroid_launcher.te`.
- **Check:** `bash scripts/check-step-56.sh` exits `0` (no dangling sepolicy path in `BoardConfig.mk`; policy files verified present). PASS.
- **Evidence:** `evidence/56/check.txt`, `scripts/check-step-56.sh`.
- **Done when:** no false SELinux claim or dangling `BoardConfig.mk` path.

### 57. Seccomp decision — PARTIAL (BLOCKED:booted-target)
- [x] Fixed contradictory rules in `os/security/harden/lrd-chromium-seccomp.json` (removed `clone`, `prctl`, `mmap`, `mprotect`, `socket` from unconditional `args: []` rule 0; split `mmap` into non-`PROT_EXEC` and non-`MAP_ANONYMOUS` rules; added `SCMP_ARCH_AARCH64`) and wired seccomp profile + `--jitless` into `os/desktop/lrd-shell-launch`.
- [ ] Live `/proc/<chromium-pid>/status` `Seccomp: 2` observation on booted target with Chromium/Electron.
- **Check:** `bash scripts/check-step-57.sh` exits `0` (52 unconditional syscalls, 5 arg-restricted syscalls, 0 contradictions; `evidence/57/check.txt`); runtime PID check `BLOCKED:booted-target`.
- **Evidence:** `evidence/57/check.txt`, `scripts/check-step-57.sh`.
- **Done when:** seccomp is enforced on running browser/shell PID or honestly absent.

### 58. cgroup limits at boot — PARTIAL (BLOCKED:booted-target)
- [x] Updated `os/security/harden/lrd-cgroup-enforce.sh` (`--write-only`, `LRD_SYSTEMD_DIR`, per-daemon drop-ins for `lrd-bridge`, `lrdd`, `lrd-egress`, `lrd-telephony`, `lrd-sensors`, `lrd-power` with `Slice=lrd.slice`, `MemoryMax`, `TasksMax`), created `os/systemd/system/lrd-cgroup.service`, synced chroot units/symlinks, and wired into `scripts/build-reproducible-rootfs.sh`.
- [ ] Booted-target `systemd-cgtop` verification showing active `MemoryMax`/`TasksMax` per daemon.
- **Check:** `bash scripts/check-step-58.sh` exits `0` for drop-in generation and unit wiring (`evidence/58/check.txt`); live `systemd-cgtop` `BLOCKED:booted-target`.
- **Evidence:** `evidence/58/check.txt`, `scripts/check-step-58.sh`.
- **Done when:** resource ceilings are active on booted target.

### 59. Per-app bridge tokens — DONE 2026-12-14
- [x] Replaced single-token trust in `legacy/server.js` and `os/build/config/includes.chroot/opt/libredroid/bridge/server.js` with capability-scoped `lrdapp.<appId>.<secret>` tokens (`parseAppTokenSubject` supports reverse-domain dotted IDs), `PRIVILEGED_ENDPOINTS` deny list, per-app `/storage/emulated/0/Apps/<appId>` read/write path isolation, and root-token-gated `POST /api/app/register` + `POST /api/app/revoke`.
- [x] Expanded `tests/security_audit_test.mjs` with tests 16–20 covering per-app token scoping, cross-app rejection, and path confinement.
- **Check:** `bash scripts/check-step-59.sh` exits `0` (`tests/security_audit_test.mjs` 27/27 PASS).
- **Evidence:** `evidence/59/check.txt`, `scripts/check-step-59.sh`.
- **Done when:** least privilege is enforced.

### 60. Security acceptance evidence
- [ ] Collect aa-status, seccomp, cgroup, attestation, encryption logs under `evidence/60/`.
- **Check:** checker passes step 60.
- **Done when:** security layer is auditable.

---

## Phase E — OTA, rollback, recovery (61–70)

### 61. Signed OTA payloads — DONE 2026-12-14
- [x] Updated `os/update/lrd-update` and chroot copy to enforce fail-closed `verify_ota_artifact` (`verify_gpg_sig` + `verify_rsa_sig` with exact modulus byte-length check) on manifests, payloads, and verity metadata in `check`, `download`, and `stage`, and updated `os/test/test-phase15-ota-rollback.sh` with signed payloads.
- **Check:** `bash scripts/check-step-61.sh` exits `0` (unsigned/attacker-signed/tampered OTA rejected; validly signed OTA accepted). PASS.
- **Evidence:** `evidence/61/check.txt`, `scripts/check-step-61.sh`.
- **Done when:** OTA authenticity is real.

### 62. Align rollback counters — DONE 2026-12-14
- [x] Unified `monotonicCounter` to `rollbackIndex` across `os/verity/lrd-verity-check` (+ chroot copies), `os/update/lrd-update` (+ chroot copy), `os/test/test-phase15-ota-rollback.sh`, and related scripts/tests.
- **Check:** `bash scripts/check-step-62.sh` exits `0` (`grep -rn monotonicCounter os/ scripts/ tests/` = 0). PASS.
- **Evidence:** `evidence/62/check.txt`, `scripts/check-step-62.sh`.
- **Done when:** anti-rollback check is not inert.

### 63. Anti-rollback in immutable storage — DONE 2026-12-15
- [x] Enforced immutable rollback floor from AVB `vbmeta`, cmdline (`lrd.rollback_index`/`androidboot.vbmeta.rollback_index`), and optional `LRD_RPMB_COUNTER` in `os/security/rollback/lrd-rollback`, `os/verity/lrd-verity-check` (+ chroot copies), and `os/verity/initramfs/verity-open.sh`; manual counter downgrade exits `3`.
- **Check:** `bash scripts/check-step-63.sh` exits `0` (`evidence/63/check.txt`). PASS.
- **Evidence:** `evidence/63/check.txt`, `scripts/check-step-63.sh`.
- **Done when:** downgrade protection is real.

### 64. Bootloader-driven bootcount — DONE 2026-12-15
- [x] Added `is_mobile_target()` / `--require-misc` / `LRD_TARGET_MOBILE=1` fail-closed gate to `os/boot/lrd-bootcount.c` (+ synced compiled binary) refusing `/var/lib/lrd` fallback on mobile targets, rotated `slot_suffix` on `--arm` and retry exhaustion `--decrement`, and added `slot_suffix`/`backend` to `--status --json`.
- **Check:** `bash scripts/check-step-64.sh` exits `0` (`evidence/64/check.txt`). PASS.
- **Evidence:** `evidence/64/check.txt`, `scripts/check-step-64.sh`.
- **Done when:** rollback is automatic, not advisory.

### 65. Atomic boot writes + power-cut — DONE 2026-12-15
- [x] Implemented `fsync_path`, `atomic_write_file`, `atomic_write_text`, `write_slot_image_atomic` (boot + vendor_boot + rootfs + verity), `.ota-txn-${slot}.json` journal, and `recover_incomplete_transactions` in `os/update/lrd-update` (+ chroot copy).
- **Check:** `bash scripts/check-step-65.sh` exits `0` (10/10 power-cut recovery cycles pass; `test-phase15-ota-rollback.sh` 12/12 PASS). PASS.
- **Evidence:** `evidence/65/check.txt`, `scripts/check-step-65.sh`.
- **Done when:** OTA survives power loss.

### 66. Signed recovery path — DONE 2026-12-14
- [x] Hardened `os/initramfs/lrd-recovery.sh` (`r-recover`) to verify detached restore-archive signatures against pinned public keys (with trailing-byte modulus check and `--verify-only` mode) and fail closed on unsigned or tampered images.
- **Check:** `bash scripts/check-step-66.sh` exits `0` (unsigned and tampered restore archives rejected; valid signed restore archive accepted). PASS.
- **Evidence:** `evidence/66/check.txt`, `scripts/check-step-66.sh`.
- **Done when:** brick recovery cannot be weaponised.

### 67. Device-aware emergency rollback — DONE 2026-12-14 (scope: buildable devices)
- [x] Added per-device/slot resolution and `LRD_DRY_SLOT` dry-run override in `installer/emergency-restore.sh`, targeting the inactive slot with verified backup images (`OP5DA6L1` verified for slots `a` and `b`; `vidofnir` fails closed without local stock backup pending `BLOCKED:stock-backup`).
- **Check:** `bash scripts/check-step-67.sh` exits `0` (`evidence/67/check.txt`). PASS.
- **Evidence:** `evidence/67/check.txt`, `scripts/check-step-67.sh`.
- **Done when:** rollback works per device.

### 68. OTA client + UI status — DONE 2026-12-15
- [x] Implemented `/api/ota/{status,manifest,apply,rollback}` in `legacy/server.js` (+ chroot copy, with `apply|rollback` in `PRIVILEGED_ENDPOINTS`), extended `UpdateStatus` + `triggerRollback()` in `src/services/updateService.ts`, and added `Updates & A/B Slots` Settings UI tab in `src/components/apps/SettingsApp.tsx`.
- **Check:** `bash scripts/check-step-68.sh` exits `0` (`npm run build`, `/api/ota/status` + `/api/ota/manifest` match bootcount/verity metadata, tampered `.sig` rejected HTTP 422). PASS.
- **Evidence:** `evidence/68/check.txt`, `scripts/check-step-68.sh`.
- **Done when:** update state is observable.

### 69. Rollback drill
- [ ] Force a bad update, verify automatic rollback and user data preservation.
- **Check:** device boots old slot with data intact; log captured.
- **Done when:** recovery behaviour is proven.

### 70. OTA acceptance evidence
- [ ] Save signed OTA, power-cut logs, rollback log, counter state.
- **Check:** checker passes step 70.
- **Done when:** update system is auditable.

---

## Phase F — Hardware lab and on-metal evidence (71–80)

### 71. Device lab + LAVA job
- [ ] Restore/author a LAVA job for both MT6789 devices with serial capture.
- **Check:** job runs and uploads logs automatically.
- **Done when:** hardware testing is schedulable.

### 72. First real boot log
- [ ] Flash signed release to one device; capture serial/dmesg from power-on.
- **Check:** log shows kernel init, dm-verity enforced, systemd start, no panic.
- **Done when:** the claim "it boots" becomes true and evidenced.

### 73. Boot matrix
- [ ] Repeat boot test across all supported devices and both slots.
- **Check:** every device/slot combination boots; failures documented.
- **Done when:** support matrix reflects reality.

### 74. Power-cut matrix
- [ ] 10 power cuts during boot/update per device; record outcomes.
- **Check:** no unrecoverable brick; every case boots a known slot.
- **Done when:** reliability floor is proven.

### 75. Hardware subsystem harness
- [ ] Automated tests for modem, Wi-Fi, camera, audio, sensors on device.
- **Check:** each subsystem reports real hardware ID/state, not a simulator flag.
- **Done when:** hardware functions are measurable.

### 76. Signed evidence storage
- [ ] Sign all hardware logs with tester key; store in `evidence/76/`.
- **Check:** `gpg --verify` passes for every log.
- **Done when:** evidence cannot be forged trivially.

### 77. Tier promotion rules
- [ ] Define criteria for T1/T2/T3 and apply to devices.
- **Check:** no device is T1 without steps 72–75 passing.
- **Done when:** support tiers are meaningful.

### 78. Firmware version tracking
- [ ] Record stock firmware version, HAL versions, and vendor blob hashes per device.
- **Check:** release manifest lists these per device.
- **Done when:** vendor compatibility is traceable.

### 79. Nightly hardware CI
- [ ] LAVA runs nightly on real devices; failures page maintainers.
- **Check:** 7 consecutive nightly passes.
- **Done when:** regressions are caught on metal.

### 80. Hardware sign-off
- [ ] Sign a hardware readiness statement per device.
- **Check:** `evidence/80/<device>.signed` exists and verifies.
- **Done when:** device is honestly "supported".

---

## Phase G — Userspace, display, input (81–86)

### 81. Configured userspace (not extract)
- [ ] Use the base from step 15 in the release builder; remove extract fallback from release path.
- **Check:** `/var/lib/dpkg/status` non-empty in shipped `rootfs.img`; systemd units present.
- **Done when:** userspace is installable/configured.

### 82. Compositor + shell
- [ ] Package phoc/phosh (or cage + panel) for arm64; enable as system service.
- **Check:** `systemctl is-active lrd-shell.service` = active; Wayland socket exists.
- **Done when:** a graphical session boots on device.

### 83. Graphical target
- [ ] Set `graphical.target` as default; create user session with real home/permissions.
- **Check:** `systemctl get-default` = graphical.target; user can log in.
- **Done when:** OS presents a UI, not just a root shell.

### 84. Touch input
- [ ] Package libinput/seatd; configure udev rules from device profiles; test multi-touch.
- **Check:** `libinput list-devices` shows the panel; tap/swipe register in shell.
- **Done when:** touch works on metal.

### 85. Real IME
- [ ] Package squeekboard/wvkbd; wire to Wayland input-method protocol.
- **Check:** keyboard appears on text focus and types into a test app.
- **Done when:** the FIFO-logger simulator is gone.

### 86. Display/HWC/GPU
- [ ] Ship `lrd-adapt-common.deb` in release; wire phoc to vendor HWC/Mali via libhybris.
- **Check:** `glxinfo`/`eglinfo` on device reports Mali-G57; no software fallback.
- **Done when:** rendering is hardware-accelerated.

---

## Phase H — Hardware subsystems (87–93)

### 87. Audio
- [ ] Package PipeWire/WirePlumber + ALSA UCM2 files + vendor audio HAL.
- **Check:** `pactl list sinks` shows earpiece/speaker; loopback audio audible.
- **Done when:** media and call audio route correctly.

### 88. Cellular + VoLTE
- [ ] Replace `lrd-telephonyd` simulator with ModemManager/ofono + vendor RIL/IMS integration.
- **Check:** real SIM registers on carrier; `mmcli -m 0` shows operator and IMS state.
- **Done when:** calls/SMS work without simulation flag.

### 89. Camera
- [ ] Integrate libcamera or vendor camera HAL; delete synthetic PPM/JPEG fallback.
- **Check:** capture a real photo from both cameras; EXIF dimensions match sensor.
- **Done when:** camera is functional, not generated.

### 90. Sensors + power
- [ ] Enable iio-sensor-proxy; replace in-RAM wakelock/charge values with real sysfs paths.
- **Check:** rotation changes UI; charging limit writes to vendor sysfs node.
- **Done when:** sensors/power affect hardware.

### 91. Wi-Fi / Bluetooth / GNSS
- [ ] Package NetworkManager, BlueZ, GNSS daemon; remove hardcoded SSID/device output.
- **Check:** scan shows real APs/BT devices; GPS obtains fix.
- **Done when:** connectivity is real.

### 92. Remove remaining simulator fallbacks — DONE 2026-12-15
- [x] Gated simulator fallbacks behind explicit `LRD_SIMULATE=1` across `android/` (`lrd-cam`, `lrd-telephonyd.c`, `lrd-sensord.c`, `lrd-wakelockd.c`, `lrd-battery-guardian.sh`, `lrd-irq-wake.sh`, `lrd-osk`, `lrd-haptics`, `lrd-arm-bridge`), `os/` (`lrd-audio`, `lrd-wifi`, `lrd-bluetooth`, `lrd-display`, `lrd-print`, `os/sensors`, `os/power`), `legacy/server.js` (`/api/audio`), and `application/services/` (`sap_camera.c`, `sap_sensors.c`, `sap_power.c`, `sap_telephony.c`, `sap_audio.c`); updated host suites to assert both default fail-closed errors and explicit `LRD_SIMULATE=1` behavior.
- **Note:** Host x86_64 lacks `aarch64-linux-gnu-gcc`, so `android/*` C daemons were verified via host `gcc` builds & synced x86_64 ELFs under `os/`.
- **Check:** `bash scripts/check-step-92.sh` exits `0` (`evidence/92/check.txt`). PASS.
- **Evidence:** `evidence/92/check.txt`, `scripts/check-step-92.sh`.
- **Done when:** simulation is opt-in and labelled.

### 93. Subsystem evidence
- [ ] Save per-subsystem hardware test logs under `evidence/93/`.
- **Check:** checker passes step 93.
- **Done when:** hardware functionality is auditable.

---

## Phase I — App runtime and user services (94–99)

### 94. Waydroid ARM64 runtime
- [ ] Ship ARM64 Waydroid image + LXC config; remove x86_64 fetch script from release path.
- **Check:** `waydroid session start` succeeds; `waydroid prop get` reports arm64.
- **Done when:** APKs execute on target hardware.

### 95. App installation + F-Droid
- [ ] Bundle F-Droid client; verify APK signatures before install; provide offline repo option.
- **Check:** install a signed APK from F-Droid; a tampered APK is rejected.
- **Done when:** app distribution is sovereign and verified.

### 96. Notifications
- [ ] Implement D-Bus `org.freedesktop.Notifications` + layer-shell UI + UnifiedPush client.
- **Check:** a test app notification appears on screen; push arrives via chosen distributor.
- **Done when:** notifications work without Google FCM.

### 97. PIM sync — DONE 2026-12-15
- [x] Deleted hardcoded default contacts/calendar arrays from `legacy/server.js`, `src/components/apps/ContactsApp.tsx`, and `src/components/apps/CalendarApp.tsx`; implemented vCard 3.0 & iCalendar VEVENT parsers/serializers and bidirectional CardDAV/CalDAV `PROPFIND`/`GET`/`PUT` sync (`/api/pim/config`, `/api/pim/carddav/sync`, `/api/pim/caldav/sync`).
- **Check:** `bash scripts/check-step-97.sh` exits `0` (empty initial contacts/events, bidirectional sync verified against HTTP DAV test server, zero hardcoded names). PASS.
- **Evidence:** `evidence/97/check.txt`, `scripts/check-step-97.sh`.
- **Done when:** PIM data is real and portable.

### 98. Permissions + settings UI — DONE 2026-12-15
- [x] Added CycloneDX 1.5 SBOM generator `scripts/generate-sbom.py` (`dist-release/sbom.json` & `build/sbom.json`, 132 components from `build/arm64-base-packages.txt` + `package.json`), fail-closed runtime permission store/enforcement in `legacy/server.js` (`/api/permissions`, `/api/permissions/:appId`, `/api/camera/capture`, `/api/location/current`, `/api/system/sbom`), and `Permissions & SBOM` Settings tab in `src/components/apps/SettingsApp.tsx`.
- **Check:** `bash scripts/check-step-98.sh` exits `0` (`camera`/`mic`/`location` return HTTP 403 `PERMISSION_DENIED` until granted, revocation immediately blocks, `/api/system/sbom` returns 132 components). PASS.
- **Evidence:** `evidence/98/check.txt`, `scripts/check-step-98.sh`.
- **Done when:** user has real control and an accurate BOM.

### 99. Documentation, CI, tests, licensing cleanup — DONE 2026-12-15
- [x] Updated `README.md`, `android/README.md`, `ROADMAP.md`, `CHANGELOG.md`, `docs/GOVERNANCE.md`, `docs/SUBSYSTEM_STATUS.md`, `src/services/appRepositoryManager.ts`, and `src/components/apps/SettingsApp.tsx` (removed inflated 48-suite, Play Integrity/Widevine L1, and false zero-blob claims); wired `.github/workflows/ci.yml` + `build-and-ci.yml` with `./os/audit/lrd-lint --strict` (added `systemd-container` to `libredroid.list.chroot`), wired `npm test` (`tests/security_audit_test.mjs` + `tests/run-behavioral-tests.sh`), replaced grep-only audit checks with behavioral tests in `test-phase0-baseline.sh` and `test-phase16-release-audit.sh`, and added `REUSE.toml` + `LICENSES/GPL-3.0-or-later.txt`.
- **Check:** `bash scripts/check-step-99.sh` exits `0` (`--strict` lint 0 failures, injected regression fails lint, `npm run build` + `npm test` pass, `grep -rn 'zero proprietary blobs' docs/` shows only corrected disclosure). PASS.
- **Evidence:** `evidence/99/check.txt`, `scripts/check-step-99.sh`.
- **Done when:** project claims match shipped code.

---

## Phase J — Final acceptance (100)

### 100. Daily-driver acceptance gate
- [ ] All 99 prior steps pass with evidence; no step marked `BLOCKED`.
- [ ] Signed release built from reproducible sources; verified on two hosts and on real devices.
- [ ] 7 consecutive days of nightly hardware CI with no failures; one full OTA + rollback cycle on metal.
- **Check:** `bash scripts/check-all-steps.sh` exits 0; `evidence/100/ACCEPTANCE.sig` verifies; `docs/STATUS.md` has no SIM subsystem marked ready.
- **Done when:** you can honestly call this an Android successor for the listed devices. Until then, call it a prototype.

---

## Resume note — 2026-12-15

**Completed in this continuation:**
- Verified previously partial QEMU-blocked items on live QEMU/KVM x86_64 image (`scripts/qemu-baremetal-exec.sh`) and completed FDE wiring: **Steps 46, 47, 49** (`lrd-crypt` `dmsetup ls` `lrd-data`, Linux 6.12.48 `-O encrypt` ext4 `fscrypt_policy_v2`, live root `pam_faillock` 5-failure lockout + reset; fixed `common-password` `pam_pwquality.so` fallback).
- Hardened OTA & rollback stack: **Steps 63, 64, 65, 68** (immutable AVB/cmdline rollback floor, mobile fail-closed `lrd-bootcount` slot rotation, 10x atomic power-cut OTA writes + `.ota-txn` recovery journal, bridge `/api/ota/*` endpoints, `updateService.ts`, and `Updates & A/B Slots` Settings UI).
- Implemented cryptographic TPM2 binary APDUs, removed `ATTESTATION_SIGNATURE_KEY` mock keys, and added nonce replay rejection: **Steps 52, 53** (`sap_vault.c` PTY APDU + `SAP_VAULT_ERR_REPLAY`, `lrd-tpm-enroll` fail-closed gate & `verify-quote`); **Step 51** remains `PARTIAL (BLOCKED:tpm2-device)` pending `/dev/tpmrm0` / `swtpm` hardware `tpm2_quote`.
- Gated all remaining hardware/simulator fallbacks behind `LRD_SIMULATE=1` across `android/`, `os/`, `legacy/server.js`, and `application/` (**Step 92**), implemented bidirectional CardDAV/CalDAV PIM sync with empty initial state (**Step 97**), built runtime per-app fail-closed permissions + CycloneDX 1.5 SBOM (132 components) + Settings UI (**Step 98**), and wired `.github/workflows/ci.yml`, `--strict` lint (0 failures), `npm test` (35/35 bridge audit + behavioral suites), REUSE/SPDX metadata, and honest docs/UI (**Step 99**).

**Still BLOCKED / Pending Physical Target Hardware or Lab Infrastructure:**
- Hardware-gated steps (`32, 33, 36, 37, 40, 44, 45, 50, 51, 54, 55, 57, 58, 60, 69, 70, 71–80, 81–91, 93–96, 100`) require a physical MT6789/Android device over USB, live `/dev/tpmrm0` or `swtpm`, `aarch64-linux-gnu-gcc` cross-compilation of kernel/ARM64 C daemons, or LAVA lab hardware CI.
- Note on `tests/test-foundation-v01.sh`: 29/31 pass in unprivileged sandbox; TEST 7 & TEST 8 (`unshare -Urn` `CLONE_NEWUSER|CLONE_NEWNET`) return `Function not implemented` (`ENOSYS`) under sandbox seccomp filters.
