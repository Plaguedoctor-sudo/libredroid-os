#!/usr/bin/env bash
# check-step.sh — verify that a PRODUCTION_TODO step has reproducible evidence.
# Usage: bash scripts/check-step.sh <01..100>
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
step="${1:-}"
[[ "$step" =~ ^[0-9]{2,3}$ ]] || { echo "Usage: check-step.sh <step-number>" >&2; exit 2; }

dir="${REPO_ROOT}/evidence/${step}"
[ -d "$dir" ] || { echo "FAIL: no evidence directory for step $step" >&2; exit 1; }
[ -n "$(ls -A "$dir")" ] || { echo "FAIL: evidence directory for step $step is empty" >&2; exit 1; }

plan="${REPO_ROOT}/PRODUCTION_TODO.md"
grep -q "^### ${step}\..*DONE" "$plan" || {
    echo "FAIL: step $step not marked DONE in PRODUCTION_TODO.md" >&2
    exit 1
}

echo "PASS: step $step has evidence and is marked DONE"
