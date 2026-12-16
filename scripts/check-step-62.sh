#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 62 (align rollback counters to rollbackIndex).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/62"
mkdir -p "$EVIDENCE_DIR"

{
    printf '# Step 62 check — unified rollbackIndex field across verity, crypt, update, and tests\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    echo "--- Check 1: grep -rn monotonicCounter os/ scripts/ tests/ == 0 ---"
    matches=$(grep -rn --exclude="check-step-62.sh" "monotonicCounter" \
        "${REPO_ROOT}/os" "${REPO_ROOT}/scripts" "${REPO_ROOT}/tests" 2>/dev/null || true)
    echo "matches: ${matches:-0}"
    [ -z "$matches" ]

    echo "--- Check 2: rollbackIndex used consistently ---"
    grep -rn "rollbackIndex" \
        "${REPO_ROOT}/os/verity/lrd-verity" \
        "${REPO_ROOT}/os/verity/lrd-verity-check" \
        "${REPO_ROOT}/os/crypt/lrd-crypt" \
        "${REPO_ROOT}/os/update/lrd-update" \
        "${REPO_ROOT}/os/security/rollback/lrd-rollback"

    echo "--- Check 3: Phase 15 OTA & anti-rollback suite ---"
    bash "${REPO_ROOT}/os/test/test-phase15-ota-rollback.sh"

    echo ""
    echo "PASS: rollbackIndex unified across verity, crypt, update, rollback, and tests."
} | tee "${EVIDENCE_DIR}/check.txt"
