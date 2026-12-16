#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 34 (vbmeta in bundle + flash).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/34"
mkdir -p "$EVIDENCE_DIR"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cd "$REPO_ROOT" || exit 1
{
    printf '# Step 34 check — vbmeta packaged and flashed per slot\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf '\n$ bash scripts/package-libremobile-release.sh %s\n' "${TMP}/dist"
    bash scripts/package-libremobile-release.sh "${TMP}/dist" > "${EVIDENCE_DIR}/package.log" 2>&1
    printf 'exit=0\n'
    for dev in vidofnir OP5DA6L1; do
        printf '\n$ tar -tf %s/libremobile-1.0-rc-%s.tar.xz | grep vbmeta.img\n' "${TMP}/dist" "$dev"
        tar -tf "${TMP}/dist/libremobile-1.0-rc-${dev}.tar.xz" | grep 'vbmeta.img'
    done
} > "${EVIDENCE_DIR}/check.txt"

mkdir -p "${TMP}/bin"
cat > "${TMP}/bin/fastboot" <<'SHIM'
#!/usr/bin/env bash
printf 'FAKEFASTBOOT %s\n' "$*" >> "$FAKE_LOG"
case "$*" in
    devices) printf 'FAKEDEVICE\tfastboot\n' ;;
    'getvar product') printf 'product: OP5DA6L1\n' ;;
    'getvar unlocked') printf 'unlocked: yes\n' ;;
    'getvar current-slot') printf 'current-slot: b\n' ;;
    *) printf 'OKAY\n' ;;
esac
SHIM
chmod +x "${TMP}/bin/fastboot"
export FAKE_LOG="${TMP}/fastboot.log"
: > "$FAKE_LOG"
export PATH="${TMP}/bin:${PATH}"

set +e
bash scripts/flash-libremobile.sh --dry-run --device OP5DA6L1 --slot b --force \
    > "${EVIDENCE_DIR}/flash-dry-run.log" 2>&1
RC=$?
set -e

{
    printf '\n$ bash scripts/flash-libremobile.sh --dry-run --device OP5DA6L1 --slot b --force\n'
    printf 'exit=%s\n' "$RC"
    printf '\n$ grep "DRY-RUN fastboot.*flash vbmeta_b" evidence/34/flash-dry-run.log\n'
    grep 'DRY-RUN fastboot.*flash vbmeta_b' "${EVIDENCE_DIR}/flash-dry-run.log"
} >> "${EVIDENCE_DIR}/check.txt"

[ "$RC" -eq 0 ] || { echo 'FAIL: dry-run flasher exited non-zero' >> "${EVIDENCE_DIR}/check.txt"; exit 1; }
grep -q 'DRY-RUN fastboot.*flash vbmeta_b' "${EVIDENCE_DIR}/flash-dry-run.log" || {
    echo 'FAIL: no vbmeta_b flash call in dry run' >> "${EVIDENCE_DIR}/check.txt"; exit 1; }
for dev in vidofnir OP5DA6L1; do
    CONTENTS="$(tar -tf "${TMP}/dist/libremobile-1.0-rc-${dev}.tar.xz")"
    printf '%s\n' "$CONTENTS" | grep -q 'vbmeta.img' || {
        echo "FAIL: vbmeta.img missing from ${dev} bundle" >> "${EVIDENCE_DIR}/check.txt"; exit 1; }
done

printf '\nPASS: both bundles contain vbmeta.img; dry-run flashes vbmeta_b with slot targeting.\n' >> "${EVIDENCE_DIR}/check.txt"
printf 'Step 34 PASS — see evidence/34/check.txt\n'
