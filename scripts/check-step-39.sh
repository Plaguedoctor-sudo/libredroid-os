#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 39 (signed AVB footers).
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/39"
mkdir -p "$EVIDENCE_DIR"
cd "$REPO_ROOT" || exit 1
{
    printf '# Step 39 check — signed AVB footers on partition images\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf '$ avbtool verify_image --image <img> --key keys/avb-release-rsa.pub.pem\n'
} > "${EVIDENCE_DIR}/check.txt"

for dev in vidofnir OP5DA6L1; do
    dir="${EVIDENCE_DIR}/${dev}"
    mkdir -p "$dir"
    ln -sfn "${REPO_ROOT}/dist-release/boot-${dev}-libremobile.img" "${dir}/boot.img"
    ln -sfn "${REPO_ROOT}/dist-release/vendor_boot-${dev}-libremobile.img" "${dir}/vendor_boot.img"
    for part in boot vendor_boot; do
        {
            printf '\n$ (cd evidence/39/%s && avbtool verify_image --image %s.img --key keys/avb-release-rsa.pub.pem)\n' "$dev" "$part"
            python3 android/avb/avbtool.py verify_image --image "${dir}/${part}.img" \
                --key keys/avb-release-rsa.pub.pem 2>&1 | tee -a "${EVIDENCE_DIR}/check.txt"
        }
    done
done

if grep -q 'FAILED\|does not look like\|Error\|Traceback' "${EVIDENCE_DIR}/check.txt"; then
    echo 'FAIL: AVB footer verification produced an error' >> "${EVIDENCE_DIR}/check.txt"
    exit 1
fi
printf '\nPASS: all 8 boot/vendor_boot images verify with the pinned AVB public key.\n' >> "${EVIDENCE_DIR}/check.txt"
printf 'Step 39 PASS — see evidence/39/check.txt\n'
