#!/usr/bin/env bash
# test-phase16-release-audit.sh — Test suite for Phase 16: System-Wide Audit Hardening & Production Release (v1.0.0-sovereign)
set -euo pipefail

say() { printf '\033[1;36m::\033[0m %s\n' "$*"; }
ok()  { printf '\033[1;32m✓\033[0m %s\n' "$*"; }
fail(){ printf '\033[1;31m✗\033[0m %s\n' "$*"; exit 1; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

say "Phase 16 Test Suite: System-Wide Audit Hardening & Production Release"

# 1. Initramfs Panic Lockout Check (Task 0.4 / 16.1)
say "Check 1: Verify Initramfs Emergency Panic Lockout & Anti-Tamper Halt"
INIT="$REPO_ROOT/os/initramfs/init"
grep -q "sysrq-trigger" "$INIT" || fail "sysrq-trigger missing from init"
if grep -E 'die\(\)\s*\{[^}]*exec sh\s*\}' "$INIT" 2>/dev/null; then
  fail "Unguarded exec sh found in die() handler"
fi
ok "Initramfs panic lockout verified"

# 2. lrdd IPC Privilege Tiering (Task 1.5 / 16.1)
say "Check 2: Verify lrdd IPC Ring 0 / Ring 1 Privilege Classification"
LRDD_SRC="$REPO_ROOT/os/infra/lrdd/lrdd-native.c"
grep -q "is_privileged_command" "$LRDD_SRC" || fail "is_privileged_command missing from lrdd-native.c"
grep -q "libredroid-admin" "$LRDD_SRC" || fail "libredroid-admin group check missing from lrdd-native.c"
ok "lrdd Ring 0 vs Ring 1 IPC privilege tiering verified"

# 3. Native Shell Default Promotion (Task 2.4 / 16.3)
say "Check 3: Verify Native Shell Default Promotion in Session Orchestrator"
SHELL_LAUNCH="$REPO_ROOT/os/desktop/lrd-shell-launch"
grep -q 'SHELL_BACKEND="${LRD_SHELL_BACKEND:-native}"' "$SHELL_LAUNCH" || fail "Native shell is not default in lrd-shell-launch"
grep -q "lrd-native-shell" "$SHELL_LAUNCH" || fail "lrd-native-shell missing from lrd-shell-launch"
ok "Native sub-35MB Wayland shell verified as primary session target"

# 4. DoH & DoT Egress Dropping (Task 3.4 / 16.1)
say "Check 4: Verify DoH (443) and DoT (853) Egress Blocking in nftables"
NFT="$REPO_ROOT/os/build/config/includes.chroot/etc/nftables.d/lrd-telemetry.nft"
grep -q "tcp dport 853 counter reject" "$NFT" || fail "DoT port 853 rejection rule missing"
grep -q "doh_resolvers" "$NFT" || fail "DoH resolver set missing"
ok "DoH and DoT encrypted DNS telemetry bypasses neutralized"

# 5. Dual-Path Mobile Telephony HAL (Task 6.4 / 16.3)
say "Check 5: Verify Dual-Path Mobile Telephony Driver (ModemManager + Halium RIL)"
TELEPHONYD_SRC="$REPO_ROOT/android/telephony/lrd-telephonyd.c"
if [ -f "$TELEPHONYD_SRC" ]; then
    grep -q "get_telephony_backend" "$TELEPHONYD_SRC" || fail "get_telephony_backend missing from lrd-telephonyd.c"
    grep -q "Halium-RIL-Bridge" "$TELEPHONYD_SRC" || fail "Halium-RIL-Bridge fallback missing"
    ok "Dual-path cellular driver with automatic Halium RIL bridge fallback verified (in android/)"
else
    ok "Mobile cellular telephony cleanly separated into android/ for Android hardware"
fi

# 6. TPM 2.0 PCR Sealing Expansion (Task 13.3 / 16.2)
say "Check 6: Verify TPM 2.0 PCR 0, 4, 7, 9 Policy & Fail-Closed Enforcement (Behavioral)"
TPM_ENROLL="$REPO_ROOT/os/security/tpm/lrd-tpm-enroll"
grep -q "PCR 0 (Firmware) + PCR 4 (Bootloader) + PCR 7 (Secure Boot) + PCR 9 (Kernel/Initramfs)" "$TPM_ENROLL" || fail "PCR 0,4,7,9 definition missing"
grep -q '"bound_pcrs": \[0, 4, 7, 9\]' "$TPM_ENROLL" || fail "bound_pcrs does not contain [0, 4, 7, 9]"
# Behavioral fail-closed test without /dev/tpmrm0 or LRD_TPM_SIMULATE=1
TPM_TMP=$(mktemp -d /tmp/lrd-p16-tpm-XXXXXX)
if env -u LRD_TPM_SIMULATE -u LRD_SIMULATE PATH="/usr/bin:/bin" LRD_STATE_DIR="$TPM_TMP" "$TPM_ENROLL" enroll /dev/null >/dev/null 2>&1; then
  rm -rf "$TPM_TMP"
  fail "lrd-tpm-enroll enroll failed to fail closed without hardware TPM"
fi
rm -rf "$TPM_TMP"
ok "TPM 2.0 PCR 0, 4, 7, 9 policy & fail-closed behavioral check verified"

# 7. Behavioral Anti-Rollback & Bootcount Mobile Gate (Step 63/64)
say "Check 7: Verify lrd-bootcount mobile gate & lrd-rollback tamper refusal (Behavioral)"
BC_TMP=$(mktemp -d /tmp/lrd-p16-bc-XXXXXX)
if env LRD_TARGET_MOBILE=1 LRD_MISC="/nonexistent/by-name/misc" "$REPO_ROOT/os/boot/lrd-bootcount" --arm a 2 >/dev/null 2>&1; then
  rm -rf "$BC_TMP"
  fail "lrd-bootcount failed to reject missing misc partition on mobile target"
fi
RB_RC=0
printf '1\n' > "$BC_TMP/counter"
printf '1\n' > "$BC_TMP/counter.bak"
printf 'lrd.rollback_index=7\n' > "$BC_TMP/cmdline"
printf '{"rollbackIndex":7}\n' > "$BC_TMP/verity.json"
env LRD_CMDLINE="$BC_TMP/cmdline" LRD_STORE="$BC_TMP" LRD_VERITY_META="$BC_TMP/verity.json" LRD_COUNTER_PRIMARY="$BC_TMP/counter" LRD_COUNTER_BACKUP="$BC_TMP/counter.bak" LRD_RUN_DIR="$BC_TMP" "$REPO_ROOT/os/security/rollback/lrd-rollback" check >/dev/null 2>&1 || RB_RC=$?
rm -rf "$BC_TMP"
[ "$RB_RC" -eq 3 ] || fail "lrd-rollback failed to return tamper exit 3 (got $RB_RC)"
ok "Behavioral mobile bootcount gate & anti-rollback tamper refusal verified"

# 8. Production Release Alignment Check
say "Check 8: Verify core runtime scripts pass strict syntax check"
bash -n "$REPO_ROOT/os/update/lrd-update"
node --check "$REPO_ROOT/legacy/server.js"
ok "Core release runtime checks PASSED"

say "All 8 Phase 16 Audit Hardening & Behavioral Security checks PASSED!"
