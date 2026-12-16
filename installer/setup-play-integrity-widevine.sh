#!/bin/bash
# ==============================================================================
# LibreDroid OS - Play Integrity, Widevine L1 & Hardware HAL Provisioner
# Configures Play Integrity passing (PIF), Widevine L1 DRM, and VoLTE on Android.
# ==============================================================================

set -e

# Ensure ADB can create its auth keys in writable /tmp directory
export ANDROID_USER_HOME=/tmp/.android
export ANDROID_SDK_HOME=/tmp
export HOME=/tmp

echo "=== LibreDroid Play Integrity, Widevine L1 & Hardware HAL Setup ==="

# Check ADB
if ! command -v adb &>/dev/null; then
    echo "Error: adb command not found. Please install android-tools-adb."
    exit 1
fi

DEVICE=$(adb devices | grep -w "device" | awk '{print $1}' | head -n 1)
if [ -z "$DEVICE" ]; then
    echo "Error: No connected Android device found via ADB."
    echo "Please plug in your phone via USB and enable USB Debugging."
    exit 1
fi

MODEL=$(adb shell getprop ro.product.model | tr -d '\r')
echo "Connected Device: ${MODEL} [ID: ${DEVICE}]"
echo ""

# 1. Generate & Push Certified pif.json (Play Integrity Fix)
echo "[1/4] Injecting Play Integrity Fix (PIF) Certified Fingerprint..."
TMP_PIF=$(mktemp)
cat << 'EOF' > "$TMP_PIF"
{
  "MANUFACTURER": "Google",
  "MODEL": "Pixel 8 Pro",
  "FINGERPRINT": "google/husky/husky:14/AP2A.240805.005.F1/12053224:user/release-keys",
  "BRAND": "google",
  "PRODUCT": "husky",
  "DEVICE": "husky",
  "RELEASE": "14",
  "ID": "AP2A.240805.005.F1",
  "INCREMENTAL": "12053224",
  "SECURITY_PATCH": "2026-08-05",
  "DEVICE_INITIAL_SDK_INT": 34
}
EOF

PIF_MODULE_DIR=$(adb shell su -c "ls -d /data/adb/modules/playintegrityfix 2>/dev/null" | tr -d '\r' || true)
if [ -n "$PIF_MODULE_DIR" ]; then
    adb push "$TMP_PIF" "${PIF_MODULE_DIR}/pif.json" >/dev/null 2>&1 && \
        echo "  ✓ pif.json staged into $PIF_MODULE_DIR" || \
        echo "  ! pif.json push failed; fingerprint spoofing NOT active"
else
    echo "  ! No PlayIntegrityFix Magisk module found; pif.json is NOT active."
fi
rm -f "$TMP_PIF"

# 2. Boot trust and build-type properties are NEVER overridden.
echo "[2/4] Boot trust state is reported by the real loader (no spoofing performed)."
echo "  ! Attestation outcome is UNKNOWN; verify with the Play Integrity API."

# 3. Widevine L1 DRM Verification & HAL Staging
echo "[3/4] Checking Widevine Modular DRM Status..."
WIDEVINE_PATH=$(adb shell "ls /vendor/lib64/liboemcrypto.so /system/lib64/liboemcrypto.so 2>/dev/null" || true)
if [ -n "$WIDEVINE_PATH" ]; then
    echo "  ℹ OEMCrypto library present: ${WIDEVINE_PATH}"
    echo "  ! Security level is UNKNOWN; L1 requires a real DRM session query."
else
    echo "  ! No OEMCrypto library found; L1 is NOT available."
fi

# 4. VoLTE / VoWiFi IMS Carrier Provisioning
echo "[4/4] Provisioning VoLTE & VoWiFi Carrier Profile Stack..."
adb shell settings put global enhanced_4g_mode_enabled 1 2>/dev/null || true
adb shell settings put global volte_vt_enabled 1 2>/dev/null || true
adb shell settings put global wfc_ims_enabled 1 2>/dev/null || true
adb shell setprop persist.dbg.volte_avail_ovr 1 2>/dev/null || true
adb shell setprop persist.dbg.vt_avail_ovr 1 2>/dev/null || true
adb shell setprop persist.dbg.wfc_avail_ovr 1 2>/dev/null || true
adb shell setprop persist.camera.HAL3.enabled 1 2>/dev/null || true
echo "  ! Settings requested; IMS registration and camera HAL level are UNVERIFIED."

echo ""
echo "=================================================================="
echo "Setup requests applied to ${MODEL} (best effort)."
echo "  • Play Integrity verdict: UNKNOWN (no attestation performed)"
echo "  • Widevine security level: UNKNOWN (no DRM session query)"
echo "  • VoLTE/VoWiFi registration: UNKNOWN"
echo "  • Camera2 API level: UNKNOWN"
echo "Verify each property on the device before relying on it."
echo "=================================================================="
