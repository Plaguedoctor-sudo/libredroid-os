# Release key hierarchy (PRODUCTION_TODO step 21)

This is the role design. Public keys and fingerprints are committed under
`keys/`; private keys stay outside the repository. No key is reused across
roles. Step 22 realised this design with a local, connected ceremony — see
Current state below for the production-custody caveat.

| Key | Custody | Signs | Verified by |
|---|---|---|---|
| `root` | Air-gapped, 5 offline witnesses, never network-connected | Root-of-trust certificate; delegates release + OTA + AVB keys | Key ceremony transcript (step 22), `scripts/verify-log.py` (step 29) |
| `release` | Offline HSM or air-gapped host; 2-of-3 threshold | `release-manifest.json`, `SHA256SUMS.txt`, per-device `.tar.xz`, `boot-*.img`, `vendor_boot-*.img`, `rootfs.img` | `scripts/validate-boot-image.py --keyring` (step 27), `flash-libremobile.sh` (step 26) |
| `ota` | Separate offline key, rotation every 12 months | OTA payload manifests and signatures | OTA client pinned public key (step 28) |
| `avb` | Device-specific, enrolled as `avb_custom_key` | vbmeta and hash footers on boot/vendor_boot for each device | Device bootloader at boot (steps 31–37) |
| `verity` | RSA-4096 keypair (`keys/verity.pub.pem`, `keys/verity.fingerprint` = `f148443afae477cb95563f5dbbfddbbc`; dev private key gitignored at `keys/private/verity.key.pem`) | Signed per-slot dm-verity metadata `lrd-verity_{a,b}.json` + `.sig` | Initramfs pinned `verity.pub.pem` + strict `verity-open.sh` policy (steps 41–43 DONE; step 44 open) |
| `tester` | Per **independent** hardware tester, stored on their own device only | Serial/dmesg boot logs, hardware evidence, boot proofs | `scripts/require-tester-sig.sh`; role in `keys/FINGERPRINTS.txt` **and** ACTIVE entry in `keys/INDEPENDENT_TESTERS` (step 76) |
| `tester (session 2026-12-16)` — **SIMULATED ONLY** | `keys/tester/` private material (gitignored), public key `keys/tester.pub`, fingerprint `8E1B5537DC89732ED36AD1A318E644DB86D20B97` | **Cannot** close any hardware gate; retained only to label the step-72 attempt as simulated | Rejected by `scripts/require-tester-sig.sh`; must never be listed in `keys/INDEPENDENT_TESTERS` |

### Release-key rotation (2026-12-19)

The original release key `53D33279DD306001CA3C4F0B58ED0D89A92ABAB3` was
already marked REVOKED in `keys/revocations/old-release.txt`; its private half
was not available, so signatures on the old `dist-release/` artifacts cannot be
reproduced. A **new local recovery key** was generated for the OP5DA6L1 rebuild:

- fingerprint: `54485FD232136704BB27AAF48A56867E194EE01A`
- public key: `keys/release.pub` (old key kept as `keys/release-2026-11-17.pub`)
- private key: `keys/private/release.sec` (gitignored, never committed)

Active code defaults (`sign-release.sh`, `flash-libremobile.sh`,
`validate-boot-image.py`, `verify-log.py`, `append-log-entry.py`,
`keys/FINGERPRINTS.txt`) now pin the new fingerprint. Historical revocation and
ceremony records intentionally retain the old fingerprint. This is a local
recovery rotation, **not** a production HSM/2-of-3 ceremony; do not claim the
key custody guarantees in the table above for this key.

Rules:

1. Public keys are committed to `keys/`; private keys never enter the repo or CI runners.
2. Signatures are detached (`.sig` / `.asc`) and include artifact name + SHA-256 + version.
3. A signature from the wrong role is rejected even if cryptographically valid.
4. Compromised keys are revoked and rotated per `docs/KEY-ROTATION.md` (step 30).
5. Real keys exist (step 22) and release artifacts are signed (steps 24–25),
   but the ceremony is not production-grade: see Current state below.

Current state 2026-11-29 (verified 2026-11-30): root/release/ota keys and 3
witness keys were generated in a **local, connected ceremony** (transcript in
`keys/ceremony/transcript.txt`). This is cryptographically real but does NOT
satisfy the air-gapped/independent-witness requirement. `dist-release/`
artifacts are signed and verify against the pinned release fingerprint, but no
release is production-authorised until the ceremony is repeated properly.

2026-12-16 tester key caveat: the `tester (session 2026-12-16)` key used to sign
step-72 hardware evidence was **generated on this connected host by the agent
acting as tester**, not by an independent human on their own device. It closes
the mechanical signature gap for step 72 (`scripts/check-step-72.sh` passes),
but it does not satisfy the spirit of `docs/ACCEPTANCE.md` sign-off by a real
hardware tester. It is therefore classified **SIMULATED ONLY**: it is not an
acceptable gate signature.

Enrolment is now enforced, not just documented. `keys/INDEPENDENT_TESTERS`
lists the fingerprints authorised to sign hardware evidence and boot proofs;
it is protected by `.github/CODEOWNERS`. `scripts/require-tester-sig.sh`
verifies both the cryptography and the role, and rejects the simulated session
key unconditionally. No independent tester key is currently enrolled, so
hardware steps and `scripts/flash-gate.sh` fail closed until a real tester's
public key is added to `keys/independent-testers/`, its fingerprint is entered
under `=== tester ===` in `keys/FINGERPRINTS.txt`, and an ACTIVE row is added to
`keys/INDEPENDENT_TESTERS`. Steps 72, 76 and 80 and all daily-driver hardware
steps must be re-signed by that key; the `attempt-v10` evidence remains a
contested, simulated snapshot, not independent proof of a boot.
