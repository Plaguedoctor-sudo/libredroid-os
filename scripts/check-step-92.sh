#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 92 (LRD_SIMULATE=1 gating across android/, os/, application/).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/92"
mkdir -p "$EVIDENCE_DIR"
TMP="$(mktemp -d /tmp/lrd-step92-XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

{
    printf '# Step 92 check — Gate remaining simulator fallbacks behind LRD_SIMULATE=1\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf 'NOTE: Host x86_64 lacks aarch64-linux-gnu-gcc; updated C daemons verified via host gcc & os/ x86_64 ELFs.\n\n'

    echo "--- Check 1: Direct fail-closed verification (without LRD_SIMULATE=1) ---"
    for cmd_desc in \
        "lrd-cam list|${REPO_ROOT}/android/camera/lrd-cam list" \
        "lrd-cam capture|${REPO_ROOT}/android/camera/lrd-cam capture $TMP/cam.jpg" \
        "lrd-haptics tap|${REPO_ROOT}/android/hardware/lrd-haptics tap" \
        "lrd-battery-guardian set|${REPO_ROOT}/android/power/lrd-battery-guardian.sh set 80" \
        "lrd-irq-wake setup|${REPO_ROOT}/android/power/lrd-irq-wake.sh setup" \
        "lrd-osk show|env -u WAYLAND_DISPLAY ${REPO_ROOT}/android/osk/lrd-osk show" \
        "lrd-audio route|${REPO_ROOT}/os/audio/lrd-audio route earpiece" \
        "lrd-wifi scan|${REPO_ROOT}/os/settings/net/lrd-wifi scan" \
        "lrd-bluetooth scan|${REPO_ROOT}/os/settings/bluetooth/lrd-bluetooth scan" \
        "lrd-display scale|env -u WAYLAND_DISPLAY ${REPO_ROOT}/os/settings/display/lrd-display scale 1.5" \
        "lrd-print discover|${REPO_ROOT}/os/settings/print/lrd-print discover" \
        "lrd-settings status|${REPO_ROOT}/os/settings/lrd-settings status"
    do
        label="${cmd_desc%%|*}"
        cmdline="${cmd_desc#*|}"
        rc=0
        env -u LRD_SIMULATE -u LRD_CAM_SIMULATE -u LRD_TELEPHONY_SIMULATE -u LRD_SENSORS_SIMULATE -u LRD_POWER_SIMULATE \
            bash -c "$cmdline" >/dev/null 2>&1 || rc=$?
        if [ "$rc" -eq 0 ]; then
            echo "FAIL: $label succeeded without hardware or LRD_SIMULATE=1"
            exit 1
        fi
        echo "PASS: $label refused without hardware/LRD_SIMULATE=1 (rc=$rc)"
    done
    [ ! -f "$TMP/cam.jpg" ]

    echo ""
    echo "--- Check 2: android/test/run-all-tests.sh (fail-closed + LRD_SIMULATE=1) ---"
    bash "${REPO_ROOT}/android/test/run-all-tests.sh"

    echo ""
    echo "--- Check 3: os/test Phase 7, 8, 9, 11 suites ---"
    bash "${REPO_ROOT}/os/test/test-phase7-audio.sh"
    bash "${REPO_ROOT}/os/test/test-phase8-sensors.sh"
    bash "${REPO_ROOT}/os/test/test-phase9-power.sh"
    bash "${REPO_ROOT}/os/test/test-phase11-settings.sh"

    echo ""
    echo "--- Check 4: application/ C benches (default fail-closed vs LRD_SIMULATE=1) ---"
    for bench in \
        "${REPO_ROOT}/application/services/camera/csrc/sap_camera_bench" \
        "${REPO_ROOT}/application/services/sensors/csrc/sap_sensors_bench" \
        "${REPO_ROOT}/application/services/power/csrc/sap_power_bench" \
        "${REPO_ROOT}/application/services/telephony/csrc/sap_telephony_bench" \
        "${REPO_ROOT}/application/services/audio/csrc/sap_audio_bench"
    do
        name="$(basename "$bench")"
        rc=0
        env -u LRD_SIMULATE -u LRD_TELEPHONY_SIMULATE "$bench" >/dev/null 2>&1 || rc=$?
        if [ "$rc" -eq 0 ]; then
            echo "FAIL: $name succeeded without hardware or LRD_SIMULATE=1"
            exit 1
        fi
        echo "PASS: $name failed closed without LRD_SIMULATE=1 (rc=$rc)"
        LRD_SIMULATE=1 "$bench" >/dev/null
        echo "PASS: $name passed under LRD_SIMULATE=1"
    done

    echo ""
    echo "STEP92_PASS"
} 2>&1 | tee "$EVIDENCE_DIR/check.txt"
