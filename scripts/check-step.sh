#!/usr/bin/env bash
# check-step.sh — compute a PRODUCTION_TODO step's verdict from a checker.
#
# The DONE/BLOCKED string in PRODUCTION_TODO.md is deliberately NOT evidence.
# Verdicts come from a dedicated scripts/check-step-NN.sh, or from the generic
# evidence-marker checker. A checker must record evidence/NN/.verified.json
# binding its exit code to git HEAD + UTC; check-step.sh captures an immutable
# run log and verifies that manifest before returning PASS. Any failed gate
# demotes the manifest to FAIL so generate-status.py reflects it.
#
# Usage: bash scripts/check-step.sh <01..100>
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib-verified.sh
source "${ROOT}/scripts/lib-verified.sh"

step="${1:-}"
[[ "$step" =~ ^[0-9]{2,3}$ ]] || { echo "Usage: check-step.sh <step-number>" >&2; exit 2; }

dir="${ROOT}/evidence/${step}"
head="$(lrd_head)"
head_epoch="$(git -C "$ROOT" log -1 --format=%ct 2>/dev/null || printf '0')"
utc="$(lrd_utc)"

fail_step() {
    local msg="$1"
    if [ -d "$dir" ]; then
        local evidence=""
        [ -s "${dir}/check.txt" ] && evidence="$(sha256sum "${dir}/check.txt" | cut -d' ' -f1)"
        write_verified_manifest "$dir" "$step" FAIL 1 "check-step.sh" "$evidence" || true
    fi
    printf 'FAIL: %s\n' "$msg" >&2
    exit 1
}

[ -d "$dir" ] || fail_step "no evidence directory for step $step"

nonempty=0
while IFS= read -r -d '' file; do
    [ -s "$file" ] && nonempty=1
done < <(find "$dir" -maxdepth 1 -type f ! -name '.verified.json' -print0)
[ "$nonempty" -eq 1 ] || fail_step "evidence dir for step $step has no non-empty file"

if [ "$step" != "01" ]; then
    [ -s "${dir}/check.txt" ] || fail_step "step $step has no non-empty evidence/$step/check.txt"
fi

if [ -f "${ROOT}/scripts/check-step-${step}.sh" ]; then
    checker="scripts/check-step-${step}.sh"
else
    checker="scripts/check-step-generic.sh"
fi

tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT
LRD_STEP="$step" LRD_EVIDENCE_DIR="$dir" LRD_GIT_HEAD="$head" \
    bash "${ROOT}/${checker}" >"$tmp" 2>&1
rc=$?

# Immutable run log: unique path (UTC nanoseconds + exit code), never overwritten.
cat "$tmp" | capture_run "$dir" "$step" "$head" "$utc" "$rc" >/dev/null
cat "$tmp"

# Always record the observed exit code. A checker that wrote its own manifest is
# harmless (same verdict), but a stale manifest from an earlier run must never
# survive a passing checker. This is the manifest consumed by generate-status.py.
evidence=""
[ -s "${dir}/check.txt" ] && evidence="$(sha256sum "${dir}/check.txt" | cut -d' ' -f1)"
status=PASS
[ "$rc" -ne 0 ] && status=FAIL
write_verified_manifest "$dir" "$step" "$status" "$rc" "$(basename "$checker")" "$evidence" || true

[ "$rc" -eq 0 ] || fail_step "${checker} exited ${rc} for step $step (manifest demoted to FAIL)"

verify_manifest "$dir" "$step" "$head" "$head_epoch" || \
    fail_step "step $step verdict manifest missing, stale, or not bound to an ancestor of HEAD"

# The PRODUCTION_TODO header is only a veto, never evidence: an OPEN/BLOCKED
# step fails closed even if a checker happens to produce a PASS verdict.
header="$(grep -m1 "^### ${step}\. " "${ROOT}/PRODUCTION_TODO.md" || true)"
if [ -z "$header" ] || printf '%s' "$header" | grep -q 'BLOCKED:' || \
   ! printf '%s' "$header" | grep -qE '\bDONE\b'; then
    fail_step "step $step is OPEN/BLOCKED in PRODUCTION_TODO.md (status string is a veto, not evidence)"
fi

# Hardware steps additionally require a signature from a listed *independent*
# tester. The agent-generated session key is SIMULATED and is rejected here.
HARDWARE_STEPS="32 36 37 40 44 45 50 51 54 55 57 58 60 69 70 71 72 73 74 75 76 77 78 79 80 81 82 83 84 85 86 87 88 89 90 91 93 94 95 96 100"
is_hardware_step() {
    case " ${HARDWARE_STEPS} " in
        *" $1 "*) return 0 ;;
        *) return 1 ;;
    esac
}
if is_hardware_step "$step"; then
    bash "${ROOT}/scripts/require-tester-sig.sh" evidence "$dir" "$step" || \
        fail_step "step $step lacks a valid INDEPENDENT tester signature (SIMULATED keys rejected)"
fi

echo "PASS: step $step computed DONE via ${checker} (HEAD ${head}, manifest verified)"
exit 0
