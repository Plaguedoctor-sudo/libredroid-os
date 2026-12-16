# AVB support and enrollment verdicts (PRODUCTION_TODO step 38)

Status verified 2026-11-30. This document records which devices can actually
enroll the LibreMobile AVB public key. It is deliberately more restrictive than
`devices/README.md`: a buildable image is not the same as a device that trusts
our key.

Published key: `keys/avb-release-rsa.pub.pem` (SHA-256_RSA4096, public-key
SHA-1 `7c8c3db85c06a18fb699991a9baf82e325e69648`, avbtool 1.3.0).

| Device | Codename | Release image | `avb_custom_key` enrollment | Verdict |
|---|---|---|---|---|
| Volla Phone X23 | `vidofnir` | Built locally but **SUSPENDED**: `dtbo` and three `vbmeta` stock partitions were never backed up (`BLOCKED:stock-backup`) | Not attempted; no device attached | **NOT VERIFIED — do not advertise as verified boot** |
| OnePlus Pad Go | `OP5DA6L1` | Buildable; local image validation and signed-flasher gate pass | Not attempted; `fastboot devices` is empty (`BLOCKED:device`) | **NOT VERIFIED — on-metal boot and key enrollment pending** |

## blockers that must clear before either verdict can change

1. Step 31: the shipped `vbmeta-*.img` files contain **no hash descriptors**, so
   there is nothing for a bootloader to verify for `boot`/`vendor_boot`/`dtbo`.
2. Step 32: no physical device reports a matching `avb_custom_key` hash.
3. Step 37: no AVB tamper test has been run on hardware.

No device in this matrix is advertised as having verified boot until all three
blockers are cleared with signed evidence under `evidence/32/` and `evidence/37/`.
