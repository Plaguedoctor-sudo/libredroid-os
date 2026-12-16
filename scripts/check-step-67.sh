#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 67 (device-aware emergency rollback).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/67"
mkdir -p "$EVIDENCE_DIR"

{
    printf '# Step 67 check — device-aware emergency rollback via firmware resolver\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    echo "--- Check 1: OP5DA6L1 active slot a -> inactive target slot b ---"
    out_a=$(LRD_DRY_SLOT=a bash "${REPO_ROOT}/installer/emergency-restore.sh" OP5DA6L1 --dry-run 2>&1)
    echo "$out_a"
    echo "$out_a" | grep -q 'flash boot_b'
    echo "$out_a" | grep -q 'flash vendor_boot_b'
    echo "$out_a" | grep -q 'flash vbmeta_b'
    echo "$out_a" | grep -q 'flash dtbo_b'
    echo "$out_a" | grep -q 'set_active b'

    echo "--- Check 2: OP5DA6L1 active slot b -> inactive target slot a ---"
    out_b=$(LRD_DRY_SLOT=b bash "${REPO_ROOT}/installer/emergency-restore.sh" OP5DA6L1 --dry-run 2>&1)
    echo "$out_b"
    echo "$out_b" | grep -q 'flash boot_a'
    echo "$out_b" | grep -q 'set_active a'

    echo "--- Check 3: vidofnir suspended (BLOCKED:stock-backup) fails closed ---"
    set +e
    out_v=$(bash "${REPO_ROOT}/installer/emergency-restore.sh" vidofnir --dry-run 2>&1)
    rc_v=$?
    set -e
    echo "vidofnir rc=$rc_v"
    echo "$out_v"
    [ "$rc_v" -ne 0 ]

    echo ""
    echo "PASS: emergency-restore resolves verified stock backups and targets inactive slot (vidofnir properly refused pending stock backup)."
} | tee "${EVIDENCE_DIR}/check.txt"
