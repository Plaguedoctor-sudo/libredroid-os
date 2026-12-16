#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 59 (per-app bridge tokens & capability checks).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/59"
mkdir -p "$EVIDENCE_DIR"

{
    printf '# Step 59 check — per-app scoped bridge tokens and capability isolation\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    cmp -s "${REPO_ROOT}/legacy/server.js" \
           "${REPO_ROOT}/os/build/config/includes.chroot/opt/libredroid/bridge/server.js"
    echo "Bridge server copies in sync: OK"

    node "${REPO_ROOT}/tests/security_audit_test.mjs"

    echo ""
    echo "PASS: per-app scoped tokens, capability checks, and cross-app isolation verified."
} | tee "${EVIDENCE_DIR}/check.txt"
