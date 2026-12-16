#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 52 (delete hardcoded attestation key/PCR/timestamp).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/52"
mkdir -p "$EVIDENCE_DIR"

{
    printf '# Step 52 check — remove ATTESTATION_SIGNATURE_KEY & hardcoded PCR/timestamp\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    echo "--- Check 1: ATTESTATION_SIGNATURE_KEY absent from application/ ---"
    matches=$(grep -rn "ATTESTATION_SIGNATURE_KEY" "${REPO_ROOT}/application/" 2>/dev/null || true)
    echo "ATTESTATION_SIGNATURE_KEY matches: ${matches:-0}"
    [ -z "$matches" ]

    echo "--- Check 2: no hardcoded mock PCR [0x5au8; 32] or timestamp 1763164800000u64 in vault/src ---"
    ! grep -rn "1763164800000" "${REPO_ROOT}/application/security/vault/src/"
    ! grep -rn "0x5au8; 32" "${REPO_ROOT}/application/security/vault/src/"
    grep -q "tpm2_quote" "${REPO_ROOT}/application/security/vault/src/attestation.rs"
    grep -q "tpm2_checkquote" "${REPO_ROOT}/application/security/vault/src/attestation.rs"
    grep -q "/dev/tpmrm0" "${REPO_ROOT}/application/security/vault/src/attestation.rs"
    grep -q "tpm2_unseal" "${REPO_ROOT}/application/security/vault/src/tpm2.rs"

    echo "--- Check 3: rebuild sap_vault C suite and verify dynamic runtime quote/attestation ---"
    make -C "${REPO_ROOT}/application/security/vault/csrc" clean >/dev/null
    make -C "${REPO_ROOT}/application/security/vault/csrc"
    "${REPO_ROOT}/application/security/vault/csrc/sap_vault_bench"

    echo ""
    echo "PASS: ATTESTATION_SIGNATURE_KEY and hardcoded PCR7/timestamp removed; attestation uses /dev/tpmrm0 + tpm2_quote/checkquote."
} | tee "${EVIDENCE_DIR}/check.txt"
