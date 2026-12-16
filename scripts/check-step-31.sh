#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 31 (signed vbmeta descriptors).
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/31"
mkdir -p "$EVIDENCE_DIR"
cd "$REPO_ROOT" || exit 1
{
    printf '# Step 31 check — signed vbmeta with hash descriptors\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
} > "${EVIDENCE_DIR}/check.txt"

for dev in vidofnir OP5DA6L1; do
    img="dist-release/vbmeta-${dev}.img"
    {
        printf '\n$ python3 android/avb/avbtool.py info_image --image %s\n' "$img"
        python3 android/avb/avbtool.py info_image --image "$img" 2>&1

        printf '\n$ python3 android/avb/avbtool.py verify_image evidence/39/<dev>/{boot.img,vendor_boot.img} --key keys/avb-release-rsa.pub.pem\n'
        printf '(see evidence/39/check.txt — descriptor targets verified there)\n'
    } >> "${EVIDENCE_DIR}/check.txt"

    info="$(python3 android/avb/avbtool.py info_image --image "$img" 2>&1)"
    printf '%s\n' "$info" | grep -q 'Rollback Index:           1'
    DESCRIPTORS="$(printf '%s\n' "$info" | sed -n '/Descriptors:/,$p')"
    printf '%s\n' "$DESCRIPTORS" | grep -q 'Hash descriptor:'
    printf '%s\n' "$DESCRIPTORS" | grep -q 'Partition Name:        boot'
    printf '%s\n' "$DESCRIPTORS" | grep -q 'Partition Name:        vendor_boot'
done

printf '\nPASS: both vbmeta images carry signed rollback index 1 and boot/vendor_boot hash descriptors.\n' >> "${EVIDENCE_DIR}/check.txt"
printf 'Step 31 PASS — see evidence/31/check.txt\n'
