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
| `tester` | Per hardware tester, stored on their device only | Serial/dmesg boot logs and hardware evidence | `evidence/NN/*.sig` verification (step 76) |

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
