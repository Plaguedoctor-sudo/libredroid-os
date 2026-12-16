#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 26 (flasher signature gate).
# Uses a fake fastboot shim: no physical device is touched.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/26"
mkdir -p "$EVIDENCE_DIR"

TMP="$(mktemp -d)"
mkdir -p "${TMP}/gnupg"
chmod 700 "${TMP}/gnupg"
export GNUPGHOME="${TMP}/gnupg"
FAKE_LOG="${TMP}/fastboot-calls.log"
: > "$FAKE_LOG"
export FAKE_LOG
BOOT_SIG="${REPO_ROOT}/dist-release/boot-OP5DA6L1-libremobile.img.sig"
SIG_BACKUP="${TMP}/boot.sig.bak"
ORIG_SIG_HASH="$(sha256sum "$BOOT_SIG" | awk '{print $1}')"

cleanup() {
    if [ -f "$SIG_BACKUP" ]; then
        cp "$SIG_BACKUP" "$BOOT_SIG"
    fi
    rm -rf "$TMP"
}
trap cleanup EXIT

mkdir -p "${TMP}/bin"
cat > "${TMP}/bin/fastboot" <<'SHIM'
#!/usr/bin/env bash
printf 'FAKEFASTBOOT %s\n' "$*" >> "$FAKE_LOG"
case "$*" in
    devices) printf 'FAKEDEVICE\tfastboot\n' ;;
    'getvar product') printf 'product: OP5DA6L1\n' ;;
    'getvar unlocked') printf 'unlocked: yes\n' ;;
    'getvar current-slot') printf 'current-slot: b\n' ;;
    'getvar partition-size:userdata') printf 'partition-size: 0x10000000\n' ;;
    *) printf 'OKAY\n' ;;
esac
SHIM
chmod +x "${TMP}/bin/fastboot"
export PATH="${TMP}/bin:${PATH}"

cd "$REPO_ROOT" || exit 1
{
    printf '# Step 26 check — flasher signature gate (fake-device harness)\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf '\n$ gpg --show-keys --with-colons keys/release.pub | first fpr\n'
    gpg --homedir "${TMP}/gnupg" --show-keys --with-colons keys/release.pub | awk -F: '$1=="fpr"{print $10; exit}'
    printf '\n$ sha256sum dist-release/boot-OP5DA6L1-libremobile.img.sig (before)\n'
    sha256sum "$BOOT_SIG"
} > "${EVIDENCE_DIR}/check.txt"

set +e
bash scripts/flash-libremobile.sh --device OP5DA6L1 --slot b --force \
    > "${EVIDENCE_DIR}/valid.log" 2>&1
VALID_RC=$?
set -e

{
    printf '\n$ bash scripts/flash-libremobile.sh --device OP5DA6L1 --slot b --force\n'
    printf 'exit=%s\n' "$VALID_RC"
    printf 'fastboot flash calls (valid signature):\n'
    grep 'FAKEFASTBOOT flash' "$FAKE_LOG" || true
} >> "${EVIDENCE_DIR}/check.txt"

[ "$VALID_RC" -eq 0 ] || { echo 'FAIL: valid signed bundle did not pass the flasher' >> "${EVIDENCE_DIR}/check.txt"; exit 1; }
grep -q 'Signature verification passed against 53D33279DD306001CA3C4F0B58ED0D89A92ABAB3' "${EVIDENCE_DIR}/valid.log" || {
    echo 'FAIL: valid signature not reported' >> "${EVIDENCE_DIR}/check.txt"; exit 1; }
grep -q 'FAKEFASTBOOT flash boot_b' "$FAKE_LOG" || {
    echo 'FAIL: no boot_b flash call in valid run' >> "${EVIDENCE_DIR}/check.txt"; exit 1; }

