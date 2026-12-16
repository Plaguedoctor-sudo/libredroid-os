#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Reproducible check for PRODUCTION_TODO step 99 (CI workflows, --strict lint, npm test, honest docs, licensing).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/99"
mkdir -p "$EVIDENCE_DIR"
TMP="$(mktemp -d /tmp/lrd-step99-XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

{
    printf '# Step 99 check — CI workflows, --strict lint, npm test, docs/UI & licensing cleanup\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    echo "--- Check 1: REUSE/SPDX license artifacts & .github/workflows/ci.yml ---"
    test -f "${REPO_ROOT}/REUSE.toml"
    test -f "${REPO_ROOT}/LICENSES/GPL-3.0-or-later.txt"
    test -f "${REPO_ROOT}/.github/workflows/ci.yml"
    grep -q "lrd-lint --strict" "${REPO_ROOT}/.github/workflows/ci.yml"
    grep -q "npm test" "${REPO_ROOT}/.github/workflows/ci.yml"
    grep -q "lrd-lint --strict" "${REPO_ROOT}/.github/workflows/build-and-ci.yml"
    echo "PASS: REUSE.toml, LICENSES/GPL-3.0-or-later.txt, and .github/workflows/ci.yml present"

    echo "--- Check 2: Documentation claim accuracy & zero-blob disclosure ---"
    if grep -rn -i -E "48 mobile|48 suites|48/48" "${REPO_ROOT}/README.md" "${REPO_ROOT}/android/README.md" "${REPO_ROOT}/ROADMAP.md" "${REPO_ROOT}/CHANGELOG.md" 2>/dev/null; then
        echo "FAIL: inflated '48 suites' claim still present"
        exit 1
    fi
    if grep -rn "0 proprietary blobs" "${REPO_ROOT}/README.md" "${REPO_ROOT}/ROADMAP.md" "${REPO_ROOT}/docs/" 2>/dev/null; then
        echo "FAIL: false '0 proprietary blobs' claim still present"
        exit 1
    fi
    echo "PASS: inflated 48-suite and false zero-blob claims removed; only corrected disclosure in docs/:"
    grep -rn -i "zero proprietary blobs" "${REPO_ROOT}/docs/" "${REPO_ROOT}/ROADMAP.md" || true

    echo "--- Check 3: Strict static linter (--strict exits 0) ---"
    (cd "$REPO_ROOT" && ./os/audit/lrd-lint --strict)

    echo "--- Check 4: Injected regression causes --strict linter to fail (CI PR simulation) ---"
    mkdir -p "$TMP/reg_repo/os/audit"
    printf '#!/usr/bin/env bash\nif then broken (\n' > "$TMP/reg_repo/bad.sh"
    chmod +x "$TMP/reg_repo/bad.sh"
    printf '# LibreDroid regression test\n' > "$TMP/reg_repo/README.md"
    printf 'GPL\n' > "$TMP/reg_repo/LICENSE"
    printf 'chg\n' > "$TMP/reg_repo/CHANGELOG.md"
    if "${REPO_ROOT}/os/audit/lrd-lint" "$TMP/reg_repo" --category syntax --strict >/dev/null 2>&1; then
        echo "FAIL: --strict lint did not fail on injected regression"
        exit 1
    fi
    echo "PASS: injected syntax regression rejected by --strict lint (exit 1)"

    echo "--- Check 5: npm run build & npm test ---"
    (cd "$REPO_ROOT" && npm run build && npm test)

    echo "STEP99_PASS"
} 2>&1 | tee "$EVIDENCE_DIR/check.txt"
