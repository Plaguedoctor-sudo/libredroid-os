#!/usr/bin/env bash
# check-all-steps.sh — run check-step.sh for every PRODUCTION_TODO step (01..100).
# Exits 0 only if all 100 steps are DONE with reproducible evidence.
# Required by PRODUCTION_TODO step 100 (daily-driver acceptance gate).
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
checker="${REPO_ROOT}/scripts/check-step.sh"
failed=0
passed=0

for n in $(seq 1 100); do
    step="$(printf '%03d' "$n")"
    if [ "$n" -lt 100 ]; then step="$(printf '%02d' "$n")"; fi
    if bash "$checker" "$step" >/dev/null 2>&1; then
        passed=$((passed + 1))
    else
        printf 'FAIL: step %s\n' "$step" >&2
        failed=$((failed + 1))
    fi
done

printf 'check-all-steps: %d passed, %d failed, 100 total\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
