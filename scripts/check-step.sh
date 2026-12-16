#!/usr/bin/env bash
# check-step.sh — verify that a PRODUCTION_TODO step has reproducible evidence.
# Usage: bash scripts/check-step.sh <01..100>
#
# Hardened in Phase 0 of BARE_METAL_READINESS_PLAN.md:
#   - a step is DONE only if the header in PRODUCTION_TODO.md is marked DONE
#   - the evidence directory must contain at least one non-empty regular file
#   - steps 02..99 must carry evidence/NN/check.txt (step 01 uses its own
#     inventory files: dist.sha256, files.txt, blob-inventory.txt)
#   - when a dedicated scripts/check-step-NN.sh exists it is executed; its
#     exit code is the verdict (this validates the step's real check command,
#     not merely the presence of a status string)
# Status strings are never accepted as evidence on their own.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
step="${1:-}"
[[ "$step" =~ ^[0-9]{2,3}$ ]] || { echo "Usage: check-step.sh <step-number>" >&2; exit 2; }

dir="${REPO_ROOT}/evidence/${step}"
[ -d "$dir" ] || { echo "FAIL: no evidence directory for step $step" >&2; exit 1; }

nonempty=0
while IFS= read -r -d '' file; do
    [ -s "$file" ] && nonempty=1
done < <(find "$dir" -maxdepth 1 -type f -print0)
[ "$nonempty" -eq 1 ] || { echo "FAIL: evidence dir for step $step has no non-empty file" >&2; exit 1; }

plan="${REPO_ROOT}/PRODUCTION_TODO.md"
grep -q "^### ${step}\..*DONE" "$plan" || {
    echo "FAIL: step $step not marked DONE in PRODUCTION_TODO.md" >&2
    exit 1
}

if [ "$step" != "01" ]; then
    [ -s "$dir/check.txt" ] || {
        echo "FAIL: step $step has no non-empty evidence/$step/check.txt" >&2
        exit 1
    }
fi

dedicated="${REPO_ROOT}/scripts/check-step-${step}.sh"
if [ -f "$dedicated" ]; then
    if ! out="$(bash "$dedicated" 2>&1)"; then
        echo "FAIL: dedicated check-step-${step}.sh failed" >&2
        printf '%s\n' "$out" >&2
        exit 1
    fi
    echo "PASS: step $step has evidence and its dedicated checker passes"
else
    echo "PASS: step $step has evidence and is marked DONE (no dedicated checker)"
fi
