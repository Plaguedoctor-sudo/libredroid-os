#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 54 (AppArmor targets real binaries).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/54"
mkdir -p "$EVIDENCE_DIR"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

{
    printf '# Step 54 check — AppArmor profiles target real /usr/bin paths and parse cleanly\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    echo "--- Check 1: no nonexistent /usr/libexec/libredroid paths remain ---"
    bad=$(grep -rn "/usr/libexec/libredroid" "${REPO_ROOT}/os/security/harden/lrd-apparmor-enforce.sh" "${REPO_ROOT}/config/apparmor" 2>/dev/null || true)
    echo "matches: ${bad:-0}"
    [ -z "$bad" ]

    echo "--- Check 2: generate profiles and validate with apparmor_parser ---"
    LRD_APPARMOR_DIR="$TMP/aa" bash "${REPO_ROOT}/os/security/harden/lrd-apparmor-enforce.sh" --validate 2>&1
    for p in "$TMP/aa"/* "${REPO_ROOT}/config/apparmor"/* "${REPO_ROOT}/os/build/config/includes.chroot/etc/apparmor.d"/*; do
        [ -f "$p" ] || continue
        /usr/sbin/apparmor_parser -Q -K "$p" >/dev/null
        echo "apparmor_parser OK: $(basename "$p")"
    done

    echo "--- Check 3: verify profile attachments match installed binary paths ---"
    grep -q 'profile lrdd /usr/bin/lrdd' "$TMP/aa/usr.bin.lrdd"
    grep -q 'profile lrd-telephonyd /usr/bin/lrd-telephonyd' "$TMP/aa/usr.bin.lrd-telephonyd"
    grep -q 'profile lrd-sensord /usr/bin/lrd-sensord' "$TMP/aa/usr.bin.lrd-sensord"
    grep -q 'profile lrd-bridge /usr/bin/node' "$TMP/aa/usr.bin.lrd-bridge"
    grep -q '/usr/bin/lrd-egressd' "${REPO_ROOT}/config/apparmor/usr.sbin.lrd-egressd"

    echo ""
    echo "PASS: all AppArmor profiles target real binary paths and compile cleanly with apparmor_parser."
} | tee "${EVIDENCE_DIR}/check.txt"
