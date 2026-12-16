#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 48 (delete fake fingerprint auth).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/48"
mkdir -p "$EVIDENCE_DIR"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

{
    printf '# Step 48 check — remove marker-file fingerprint bypass\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    echo "--- Check 1: biometric_fingerprint_simulated absent from tree ---"
    sim=$(grep -rn --exclude="check-step-48.sh" "biometric_fingerprint_simulated" "${REPO_ROOT}/os" "${REPO_ROOT}/android" "${REPO_ROOT}/scripts" 2>/dev/null || true)
    echo "matches: ${sim:-0}"
    [ -z "$sim" ]

    echo "--- Check 2: verify-fprint fails closed even when marker file exists ---"
    mkdir -p "$TMP/sec"
    printf 'right-index-finger\n' > "$TMP/sec/fingerprint_enrolled"
    for script in "${REPO_ROOT}/os/settings/security/lrd-security" \
                  "${REPO_ROOT}/os/build/config/includes.chroot/usr/bin/lrd-security"; do
        set +e
        out=$(LRD_SECURITY_STATE_DIR="$TMP/sec" bash "$script" verify-fprint 2>&1)
        rc=$?
        set -e
        echo "$(basename "$script") rc=$rc -> $out"
        [ "$rc" -ne 0 ]
        echo "$out" | grep -q '"authenticated":false'
    done

    echo "--- Check 3: Phase 11 settings test suite ---"
    LRD_SECURITY_STATE_DIR="$TMP/sec2" bash "${REPO_ROOT}/os/test/test-phase11-settings.sh"

    echo ""
    echo "PASS: fake biometric marker-file bypass removed; verify-fprint fails closed without real hardware."
} | tee "${EVIDENCE_DIR}/check.txt"
