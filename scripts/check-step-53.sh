#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 53 (attestation replay rejection).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/53"
mkdir -p "$EVIDENCE_DIR"
TMP="$(mktemp -d /tmp/lrd-step53-XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

{
    printf '# Step 53 check — attestation replay test (fresh nonce passes, stale replay fails)\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    echo "--- Check 1: sap_vault_verify_quote replay test (C vault) ---"
    cat > "$TMP/replay_test.c" <<'EOF'
#include "sap_vault.h"
#include <stdio.h>
#include <string.h>

int main(void) {
    if (sap_vault_init() != SAP_VAULT_OK) return 1;
    uint8_t pcr7[SAP_VAULT_DIGEST_LEN];
    if (sap_vault_read_pcr(SAP_VAULT_PCR_SELECTION_7, pcr7) != SAP_VAULT_OK) return 1;

    uint8_t nonce1[SAP_VAULT_NONCE_LEN];
    for (int i = 0; i < SAP_VAULT_NONCE_LEN; i++) nonce1[i] = (uint8_t)(0x10 + i);

    sap_tpm_quote_t q;
    if (sap_vault_quote(SAP_VAULT_PCR_SELECTION_7, nonce1, &q) != SAP_VAULT_OK) return 1;

    int rc_fresh = sap_vault_verify_quote(&q, nonce1, pcr7);
    printf("fresh quote verify rc=%d (expected 0)\n", rc_fresh);
    if (rc_fresh != SAP_VAULT_OK) return 2;

    int rc_replay = sap_vault_verify_quote(&q, nonce1, pcr7);
    printf("replayed stale-nonce quote verify rc=%d (expected %d SAP_VAULT_ERR_REPLAY)\n", rc_replay, SAP_VAULT_ERR_REPLAY);
    if (rc_replay != SAP_VAULT_ERR_REPLAY) return 3;

    return 0;
}
EOF
    gcc -O2 -Wall -Wextra -Werror -I"${REPO_ROOT}/application/security/vault/csrc" \
        "$TMP/replay_test.c" "${REPO_ROOT}/application/security/vault/csrc/sap_vault.c" \
        -o "$TMP/replay_test"
    "$TMP/replay_test"

    echo "--- Check 2: lrd-tpm-enroll verify-quote stale-nonce replay rejection ---"
    mkdir -p "$TMP/bin" "$TMP/tpmstate"
    cat > "$TMP/bin/tpm2_checkquote" <<'EOF'
#!/usr/bin/env bash
# Shim validating expected nonce argument and RSA signature on quote.msg
ak=""; msg=""; sig=""; q=""
while [ $# -gt 0 ]; do
  case "$1" in
    -u) ak="$2"; shift 2 ;;
    -m) msg="$2"; shift 2 ;;
    -s) sig="$2"; shift 2 ;;
    -q) q="$2"; shift 2 ;;
    *) shift ;;
  esac
done
grep -Fxq "$q" "$msg" && openssl dgst -sha256 -verify "$ak" -signature "$sig" "$msg" >/dev/null 2>&1
EOF
    chmod +x "$TMP/bin/tpm2_checkquote"
    openssl genrsa -out "$TMP/ak.key" 2048 2>/dev/null
    openssl rsa -in "$TMP/ak.key" -pubout -out "$TMP/ak.pub" 2>/dev/null
    NONCE1="a1b2c3d4e5f60718293a4b5c6d7e8f90"
    printf '%s\n' "$NONCE1" > "$TMP/quote.msg"
    openssl dgst -sha256 -sign "$TMP/ak.key" -out "$TMP/quote.sig" "$TMP/quote.msg"

    PATH="$TMP/bin:$PATH" LRD_TPM_STATE_DIR="$TMP/tpmstate" \
        bash "${REPO_ROOT}/os/security/tpm/lrd-tpm-enroll" verify-quote \
        "$TMP/ak.pub" "$TMP/quote.msg" "$TMP/quote.sig" "$NONCE1"

    set +e
    PATH="$TMP/bin:$PATH" LRD_TPM_STATE_DIR="$TMP/tpmstate" \
        bash "${REPO_ROOT}/os/security/tpm/lrd-tpm-enroll" verify-quote \
        "$TMP/ak.pub" "$TMP/quote.msg" "$TMP/quote.sig" "$NONCE1" 2>&1
    rc_rep=$?
    set -e
    echo "lrd-tpm-enroll replay rc=$rc_rep (non-zero required)"
    [ "$rc_rep" -ne 0 ]

    echo ""
    echo "PASS: fresh quote accepted (rc=0) and stale-nonce replay rejected (rc!=0)."
} | tee "${EVIDENCE_DIR}/check.txt"
