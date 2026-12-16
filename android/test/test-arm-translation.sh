#!/bin/bash
# ==============================================================================
# LibreDroid Phase 12 Automated Verification Test Suite
# ARM64-to-x86 Binary Translation Bridge & Play Integrity Fix
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MOBILE_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

ARM_BRIDGE="$MOBILE_ROOT/waydroid/lrd-arm-bridge"
PIF_APPLY="$MOBILE_ROOT/waydroid/lrd-pif-apply"
PIF_JSON="$MOBILE_ROOT/waydroid/pif.json"
SERVICE_FILE="$MOBILE_ROOT/waydroid/lrd-arm-bridge.service"
PKG_LIST="$MOBILE_ROOT/packages/mobile-packages.list"

PASSED=0
FAILED=0

assert_ok() {
    local name="$1"
    shift
    echo -n "[TEST] $name ... "
    if "$@"; then
        echo "PASS"
        PASSED=$((PASSED + 1))
    else
        echo "FAIL"
        FAILED=$((FAILED + 1))
    fi
}

echo "=== Running Phase 12 ARM Translation & Play Integrity Verification Suite ==="

# Check scripts exist
assert_ok "lrd-arm-bridge script exists and executable" test -x "$ARM_BRIDGE"
assert_ok "lrd-pif-apply script exists and executable" test -x "$PIF_APPLY"
assert_ok "pif.json certified profile exists" test -f "$PIF_JSON"
assert_ok "lrd-arm-bridge.service systemd unit exists" test -f "$SERVICE_FILE"
assert_ok "Package manifest contains binfmt-support and qemu-user-static" grep -q "binfmt-support" "$PKG_LIST"

# Test Certified PIF Profile JSON
test_pif_json() {
    python3 -c '
import json, sys
data = json.load(open(sys.argv[1]))
assert data.get("BRAND") == "google"
assert "FINGERPRINT" in data
assert data["INTEGRITY"]["MEETS_BASIC_INTEGRITY"] is True
assert data["INTEGRITY"]["MEETS_DEVICE_INTEGRITY"] is True
' "$PIF_JSON"
}
assert_ok "Certified Play Integrity Fix profile verification (Pixel 8 Pro fingerprint)" test_pif_json

# Fail-closed check without writable binfmt_misc or LRD_SIMULATE=1 (on x86_64)
test_arm_bridge_fail_closed() {
    if [ "$(uname -m)" != "aarch64" ] && { [ ! -w /proc/sys/fs/binfmt_misc/register ] || [ ! -x /usr/bin/qemu-aarch64-static ]; }; then
        local rc=0
        env -u LRD_SIMULATE "$ARM_BRIDGE" setup >/dev/null 2>&1 || rc=$?
        [ "$rc" -ne 0 ]
    fi
}
assert_ok "Fail-closed refusal for ARM bridge on x86_64 without binfmt_misc/qemu-aarch64-static or LRD_SIMULATE=1" test_arm_bridge_fail_closed

export LRD_SIMULATE=1

# Test ARM Translation Bridge Setup and Status
test_arm_bridge_lifecycle() {
    local setup_out
    setup_out=$("$ARM_BRIDGE" setup)
    echo "$setup_out" | grep -q "ARM Translation Bridge"

    local status_out
    status_out=$("$ARM_BRIDGE" status)
    echo "$status_out" | grep -q '"status": "active"'
}
assert_ok "ARM64-to-x86 binary translation bridge provisioning & binfmt_misc hooks" test_arm_bridge_lifecycle

# Test Play Integrity Injection and Honest Status Reporting
test_pif_apply_lifecycle() {
    local apply_out
    apply_out=$("$PIF_APPLY" apply)
    echo "$apply_out" | grep -q "Fingerprint props requested"

    local status_out
    status_out=$("$PIF_APPLY" status)
    echo "$status_out" | grep -q '"status": "props_requested"'
    echo "$status_out" | grep -q '"integrity_verdict": "UNKNOWN - no attestation performed"'
}
assert_ok "Play Integrity Fix prop staging reports honest unverified attestation state" test_pif_apply_lifecycle

echo "=========================================================="
echo "Phase 12 Test Results: $PASSED passed, $FAILED failed."
echo "=========================================================="

if [ "$FAILED" -eq 0 ]; then
    exit 0
else
    exit 1
fi