cp "$BOOT_SIG" "$SIG_BACKUP"
printf 'TRAILING GARBAGE AFTER ARMORED SIGNATURE\n' >> "$BOOT_SIG"
: > "$FAKE_LOG"
set +e
bash scripts/flash-libremobile.sh --device OP5DA6L1 --slot b --force \
    > "${EVIDENCE_DIR}/tamper.log" 2>&1
TAMPER_RC=$?
set -e
cp "$SIG_BACKUP" "$BOOT_SIG"
RESTORED_SIG_HASH="$(sha256sum "$BOOT_SIG" | awk '{print $1}')"

{
    printf '\n$ printf "TRAILING GARBAGE AFTER ARMORED SIGNATURE" >> boot-OP5DA6L1-libremobile.img.sig\n'
    printf '$ bash scripts/flash-libremobile.sh --device OP5DA6L1 --slot b --force\n'
    printf 'exit=%s (non-zero required)\n' "$TAMPER_RC"
    printf 'fastboot flash calls (tampered signature):\n'
    grep 'FAKEFASTBOOT flash' "$FAKE_LOG" || true
    printf '\n$ sha256sum dist-release/boot-OP5DA6L1-libremobile.img.sig (restored)\n'
    sha256sum "$BOOT_SIG"
} >> "${EVIDENCE_DIR}/check.txt"

[ "$TAMPER_RC" -ne 0 ] || { echo 'FAIL: tampered signature was accepted' >> "${EVIDENCE_DIR}/check.txt"; exit 1; }
grep -q 'Signature verification failed against pinned release key' "${EVIDENCE_DIR}/tamper.log" || {
    echo 'FAIL: tamper rejection message missing' >> "${EVIDENCE_DIR}/check.txt"; exit 1; }
if grep -q 'FAKEFASTBOOT flash' "$FAKE_LOG"; then
    echo 'FAIL: flash calls reached the device with a tampered signature' >> "${EVIDENCE_DIR}/check.txt"
    exit 1
fi
[ "$ORIG_SIG_HASH" = "$RESTORED_SIG_HASH" ] || {
    echo 'FAIL: signature file was not restored exactly' >> "${EVIDENCE_DIR}/check.txt"; exit 1; }

mv "$BOOT_SIG" "${TMP}/boot.sig.missing"
: > "$FAKE_LOG"
set +e
bash scripts/flash-libremobile.sh --device OP5DA6L1 --slot b --force \
    > "${EVIDENCE_DIR}/unsigned.log" 2>&1
UNSIGNED_RC=$?
set -e
cp "$SIG_BACKUP" "$BOOT_SIG"

{
    printf '\n$ mv dist-release/boot-OP5DA6L1-libremobile.img.sig /tmp/.../boot.sig.missing\n'
    printf '$ bash scripts/flash-libremobile.sh --device OP5DA6L1 --slot b --force\n'
    printf 'exit=%s (non-zero required)\n' "$UNSIGNED_RC"
    printf 'fastboot flash calls (missing signature):\n'
    grep 'FAKEFASTBOOT flash' "$FAKE_LOG" || true
} >> "${EVIDENCE_DIR}/check.txt"

[ "$UNSIGNED_RC" -ne 0 ] || { echo 'FAIL: unsigned image was accepted' >> "${EVIDENCE_DIR}/check.txt"; exit 1; }
if grep -q 'FAKEFASTBOOT flash' "$FAKE_LOG"; then
    echo 'FAIL: flash calls reached the device without a signature' >> "${EVIDENCE_DIR}/check.txt"
    exit 1
fi
[ "$ORIG_SIG_HASH" = "$(sha256sum "$BOOT_SIG" | awk '{print $1}')" ] || {
    echo 'FAIL: signature file was not restored exactly after unsigned case' >> "${EVIDENCE_DIR}/check.txt"; exit 1; }

printf '\nPASS: valid signed bundle flashes; corrupted and missing signatures exit before any fastboot flash; artifact restored byte-for-byte.\n' >> "${EVIDENCE_DIR}/check.txt"
printf 'Step 26 PASS — see evidence/26/check.txt\n'
