#!/bin/bash
# ==============================================================================
# LibreDroid Phase 11 Automated Verification Test Suite
# Native System Settings & Connectivity Suite
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

WIFI_CTL="$REPO_ROOT/os/settings/net/lrd-wifi"
BT_CTL="$REPO_ROOT/os/settings/bluetooth/lrd-bluetooth"
DISPLAY_CTL="$REPO_ROOT/os/settings/display/lrd-display"
SECURITY_CTL="$REPO_ROOT/os/settings/security/lrd-security"
SETTINGS_HUB="$REPO_ROOT/os/settings/lrd-settings"
PKG_LIST="$REPO_ROOT/os/build/config/package-lists/libredroid.list.chroot"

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

echo "=== Running Phase 11 Settings & Connectivity Verification Suite ==="

# Check scripts exist
assert_ok "lrd-wifi script exists and executable" test -x "$WIFI_CTL"
assert_ok "lrd-bluetooth script exists and executable" test -x "$BT_CTL"
assert_ok "lrd-display script exists and executable" test -x "$DISPLAY_CTL"
assert_ok "lrd-security script exists and executable" test -x "$SECURITY_CTL"
assert_ok "lrd-settings hub exists and executable" test -x "$SETTINGS_HUB"
assert_ok "Package manifest contains fprintd and libpam-fprintd" grep -q "fprintd" "$PKG_LIST"
assert_ok "Package manifest contains systemd-timesyncd" grep -q "systemd-timesyncd" "$PKG_LIST"

# Fail-closed check without Wi-Fi/BT/Wayland hardware or LRD_SIMULATE=1
test_settings_fail_closed() {
    local rc=0
    env -u LRD_SIMULATE "$WIFI_CTL" scan >/dev/null 2>&1 || rc=$?
    [ "$rc" -ne 0 ]
    rc=0
    env -u LRD_SIMULATE "$BT_CTL" scan >/dev/null 2>&1 || rc=$?
    [ "$rc" -ne 0 ]
    rc=0
    env -u LRD_SIMULATE -u WAYLAND_DISPLAY "$DISPLAY_CTL" scale 1.5 >/dev/null 2>&1 || rc=$?
    [ "$rc" -ne 0 ]
    rc=0
    env -u LRD_SIMULATE "$SETTINGS_HUB" status >/dev/null 2>&1 || rc=$?
    [ "$rc" -ne 0 ]
}
assert_ok "Settings tools fail closed without real hardware or LRD_SIMULATE=1" test_settings_fail_closed

export LRD_SIMULATE=1

# Test Wi-Fi Manager (explicit LRD_SIMULATE=1)
test_wifi() {
    local out
    out=$("$WIFI_CTL" scan); echo "$out" | grep -q "SSID"
    out=$("$WIFI_CTL" connect "LibreDroid-TestNet" "Secret123"); echo "$out" | grep -q "Successfully connected"
    out=$("$WIFI_CTL" portal); echo "$out" | grep -q '"captive_portal":false'
    out=$("$WIFI_CTL" hotspot "TestHotspot" "Key999"); echo "$out" | grep -q "active on 192.168.43.1"
    out=$("$WIFI_CTL" hotspot-stop); echo "$out" | grep -q "deactivated"
}
assert_ok "Wi-Fi scanning, connection, captive portal check, and hotspot tethering" test_wifi

# Test Bluetooth Manager
test_bluetooth() {
    local out
    out=$("$BT_CTL" scan); echo "$out" | grep -q "Device"
    out=$("$BT_CTL" pair "00:1A:7D:DA:71:13"); echo "$out" | grep -q "Successfully paired"
    out=$("$BT_CTL" profile "00:1A:7D:DA:71:13" hfp); echo "$out" | grep -q "profile set to: hfp"
    out=$("$BT_CTL" profile "00:1A:7D:DA:71:13" a2dp); echo "$out" | grep -q "profile set to: a2dp"
    out=$("$BT_CTL" status); echo "$out" | grep -q "a2dp_sink"
}
assert_ok "Bluetooth scanning, trusted pairing, and A2DP/HFP profile selection" test_bluetooth

# Test Wayland HiDPI Display & Scale Controller
test_display() {
    local out st
    out=$("$DISPLAY_CTL" scale 1.5); echo "$out" | grep -q "Display scale applied: 1.5x"
    out=$("$DISPLAY_CTL" refresh 120); echo "$out" | grep -q "Refresh rate switched: 120Hz"
    st=$("$DISPLAY_CTL" status)
    echo "$st" | grep -q '"scale": 1.5'
    echo "$st" | grep -q '"refresh_hz": 120'
}
assert_ok "Wayland HiDPI display scaling (1.5x) and mobile refresh rate (120Hz)" test_display

# Test Security, Time & Biometrics
test_security() {
    "$SECURITY_CTL" time-sync | grep -q "NTP time synchronization active"
    "$SECURITY_CTL" set-pin 9876 | grep -q "PIN successfully set"
    local pin_verify
    pin_verify=$("$SECURITY_CTL" verify-pin 9876)
    echo "$pin_verify" | grep -q '"authenticated":true'
    local fprint_verify="" rc=0
    fprint_verify=$("$SECURITY_CTL" verify-fprint 2>&1) || rc=$?
    [ "$rc" -ne 0 ] && echo "$fprint_verify" | grep -q '"authenticated":false'
}
assert_ok "NTP timesync, lockscreen PIN verification, and fail-closed biometric check" test_security

# Test Unified Settings Hub
test_hub() {
    local hub_out
    hub_out=$("$SETTINGS_HUB" status)
    echo "$hub_out" | grep -q "LibreDroid Wi-Fi Status"
    echo "$hub_out" | grep -q "LibreDroid Bluetooth Status"
    echo "$hub_out" | grep -q "LibreDroid Wayland HiDPI Display Status"
    echo "$hub_out" | grep -q "LibreDroid Security & Biometrics Status"
}
assert_ok "Unified lrd-settings hub status aggregation" test_hub

echo "=========================================================="
echo "Phase 11 Test Results: $PASSED passed, $FAILED failed."
echo "=========================================================="

if [ "$FAILED" -eq 0 ]; then
    exit 0
else
    exit 1
fi
