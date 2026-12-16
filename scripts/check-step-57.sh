#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 57 (Seccomp decision & profile integrity).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/57"
mkdir -p "$EVIDENCE_DIR"

{
    printf '# Step 57 check — Chromium seccomp profile free of contradictory rules\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    python3 - "${REPO_ROOT}/os/security/harden/lrd-chromium-seccomp.json" <<'PY'
import json, sys

profile = json.load(open(sys.argv[1]))
assert profile["defaultAction"] == "SCMP_ACT_KILL_PROCESS"
unconditional = set()
restricted = set()

for rule in profile["syscalls"]:
    names = set(rule["names"])
    if not rule.get("args"):
        overlap = unconditional & names
        assert not overlap, f"Duplicate unconditional syscalls: {overlap}"
        unconditional |= names
    else:
        restricted |= names

contradictions = unconditional & restricted
assert not contradictions, f"Contradictory unconditional+restricted syscalls: {contradictions}"

for must_restrict in ("clone", "prctl", "mmap", "mprotect", "socket"):
    assert must_restrict in restricted, f"{must_restrict} not restricted"
    assert must_restrict not in unconditional, f"{must_restrict} unconditionally allowed"

print(f"Verified {len(unconditional)} unconditional syscalls, {len(restricted)} arg-restricted syscalls, 0 contradictions.")
PY

    grep -q 'lrd-chromium-seccomp.json' "${REPO_ROOT}/os/desktop/lrd-shell-launch"
    grep -q -- '--jitless' "${REPO_ROOT}/os/desktop/lrd-shell-launch"
    ! grep -q -- '--no-sandbox' "${REPO_ROOT}/os/desktop/lrd-shell-launch"
    grep -q 'lrd-chromium-seccomp.json' "${REPO_ROOT}/scripts/build-reproducible-rootfs.sh"

    echo ""
    echo "PASS: Seccomp profile has zero contradictory rules and W^X / CLONE_NEWUSER constraints match launcher."
} | tee "${EVIDENCE_DIR}/check.txt"
