<!-- SPDX-License-Identifier: GPL-3.0-or-later -->
# Changelog

All notable changes verified in the LibreDroid OS working tree are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

> **REMOVED TREE NOTICE:** Earlier mentions of the `freestack/` subsystem (threshold Minisign signing, hermetic musl/dinit toolchain, multi-party rebuild attestations) referred to files removed from the working tree and are **not shipped**. See `docs/STATUS.md` and `PRODUCTION_TODO.md` for live verification status.

## [Unreleased / 0.1.0-alpha]

### Added & Verified (Host + QEMU/KVM x86_64)
- **Userspace & Reproducible Base**: Pinned Debian Bookworm ARM64 snapshot base (`scripts/prepare-arm64-base.sh`), CycloneDX 1.5 SBOM generator (`scripts/generate-sbom.py`), and Settings SBOM Viewer UI.
- **Cryptography & Release Signing**: Real Ed25519 release signatures + RSA-4096 verity/AVB signatures, key transparency log, Argon2id/BLAKE2b + kernel `fscrypt_policy_v2` FBE verified on live QEMU `-O encrypt` ext4, FDE via `lrd-crypt open-data` wired in initramfs, and TPM2 binary APDU / nonce replay protection (hardware `/dev/tpmrm0` `tpm2_quote` remains hardware-blocked).
- **Authentication & Mandatory Access Control**: PAM `faillock` root lockout verified in live QEMU/KVM, AppArmor profiles parsed (`apparmor_parser -Q -K`), and cgroups v2 / seccomp-BPF hardening wired.
- **Per-App Bridge Security & Runtime Permissions**: Scoped `lrdapp.<appId>.<secret>` bridge tokens, path traversal/canary IDS, and fail-closed runtime permission toggles (`camera`, `microphone`, `location`, `contacts`, `calendar`, `storage`) enforced before hardware handlers.
- **OTA & Anti-Rollback**: Fail-closed A/B slot bootcount (`lrd-bootcount`), immutable cmdline/AVB rollback floor (`lrd-rollback`), atomic OTA slot writes + transaction journal (`lrd-update`), bridge `/api/ota/*` endpoints, and `Updates & A/B Slots` Settings UI.
- **PIM & Simulator Gating**: Bidirectional CardDAV/CalDAV PIM sync (zero hardcoded fake contacts/events) and explicit `LRD_SIMULATE=1` gating across `android/`, `os/settings/`, `os/audio/`, and `application/` C libraries.
- **CI & Linting**: `.github/workflows/ci.yml` running `npm test`, `npm run build`, `./os/audit/lrd-lint --strict`, and host test suites.

