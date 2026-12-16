# Key rotation and revocation procedure (PRODUCTION_TODO step 30)

**Reality check:** the current ceremony (step 22) is local and not air-gapped;
this procedure must be repeated with five human witnesses on an air-gapped host
before production. The drill below is cryptographic, not a full organisational
ceremony.

## Rotation

1. Generate a new release key on the offline signing host; never reuse the old key.
2. Root key signs a rotation statement: old fingerprint, new fingerprint, date, reason.
3. Commit the new public key to `keys/release-rotated.pub` and update `RELEASE_FPR`
   in `flash-libremobile.sh`, `validate-boot-image.py` and `docs/KEYS.md`.
4. Re-sign all release artifacts with the new key (`scripts/sign-release.sh`),
   append entries to `keys/transparency.log` via the signed chain, and publish a
   new release version. Old artifacts are not silently re-labelled.
5. Verify with `RELEASE_FPR=<new> scripts/sign-release.sh verify dist-release`.

## Revocation

1. Root key signs a revocation statement naming the compromised fingerprint.
2. Add the revocation to `keys/revocations/` and to the transparency log.
3. Verifiers must reject signatures from the revoked fingerprint even if the
   signature itself is mathematically valid.
4. Devices that pin the old key require an authenticated OTA (step 61) carrying
   the new pinned key; an unsigned key swap is not permitted.

## Drill result

See `evidence/30/check.txt`: an old-key signature was accepted under the old
pin, rejected under the new pin; a new-key signature was rejected under the old
pin and accepted under the new pin; root-signed revocation statement verified.
