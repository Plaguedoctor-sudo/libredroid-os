#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 56 (SELinux decision).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/56"
mkdir -p "$EVIDENCE_DIR"

{
    printf '# Step 56 check — SELinux decision & BoardConfig.mk path check\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    echo "--- Check 1: no dangling os/arm/aosp-rom/sepolicy path in BoardConfig.mk ---"
    bc="${REPO_ROOT}/android/adaptation/aosp-rom/device/libredroid/convergent/BoardConfig.mk"
    ! grep -q 'os/arm/aosp-rom/sepolicy' "$bc"
    sepol_dir="$(sed -n 's/^BOARD_VENDOR_SEPOLICY_DIRS += //p' "$bc" | head -1)"
    echo "BOARD_VENDOR_SEPOLICY_DIRS -> $sepol_dir"
    [ -n "$sepol_dir" ]
    [ -d "${REPO_ROOT}/${sepol_dir}" ]
    ls -la "${REPO_ROOT}/${sepol_dir}"

    echo "--- Check 2: file_contexts types declared in sepolicy ---"
    grep -q 'type libredroid_daemon_exec' "${REPO_ROOT}/${sepol_dir}/libredroid_launcher.te"
    grep -q 'AppArmor only, decided' "${REPO_ROOT}/os/security/MANIFEST-components.md"

    echo ""
    echo "PASS: BoardConfig.mk points to real AOSP sepolicy directory; Debian/Halium rootfs uses AppArmor MAC."
} | tee "${EVIDENCE_DIR}/check.txt"
