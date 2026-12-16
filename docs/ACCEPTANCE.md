# Acceptance Policy — what "done", "usable" and "production" mean

Referenced by `PRODUCTION_TODO.md` and `docs/INSTALL.md`. All 100 steps use these definitions.

## Definitions

- **DONE**: every substep checked, the check protocol passes, and evidence is saved in `evidence/NN/`. `bash scripts/check-step.sh NN` exits 0.
- **BLOCKED:<resource>**: a check cannot run because hardware, vendor signing keys, a complete stock backup, or external infrastructure is unavailable. The step remains unchecked; no downstream step may claim success.
- **USABLE**: the device boots the signed image, dm-verity is enforced, the user can complete a task (call, install an app, connect to Wi-Fi) with real hardware, and serial evidence exists.
- **PRODUCTION**: all 100 steps DONE; two independent hosts reproduce identical hashes; 7 consecutive nightly hardware-CI runs pass; a full signed OTA + rollback cycle succeeds on metal.

## Hard gates

1. **No signature, no flash.** `flash-libremobile.sh` and the OTA client must refuse unsigned or untrusted images. PASS = a tampered signature is rejected before any device write.
2. **No hardware log, no "supported".** A device is not advertised as supported without a tester-signed serial/dmesg boot log (`evidence/72/`).
3. **No fake verdicts.** Simulated TPM/Secure Boot/attestation/FBE outputs must be labelled SIMULATED and never used as evidence for a gate.
4. **No vendor blobs in git.** Proprietary images stay in gitignored local backups; release manifests must itemize every vendor binary they carry.
5. **No silent fallback.** Missing firmware, missing signing key, missing verity metadata, or missing real modem must fail closed — never print success.
6. **Checks are reproducible.** A verifier can re-run the exact command from evidence and obtain the same result.

## Sign-off

- Steps 1–60 require a code reviewer signature in `evidence/NN/check.txt` or `*.sig`.
- Steps 61–100 require a tester signature attached to the hardware log.
- Step 100 requires both, plus a signed release manifest from step 25.

Until step 100 passes, the correct public description is: **prototype with a real boot/verity core, not an Android successor**.
