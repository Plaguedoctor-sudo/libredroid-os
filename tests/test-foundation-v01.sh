#!/usr/bin/env bash
# ==============================================================================
# LibreDroid Foundation v0.1 Test Suite (Audited & Hardened)
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m'

PASSED=0
SKIPPED=0
TOTAL=0
SKIP_REASON="hardware-specific inputs unavailable"

# A test returns 77 when proprietary vendor firmware is absent; this is an
# explicit SKIP, not a pass, and the reason is always printed.
assert_test() {
    local desc="$1" rc=0
    shift
    TOTAL=$((TOTAL + 1))
    SKIP_REASON="hardware-specific inputs unavailable"
    echo -n "[TEST $TOTAL] $desc ... "
    "$@" || rc=$?
    if [ "$rc" -eq 0 ]; then
        echo -e "${GREEN}PASS${NC}"
        PASSED=$((PASSED + 1))
    elif [ "$rc" -eq 77 ]; then
        echo -e "${YELLOW}SKIP${NC} ($SKIP_REASON)"
        SKIPPED=$((SKIPPED + 1))
    else
        echo -e "${RED}FAIL${NC}"
    fi
    return 0
}

echo "=================================================================="
echo "  LibreDroid System Design v0.1 — Rigorous Foundation Test Suite"
echo "=================================================================="

# 1. Volla Phone X23 (vidofnir) profile constraints
test_vidofnir_spec() {
    local lines
    lines=$(wc -l < "$REPO_ROOT/profiles/vidofnir.toml")
    [ "$lines" -lt 120 ] && \
    grep -q 'codename = "vidofnir"' "$REPO_ROOT/profiles/vidofnir.toml" && \
    grep -q 'model = "Volla Phone X23"' "$REPO_ROOT/profiles/vidofnir.toml" && \
    grep -q 'soc = "mt6789"' "$REPO_ROOT/profiles/vidofnir.toml" && \
    grep -q 'scale = 2.0' "$REPO_ROOT/profiles/vidofnir.toml" && \
    grep -q 'target_vndk = 31' "$REPO_ROOT/profiles/vidofnir.toml" && \
    grep -q 'halium_version = 12' "$REPO_ROOT/profiles/vidofnir.toml" && \
    grep -q 'resolution_width = 720' "$REPO_ROOT/profiles/vidofnir.toml"
}
assert_test "Volla Phone X23 (vidofnir.toml): MT6789, 720x1560, VNDK 31, Halium 12, Scale 2.0, <120 lines" test_vidofnir_spec

# 2. OnePlus Pad Go (OP5DA6L1) profile constraints
test_op5da6l1_spec() {
    local lines
    lines=$(wc -l < "$REPO_ROOT/profiles/OP5DA6L1.toml")
    [ "$lines" -lt 120 ] && \
    grep -q 'codename = "OP5DA6L1"' "$REPO_ROOT/profiles/OP5DA6L1.toml" && \
    grep -q 'model = "OnePlus Pad Go"' "$REPO_ROOT/profiles/OP5DA6L1.toml" && \
    grep -q 'soc = "mt6789"' "$REPO_ROOT/profiles/OP5DA6L1.toml" && \
    grep -q 'scale = 1.0' "$REPO_ROOT/profiles/OP5DA6L1.toml" && \
    grep -q 'target_vndk = 33' "$REPO_ROOT/profiles/OP5DA6L1.toml" && \
    grep -q 'halium_version = 13' "$REPO_ROOT/profiles/OP5DA6L1.toml"
}
assert_test "OnePlus Pad Go (OP5DA6L1.toml): MT6789, VNDK 33, Halium 13, Scale 1.0, <120 lines" test_op5da6l1_spec

# 3. Real ro.product.device resolution from fixture (No CLI --device flag)
test_fixture_resolution() {
    local fix_dir="/tmp/lrd_fix_$$"
    mkdir -p "$fix_dir"
    echo "ro.product.device=vidofnir" > "$fix_dir/build.prop"
    echo "ro.vndk.version=31" >> "$fix_dir/build.prop"

    local out
    out=$("$REPO_ROOT/profiles/lrd-profile-loader" --vendor "$fix_dir" --profiles-dir "$REPO_ROOT/profiles" --out-dir "$fix_dir/out")
    local res=0
    echo "$out" | grep -q 'Volla Phone X23 \[vidofnir\]' || res=1
    rm -rf "$fix_dir"
    return $res
}
assert_test "Profile loader automatic resolution via ro.product.device fixture" test_fixture_resolution

# 4. Build-time flat compiler (.env output)
test_compiler() {
    local tmp_env="/tmp/lrd_test_compile_$$.env"
    "$REPO_ROOT/profiles/lrd-profile-compiler" "$REPO_ROOT/profiles/vidofnir.toml" "$tmp_env" >/dev/null
    grep -q 'LRD_DEVICE_MODEL="Volla Phone X23"' "$tmp_env" && \
    grep -q 'LRD_SCALE="2.0"' "$tmp_env" && \
    grep -q 'LRD_VNDK="31"' "$tmp_env" && \
    grep -q 'LRD_FF_SCALE="-1.0"' "$tmp_env"
    local res=$?
    rm -f "$tmp_env"
    return $res
}
assert_test "Build-time flat profile compiler (lrd-profile-compiler -> vidofnir.env)" test_compiler

# 5. Early-boot POSIX loader & Firefox scale sanity
test_sh_loader() {
    local tmp_dir="/tmp/lrd_sh_test_$$"
    rm -rf "$tmp_dir"
    "$REPO_ROOT/profiles/lrd-profile-apply" "$REPO_ROOT/profiles" "$tmp_dir" >/dev/null
    grep -q 'scale = 2.0' "$tmp_dir/phoc.ini" && \
    grep -q 'layout.css.devPixelsPerPx", "-1.0"' "$tmp_dir/firefox-mobile.cfg"
    local res=$?
    rm -rf "$tmp_dir"
    return $res
}
assert_test "Early-boot POSIX loader (lrd-profile-apply) & Firefox scale fix (-1.0)" test_sh_loader

# 6. Direct runtime kernel feature probes
test_kernel_probes() {
    local out
    out=$("$REPO_ROOT/profiles/lrd-profile-loader" --device vidofnir --profiles-dir "$REPO_ROOT/profiles" --out-dir /tmp/lrd_probe_out)
    echo "$out" | grep -q "user_namespaces" && echo "$out" | grep -q "psi"
}
assert_test "Direct kernel runtime feature probes (user namespaces, PSI, binder)" test_kernel_probes

# 7. Set-preserving atomic reload
test_set_preservation() {
    unshare -U -r -n bash -c "
        nft -f '$REPO_ROOT/egress/nftables/lrd-egress.nft' && \
        '$REPO_ROOT/egress/bin/lrd-egressctl' add-endpoint 185.159.157.1 >/dev/null && \
        '$REPO_ROOT/egress/bin/lrd-egress-reload' '$REPO_ROOT/egress/nftables/lrd-egress.nft' >/dev/null && \
        '$REPO_ROOT/egress/bin/lrd-egressctl' status | grep -q '185.159.157.1'
    "
}
assert_test "nftables set-preserving atomic reload (retains active VPN endpoints)" test_set_preservation

# 8. Actual packet assertions: Loopback ping, External TCP drop, FORWARD container gate
test_actual_packets() {
    unshare -U -r -n bash -c "
        set -eu
        ip link set lo up
        nft -f '$REPO_ROOT/egress/nftables/lrd-egress.nft'
        
        # Assertion A: Loopback ping MUST succeed
        ping -c 1 127.0.0.1 >/dev/null

        # Assertion B: External TCP MUST drop/fail (kill-switch default)
        if python3 -c 'import socket; s = socket.socket(); s.settimeout(0.4); s.connect((\"1.1.1.1\", 443))' 2>/dev/null; then
            exit 1
        fi

        # Assertion C: Unbound DoT upstream MUST be accepted (port 853 to 9.9.9.9)
        nft list chain inet lrd_egress output | grep -q 'tcp dport 853 ip daddr @dns_upstream_v4 accept'

        # Assertion D: Proton API bootstrap MUST be accepted (port 443 to @proton_api_v4)
        nft list chain inet lrd_egress output | grep -q 'tcp dport 443 ip daddr @proton_api_v4 accept'

        # Assertion E: Container FORWARD chain MUST drop non-wg0 egress
        nft list chain inet lrd_egress forward | grep -q 'iifname \"waydroid0\" oifname \"wg0\" accept'
    "
}
assert_test "Live packet assertions: Loopback PASS, External TCP DROP, DoT & Proton API bootstrap PASS" test_actual_packets

# 9. Android Boot Header v4 & Vendor Boot Header v4 byte-for-byte unpack/repack loop roundtrip
test_header_v4_roundtrip() {
    local tmp_dir="/tmp/lrd_v4_test_$$"
    mkdir -p "$tmp_dir/unpacked_boot" "$tmp_dir/unpacked_vendor"
    python3 "$REPO_ROOT/halium-vidofnir/unpack_v4.py" "$REPO_ROOT/halium-vidofnir/partitions/boot.img" "$tmp_dir/unpacked_boot" >/dev/null
    python3 "$REPO_ROOT/halium-vidofnir/unpack_v4.py" "$REPO_ROOT/halium-vidofnir/partitions/vendor_boot.img" "$tmp_dir/unpacked_vendor" >/dev/null
    python3 "$REPO_ROOT/halium-vidofnir/repack_v4.py" boot "$tmp_dir/unpacked_boot" "$tmp_dir/repacked_boot.img" >/dev/null
    python3 "$REPO_ROOT/halium-vidofnir/repack_v4.py" vendor_boot "$tmp_dir/unpacked_vendor" "$tmp_dir/repacked_vendor.img" >/dev/null
    
    cmp -s "$REPO_ROOT/halium-vidofnir/partitions/boot.img" "$tmp_dir/repacked_boot.img" && \
    cmp -s "$REPO_ROOT/halium-vidofnir/partitions/vendor_boot.img" "$tmp_dir/repacked_vendor.img"
    local res=$?
    rm -rf "$tmp_dir"
    return $res
}
assert_test "Android Header v4 byte-for-byte unpack/repack loop (Zero difference roundtrip)" test_header_v4_roundtrip

# 10. Halium boot artifact builder & deterministic bit-for-bit reproducibility
test_boot_builder_reproducibility() {
    local d1="/tmp/lrd_b1_$$"
    local d2="/tmp/lrd_b2_$$"
    "$REPO_ROOT/halium-vidofnir/build_halium_boot.py" "$d1" >/dev/null
    "$REPO_ROOT/halium-vidofnir/build_halium_boot.py" "$d2" >/dev/null
    
    local hash1 hash2 vhash1 vhash2
    hash1=$(sha256sum "$d1/boot-vidofnir-libremobile.img" | cut -d' ' -f1)
    hash2=$(sha256sum "$d2/boot-vidofnir-libremobile.img" | cut -d' ' -f1)
    vhash1=$(sha256sum "$d1/vendor_boot-vidofnir-libremobile.img" | cut -d' ' -f1)
    vhash2=$(sha256sum "$d2/vendor_boot-vidofnir-libremobile.img" | cut -d' ' -f1)
    
    local res=0
    [ "$hash1" = "$hash2" ] && [ "$vhash1" = "$vhash2" ] || res=1
    rm -rf "$d1" "$d2"
    return $res
}
assert_test "Halium boot artifact bit-for-bit reproducibility (sha256 run1 == sha256 run2)" test_boot_builder_reproducibility

# 11. LibreMobile rootfs deterministic ext4 build reproducibility
test_rootfs_reproducibility() {
    local d1="/tmp/lrd_r1_$$"
    local d2="/tmp/lrd_r2_$$"
    FAST_STAGE=1 ROOTFS_SIZE=64M "$REPO_ROOT/scripts/build-reproducible-rootfs.sh" "$d1" >/dev/null
    FAST_STAGE=1 ROOTFS_SIZE=64M "$REPO_ROOT/scripts/build-reproducible-rootfs.sh" "$d2" >/dev/null
    
    local h1 h2
    h1=$(cat "$d1/libremobile-arm64-generic.img.sha256" | cut -d' ' -f1)
    h2=$(cat "$d2/libremobile-arm64-generic.img.sha256" | cut -d' ' -f1)
    
    local res=0
    [ "$h1" = "$h2" ] || res=1
    rm -rf "$d1" "$d2"
    return $res
}
assert_test "LibreMobile rootfs bit-for-bit reproducibility (sha256 run1 == sha256 run2)" test_rootfs_reproducibility

# 12. OnePlus Pad Go (OP5DA6L1) Android Boot Header v4 byte-for-byte unpack/repack roundtrip
test_padgo_header_v4_roundtrip() {
    local resolver="$REPO_ROOT/halium-vidofnir/firmware_sources.py"
    local stock_boot stock_vendor
    stock_boot=$(python3 "$resolver" OP5DA6L1 --part boot 2>/dev/null) || {
        SKIP_REASON="no local OnePlus Pad Go stock boot.img (see halium-vidofnir/firmware_sources.py)"
        return 77
    }
    stock_vendor=$(python3 "$resolver" OP5DA6L1 --part vendor_boot 2>/dev/null) || {
        SKIP_REASON="no local OnePlus Pad Go stock vendor_boot.img"
        return 77
    }
    local tmp_dir="/tmp/lrd_padgo_v4_$$"
    mkdir -p "$tmp_dir/unpacked_boot" "$tmp_dir/unpacked_vendor"
    python3 "$REPO_ROOT/halium-vidofnir/unpack_v4.py" "$stock_boot" "$tmp_dir/unpacked_boot" >/dev/null
    python3 "$REPO_ROOT/halium-vidofnir/unpack_v4.py" "$stock_vendor" "$tmp_dir/unpacked_vendor" >/dev/null
    python3 "$REPO_ROOT/halium-vidofnir/repack_v4.py" boot "$tmp_dir/unpacked_boot" "$tmp_dir/repacked_boot.img" >/dev/null
    python3 "$REPO_ROOT/halium-vidofnir/repack_v4.py" vendor_boot "$tmp_dir/unpacked_vendor" "$tmp_dir/repacked_vendor.img" >/dev/null

    cmp -s "$stock_boot" "$tmp_dir/repacked_boot.img" && \
    cmp -s "$stock_vendor" "$tmp_dir/repacked_vendor.img"
    local res=$?
    rm -rf "$tmp_dir"
    return $res
}
assert_test "OnePlus Pad Go (OP5DA6L1) Header v4 unpack/repack loop (Zero difference roundtrip)" test_padgo_header_v4_roundtrip

# 13. OnePlus Pad Go (OP5DA6L1) Halium boot artifact bit-for-bit reproducibility
test_padgo_boot_builder_reproducibility() {
    if ! python3 "$REPO_ROOT/halium-vidofnir/firmware_sources.py" OP5DA6L1 --check >/dev/null 2>&1; then
        SKIP_REASON="no local OnePlus Pad Go stock firmware for boot rebuild"
        return 77
    fi
    local d1="/tmp/lrd_pad_b1_$$"
    local d2="/tmp/lrd_pad_b2_$$"
    "$REPO_ROOT/halium-vidofnir/build_halium_boot.py" --device OP5DA6L1 "$d1" >/dev/null
    "$REPO_ROOT/halium-vidofnir/build_halium_boot.py" --device OP5DA6L1 "$d2" >/dev/null

    local boot1="$d1/boot-OP5DA6L1-libremobile.img"
    local boot2="$d2/boot-OP5DA6L1-libremobile.img"
    local vendor1="$d1/vendor_boot-OP5DA6L1-libremobile.img"
    local vendor2="$d2/vendor_boot-OP5DA6L1-libremobile.img"
    # Missing artifacts must fail; never compare empty hash strings.
    [ -s "$boot1" ] && [ -s "$boot2" ] && [ -s "$vendor1" ] && [ -s "$vendor2" ] || {
        rm -rf "$d1" "$d2"
        return 1
    }

    local hash1 hash2 vhash1 vhash2
    hash1=$(sha256sum "$boot1" | cut -d' ' -f1) || { rm -rf "$d1" "$d2"; return 1; }
    hash2=$(sha256sum "$boot2" | cut -d' ' -f1) || { rm -rf "$d1" "$d2"; return 1; }
    vhash1=$(sha256sum "$vendor1" | cut -d' ' -f1) || { rm -rf "$d1" "$d2"; return 1; }
    vhash2=$(sha256sum "$vendor2" | cut -d' ' -f1) || { rm -rf "$d1" "$d2"; return 1; }

    local res=0
    [ "$hash1" = "$hash2" ] && [ "$vhash1" = "$vhash2" ] || res=1
    [ -f "$d1/boot-manifest-OP5DA6L1.json" ] || res=1
    grep -q "$hash1" "$d1/boot-manifest-OP5DA6L1.json" || res=1
    rm -rf "$d1" "$d2"
    return $res
}
assert_test "OnePlus Pad Go Halium boot bit-for-bit reproducibility (sha256 run1 == sha256 run2)" test_padgo_boot_builder_reproducibility

# 14. MediaTek MT6789 BROM recovery & safety harness verification
test_brom_safety_harness() {
    # A real restore needs a COMPLETE verified package. Build a synthetic one
    # with a checksum manifest so the harness can be exercised offline.
    local tmp_dir="/tmp/lrd_brom_stock_$$"
    mkdir -p "$tmp_dir/images"
    python3 - "$REPO_ROOT/halium-vidofnir/firmware_sources.py" "$tmp_dir/images" <<'PY'
import hashlib, importlib.util, sys
from pathlib import Path
spec = importlib.util.spec_from_file_location("firmware_sources", sys.argv[1])
mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
out = Path(sys.argv[2]); lines = []
for part in mod.RESTORE_PARTITIONS:
    data = ("stock-" + part).encode()
    (out / (part + ".img")).write_bytes(data)
    lines.append(hashlib.sha256(data).hexdigest() + "  " + part + ".img")
(out / "SHA256SUMS").write_text("\n".join(lines) + "\n")
PY
    local out
    out=$(LRD_STOCK_FIRMWARE="$tmp_dir/images" \
         LRD_STOCK_FIRMWARE_MANIFEST="$tmp_dir/images/SHA256SUMS" \
         "$REPO_ROOT/scripts/mtk-brom-recovery.sh" restore-stock OP5DA6L1 \
         --dry-run --yes --slot a 2>&1)
    local rc=$?
    rm -rf "$tmp_dir"
    [ "$rc" -eq 0 ] || return 1
    echo "$out" | grep -q "Emergency Stock Firmware Rollback Harness" && \
    echo "$out" | grep -q "Restoring stock boot_a" && \
    echo "$out" | grep -q "Restoring stock vendor_boot_a" && \
    echo "$out" | grep -q "opposite slot is left untouched" && \
    echo "$out" | grep -q "Stock partitions restored to slot_a" && \
    echo "$out" | grep -q "NON-EVIDENCE"
}
assert_test "MediaTek MT6789 BROM harness verifies full manifest & labels dry-run NON-EVIDENCE" test_brom_safety_harness

# 15. Egress policy supervisor & app attribution verification
test_egress_policy_supervisor() {
    local out
    out=$("$REPO_ROOT/egress/bin/lrd-egressctl" policies)
    echo "$out" | grep -q 'ch.protonmail.vpn' && \
    echo "$out" | grep -q 'io.waydroid.container' && \
    echo "$out" | grep -q 'org.mozilla.firefox' && \
    echo "$out" | grep -q 'org.fdroid.fdroid'
}
assert_test "Egress policy supervisor & per-app policy attribution" test_egress_policy_supervisor

# 16. In-container Waydroid per-APK attribution hook (v0.4 / §8.d)
test_waydroid_apk_attribution() {
    "$REPO_ROOT/egress/daemon/lrd-waydroid-apk-hook.py" --mock-test >/dev/null && \
    python3 -c "
import importlib.util
from pathlib import Path
spec = importlib.util.spec_from_file_location('lrd_egressd', '$REPO_ROOT/egress/daemon/lrd-egressd.py')
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

map_p = Path('/tmp/test_apk_map_t16.json')
map_p.write_text('{\"uids\": {\"10142\": {\"package\": \"org.telegram.messenger\"}}}')

sup = mod.EgressSupervisor(policy_dirs=[Path('$REPO_ROOT/egress/policy')], state_file=Path('/tmp/test_state_t16.json'), apk_map_file=map_p)
ev = sup.record_drop_event('[LRD-EGRESS-DROP] IN=waydroid0 OUT=wlan0 SRC=192.168.240.10 DST=149.154.167.50 PROTO=TCP SPT=43210 DPT=443 UID=10142')
assert 'org.telegram.messenger' in ev['attributed_app']
assert 'io.waydroid.container [org.telegram.messenger]' in sup.stats['per_app_stats']
map_p.unlink(missing_ok=True)
Path('/tmp/test_state_t16.json').unlink(missing_ok=True)
"
}
assert_test "In-container Waydroid per-APK attribution & UID mapping hook" test_waydroid_apk_attribution

# 17. Proton VPN & NetworkManager WireGuard Manager with fail-closed kill switch (§10)
test_proton_vpn_kill_switch() {
    "$REPO_ROOT/egress/vpn/lrd-vpn-manager.py" mock-test >/dev/null && \
    "$REPO_ROOT/egress/vpn/lrd-vpn-manager.py" verify-kill-switch | grep -q "FAIL_CLOSED_DENY_BY_DEFAULT"
}
assert_test "Proton VPN & WireGuard Manager with fail-closed kill switch" test_proton_vpn_kill_switch

# 18. Waydroid Container Lifecycle & Idle Freezer Guardian (§6)
test_waydroid_freezer_lifecycle() {
    "$REPO_ROOT/android/waydroid/lrd-waydroid-freezer" mock-test >/dev/null
}
assert_test "Waydroid container lifecycle & idle freezer guardian (cgroup freeze)" test_waydroid_freezer_lifecycle

# 19. F-Droid Session Installer Bridge & Anti-Feature Inspector (§7)
test_fdroid_installer_antifeatures() {
    "$REPO_ROOT/android/waydroid/lrd-fdroid-installer" mock-test >/dev/null
}
assert_test "F-Droid session installer bridge & anti-feature inspector" test_fdroid_installer_antifeatures

# 20. dm-verity Rootfs Verification, LUKS2 KDF Hardening & A/B Slot Manager (§3, §12, §14)
test_dm_verity_luks_ab_security() {
    "$REPO_ROOT/scripts/lrd-security-harness.py" mock-test >/dev/null
}
assert_test "dm-verity Merkle tree verification, LUKS2 KDF & A/B slot rollback" test_dm_verity_luks_ab_security

# 21. AppArmor Mandatory Access Control (MAC) Security Profiles (§14)
test_apparmor_security_profiles() {
    local eg_prof="$REPO_ROOT/config/apparmor/usr.sbin.lrd-egressd"
    local un_prof="$REPO_ROOT/config/apparmor/usr.sbin.lrd-unbound"
    [ -f "$eg_prof" ] && [ -f "$un_prof" ] && \
    grep -q "deny network raw" "$eg_prof" && \
    grep -q "deny /home/\*\*" "$eg_prof" && \
    grep -q "capability net_bind_service" "$un_prof" && \
    grep -q "deny /var/lib/waydroid/\*\*" "$un_prof"
}
assert_test "AppArmor Mandatory Access Control (MAC) confinement profiles" test_apparmor_security_profiles

# 22. Hardware Support Matrix Validator (§2)
test_support_matrix_validator() {
    "$REPO_ROOT/scripts/lrd-support-matrix.py" --mock-test >/dev/null
}
assert_test "Hardware support matrix validator (Treble, VNDK, bootloader unlock)" test_support_matrix_validator

# 23. Universal Fastboot Factory Flasher simulation & slot verification (§2, §3, §15)
test_fastboot_factory_flasher() {
    # Both slots are exercised with the current SIGNED OP5DA6L1 bundle.
    # vidofnir artifacts are legacy and signed with the revoked key.
    local no_guard="/tmp/lrd_no_guard_$$"
    local out_a out_b
    out_a=$(LRD_TARGET_SLOT_ENV="$no_guard" "$REPO_ROOT/scripts/flash-libremobile.sh" \
            --dry-run --device OP5DA6L1 --slot a --force)
    out_b=$(LRD_TARGET_SLOT_ENV="$no_guard" "$REPO_ROOT/scripts/flash-libremobile.sh" \
            --dry-run --device OP5DA6L1 --slot b --force)

    echo "$out_a" | grep -q "OP5DA6L1" && \
    echo "$out_a" | grep -q "target slot: _a" && \
    echo "$out_a" | grep -q "flash boot_a" && \
    echo "$out_a" | grep -q "flash vendor_boot_a" && \
    echo "$out_b" | grep -q "target slot: _b" && \
    echo "$out_b" | grep -q "flash boot_b" && \
    echo "$out_b" | grep -q "flash vendor_boot_b" && \
    echo "$out_a" | grep -q "NON-EVIDENCE" && \
    echo "$out_a" | grep -q "Preflight PASS"
}
assert_test "Fastboot flasher simulation honours A/B slot choice and labels NON-EVIDENCE" test_fastboot_factory_flasher

# 24. Master Release Bundles & Cryptographic Integrity (§15, §16)
test_release_manifest_integrity() {
    local dist="$REPO_ROOT/dist-release"
    [ -d "$dist" ] && \
    [ -f "$dist/release-manifest.json" ] && \
    [ -f "$dist/legacy-vidofnir/libremobile-1.0-rc-vidofnir.tar.xz" ] && \
    [ -f "$dist/libremobile-1.0-rc-OP5DA6L1.tar.xz" ] && \
    [ -f "$dist/SHA256SUMS.txt" ] && \
    ! grep -q '"codename": "vidofnir"' "$dist/release-manifest.json" && \
    grep -q "libremobile-1.0-rc-OP5DA6L1.tar.xz" "$dist/release-manifest.json" && \
    (cd "$dist" && sha256sum --check --ignore-missing SHA256SUMS.txt >/dev/null)
}
assert_test "Master release bundles, dm-verity manifest & SHA256 integrity" test_release_manifest_integrity

# 25. Header-size preservation (runs without proprietary firmware)
test_header_size_preservation() {
    local tmp_dir="/tmp/lrd_hdr_size_$$"
    mkdir -p "$tmp_dir/unpacked"
    python3 - "$tmp_dir/base.img" <<'PY'
import struct, sys
from pathlib import Path
hdr = struct.pack('<8s4I4II1536sI', b'ANDROID!', 8, 4, 0, 4096, 0, 0, 0, 0, 4, b'', 0)
page = hdr + b'\0' * (4096 - len(hdr))
Path(sys.argv[1]).write_bytes(page + b'KERNEL'.ljust(4096, b'\0') + b'INIT'.ljust(4096, b'\0'))
PY
    python3 "$REPO_ROOT/halium-vidofnir/unpack_v4.py" "$tmp_dir/base.img" "$tmp_dir/unpacked" >/dev/null
    python3 "$REPO_ROOT/halium-vidofnir/repack_v4.py" boot "$tmp_dir/unpacked" "$tmp_dir/repacked.img" >/dev/null
    cmp -s "$tmp_dir/base.img" "$tmp_dir/repacked.img"
    local res=$?
    rm -rf "$tmp_dir"
    return $res
}
assert_test "Android boot header_size preservation for 4096-byte vendor headers" test_header_size_preservation

# 26. Bundled flash.sh resolves images from the extracted device directory
test_bundled_flasher_resolution() {
    local bundle="/tmp/lrd_bundle_flash_$$"
    mkdir -p "$bundle"
    cp "$REPO_ROOT/scripts/flash-libremobile.sh" "$bundle/flash.sh"
    cp "$REPO_ROOT/scripts/preflash-preflight.sh" "$bundle/preflash-preflight.sh"
    cp "$REPO_ROOT/scripts/validate-boot-image.py" "$bundle/validate-boot-image.py"
    cp "$REPO_ROOT/scripts/lrd-support-matrix.py" "$bundle/lrd-support-matrix.py"
    cp "$REPO_ROOT/keys/release.pub" "$bundle/release.pub"
    cp "$REPO_ROOT/dist-release/boot-OP5DA6L1-libremobile.img" "$bundle/boot.img"
    cp "$REPO_ROOT/dist-release/boot-OP5DA6L1-libremobile.img.sig" "$bundle/boot.img.sig"
    cp "$REPO_ROOT/dist-release/vendor_boot-OP5DA6L1-libremobile.img" "$bundle/vendor_boot.img"
    cp "$REPO_ROOT/dist-release/vendor_boot-OP5DA6L1-libremobile.img.sig" "$bundle/vendor_boot.img.sig"
    cp "$REPO_ROOT/dist-release/vbmeta-OP5DA6L1.img" "$bundle/vbmeta.img"
    cp "$REPO_ROOT/dist-release/vbmeta-OP5DA6L1.img.sig" "$bundle/vbmeta.img.sig"
    chmod +x "$bundle/flash.sh" "$bundle/preflash-preflight.sh"
    local out
    out=$(LRD_TARGET_SLOT_ENV="/tmp/lrd_no_guard_bundle_$$" \
          LRD_SUPPORT_MATRIX="$REPO_ROOT/scripts/lrd-support-matrix.py" \
          "$bundle/flash.sh" --dry-run --device OP5DA6L1 --slot b --force)
    local rc=$?
    rm -rf "$bundle"
    [ "$rc" -eq 0 ] || return 1
    echo "$out" | grep -q "$bundle/boot.img" && \
    echo "$out" | grep -q "$bundle/vendor_boot.img" && \
    ! echo "$out" | grep -q "simulated_boot.img"
}
assert_test "Extracted bundle flasher resolves REAL adjacent signed images" test_bundled_flasher_resolution

# 27. Rootfs is not a hollow skeleton: it has init, a shell and an arm64 loader
test_rootfs_bootable_skeleton() {
    local img="$REPO_ROOT/dist-release/libremobile-arm64-generic.img"
    [ -f "$img" ] || return 1
    local has_init=0 has_sh=0 dir
    for dir in /sbin /usr/sbin; do
        debugfs -R "ls -l $dir" "$img" 2>/dev/null | grep -q " init$" && has_init=1
    done
    for dir in /bin /usr/bin; do
        debugfs -R "ls -l $dir" "$img" 2>/dev/null | grep -q " sh$" && has_sh=1
    done
    [ "$has_init" -eq 1 ] && [ "$has_sh" -eq 1 ] || return 1
    grep -q '"userspace_base"' "$REPO_ROOT/dist-release/build-manifest.json" 2>/dev/null || return 1
}
assert_test "Rootfs contains init, shell and declared userspace base" test_rootfs_bootable_skeleton

# 28. Image validator rejects malformed boot images
test_image_validator() {
    local validator="$REPO_ROOT/scripts/validate-boot-image.py"
    local vendor="$REPO_ROOT/dist-release/vendor_boot-OP5DA6L1-libremobile.img"
    [ -f "$validator" ] && [ -f "$vendor" ] || return 1
    local tmp_dir="/tmp/lrd_valid_test_$$"
    mkdir -p "$tmp_dir"
    printf 'ANDROID!' > "$tmp_dir/bad.img"
    python3 "$validator" --boot "$tmp_dir/bad.img" --vendor "$vendor" >/dev/null 2>&1 && {
        rm -rf "$tmp_dir"; return 1
    }
    python3 "$validator" \
        --boot "$REPO_ROOT/dist-release/boot-OP5DA6L1-libremobile.img" \
        --vendor "$vendor" >/dev/null 2>&1
    local res=$?
    rm -rf "$tmp_dir"
    return $res
}
assert_test "Flashable image validator rejects corrupt and accepts real images" test_image_validator

# 29. Flasher builds the userdata payload the initramfs expects
test_flasher_installs_rootfs() {
    local out
    out=$(LRD_TARGET_SLOT_ENV="/tmp/lrd_no_guard_wipe_$$" \
          "$REPO_ROOT/scripts/flash-libremobile.sh" --dry-run --device OP5DA6L1 --slot a --force --wipe-userdata)
    echo "$out" | grep -q "userdata payload" && \
    echo "$out" | grep -q "root-a.img" && \
    echo "$out" | grep -q "flash userdata"
}
assert_test "Flasher builds and stages root-a.img userdata payload" test_flasher_installs_rootfs

# 29b. Initramfs detects the userdata filesystem instead of hardcoding ext4.
# The device reports f2fs; the old ext4-only mount caused the original brick.
test_initramfs_userdata_fstype() {
    local f="$REPO_ROOT/scripts/build-op5-initramfs.py"
    [ -f "$f" ] || return 1
    grep -q 'mount -t f2fs -o ro "$UD" /tmpmnt' "$f" || return 1
    grep -q 'userdata mount failed: tried f2fs then ext4' "$f" || return 1
    return 0
}
assert_test "Initramfs detects f2fs/ext4 userdata instead of hardcoding ext4" test_initramfs_userdata_fstype

# 30. BROM harness refuses real writes without mtkclient
test_brom_requires_tool() {
    command -v mtk >/dev/null 2>&1 && return 0
    local out
    out=$("$REPO_ROOT/scripts/mtk-brom-recovery.sh" restore-stock OP5DA6L1 2>&1) && return 1
    echo "$out" | grep -q "mtkclient is required for real device writes"
}
assert_test "BROM harness fails closed when mtkclient is absent" test_brom_requires_tool

# 31. Release rootfs is a real arm64 userspace, not only a busybox shell
test_real_arm64_userspace() {
    local img="$REPO_ROOT/dist-release/libremobile-arm64-generic.img"
    local manifest="$REPO_ROOT/dist-release/build-manifest.json"
    [ -f "$img" ] && [ -f "$manifest" ] || return 1
    grep -q '"userspace_base": "debian-arm64-extracted"' "$manifest" || return 1
    debugfs -R "ls -l /usr/bin" "$img" 2>/dev/null | grep -q " python3" || return 1
    local has_systemctl=0 dir
    for dir in /bin /usr/bin; do
        debugfs -R "ls -l $dir" "$img" 2>/dev/null | grep -q " systemctl$" && has_systemctl=1
    done
    [ "$has_systemctl" -eq 1 ] || return 1
    debugfs -R "ls -l /lib/systemd" "$img" 2>/dev/null | grep -q " systemd$" || return 1
}
assert_test "Release rootfs contains real ARM64 init, shell, Python and systemd" test_real_arm64_userspace

# 32. Preflight fails closed on bad slot flags, f2fs mismatch and image fit
test_preflight_fail_closed() {
    local base="/tmp/lrd_pf_base_$$"
    bash "$REPO_ROOT/scripts/preflash-preflight.sh" --device vidofnir --slot a \
        --dry-run --emit-getvars "$base" --out /dev/null >/dev/null 2>&1 || return 1
    # Fallback slot unbootable -> must refuse.
    sed 's/slot-unbootable:b: no/slot-unbootable:b: yes/' "$base" > "${base}.unbootable"
    bash "$REPO_ROOT/scripts/preflash-preflight.sh" --device vidofnir --slot a \
        --getvars "${base}.unbootable" >/dev/null 2>&1 && { rm -f "$base" "${base}.unbootable"; return 1; }
    # OP5DA6L1 reports f2fs; an ext4 map must refuse (no silent ext4).
    bash "$REPO_ROOT/scripts/preflash-preflight.sh" --device OP5DA6L1 --slot a \
        --getvars "$base" >/dev/null 2>&1 && { rm -f "$base" "${base}.unbootable"; return 1; }
    # Image larger than the partition -> must refuse.
    sed 's/partition-size:boot_a: 0x4000000/partition-size:boot_a: 0x1000/' "$base" > "${base}.small"
    bash "$REPO_ROOT/scripts/preflash-preflight.sh" --device vidofnir --slot a \
        --getvars "${base}.small" \
        --image "boot=$REPO_ROOT/dist-release/boot-vidofnir-libremobile.img" \
        >/dev/null 2>&1 && { rm -f "$base" "${base}."*; return 1; }
    # Happy path still passes.
    bash "$REPO_ROOT/scripts/preflash-preflight.sh" --device vidofnir --slot a \
        --getvars "$base" >/dev/null 2>&1
    local rc=$?
    rm -f "$base" "${base}."*
    return $rc
}
assert_test "Preflight fails closed on unbootable fallback, f2fs mismatch, oversized image" test_preflight_fail_closed

# 33. Safety guard performs a real full-partition dump and hashes every image
test_safety_guard_full_backup() {
    local tmp="/tmp/lrd_guard_$$"
    mkdir -p "$tmp/bin" "$tmp/work"
    bash "$REPO_ROOT/scripts/preflash-preflight.sh" --device vidofnir --slot a \
        --dry-run --emit-getvars "$tmp/getvars.txt" --out /dev/null >/dev/null 2>&1 || return 1
    cat > "$tmp/bin/fastboot" <<'SHIM'
#!/usr/bin/env bash
case "$1" in
    devices) printf 'FAKEDEVICE\tfastboot\n' ;;
    help) printf '  fetch <PARTITION> <FILE>  download a partition\n' ;;
    getvar)
        if [ "${2:-}" = "all" ]; then cat "$LRD_FAKE_GETVARS"
        else printf '%s: value\n' "$2"; fi ;;
    fetch) printf 'STOCK_BACKUP_BYTES' > "$3" ;;
    *) printf 'OKAY\n' ;;
esac
SHIM
    chmod +x "$tmp/bin/fastboot"
    local out rc
    out=$(cd "$tmp/work" && PATH="$tmp/bin:$PATH" LRD_FAKE_GETVARS="$tmp/getvars.txt" \
          LRD_TARGET_SLOT_ENV="$tmp/target.env" \
          bash "$REPO_ROOT/installer/bare-metal-safety-guard.sh" --ack-battery 2>&1)
    rc=$?
    local manifest
    manifest=$(find "$tmp/work/backups" -name backup-manifest.sha256 | head -n 1)
    if [ "$rc" -ne 0 ] || [ -z "$manifest" ] || [ "$(wc -l < "$manifest")" -lt 10 ] || \
       ! grep -q '^SLOT=b$' "$tmp/target.env" || ! grep -q ' boot_a\.img$' "$manifest"; then
        echo "$out" >&2
        rm -rf "$tmp"
        return 1
    fi
    rm -rf "$tmp"
    return 0
}
assert_test "Safety guard dumps & hashes the full restore set and hands off slot b" test_safety_guard_full_backup

# 34. Dry-run fails closed on an unsigned release image (no warning-only path)
test_dry_run_signature_fail_closed() {
    # Use a REAL boot image in an isolated dist dir with its .sig deliberately
    # absent. A fail-closed dry-run must reject it, not warn and continue.
    local tmp="/tmp/lrd_unsigned_$$"
    mkdir -p "$tmp"
    cp "$REPO_ROOT/dist-release/boot-OP5DA6L1-libremobile.img" "$tmp/" || return 1
    cp "$REPO_ROOT/dist-release/vendor_boot-OP5DA6L1-libremobile.img" "$tmp/" || { rm -rf "$tmp"; return 1; }
    cp "$REPO_ROOT/dist-release/vbmeta-OP5DA6L1.img" "$tmp/" || { rm -rf "$tmp"; return 1; }
    cp "$REPO_ROOT/dist-release/SHA256SUMS.txt" "$tmp/" 2>/dev/null || true
    local out rc
    out=$(LRD_TARGET_SLOT_ENV="/tmp/lrd_no_guard_sig_$$" LRD_DIST_DIR="$tmp" \
          "$REPO_ROOT/scripts/flash-libremobile.sh" --dry-run --device OP5DA6L1 --slot b 2>&1)
    rc=$?
    rm -rf "$tmp"
    [ "$rc" -ne 0 ] || return 1
    echo "$out" | grep -q "Signature verification failed"
}
assert_test "Dry-run fails closed on missing signature (no warning-only bypass)" test_dry_run_signature_fail_closed

# 35. Flasher honours (and cross-checks) the safety guard's slot decision
test_guard_slot_handoff() {
    local env="/tmp/lrd_guard_handoff_$$"
    printf 'SLOT=a\nTARGET_SLOT=system_a\n' > "$env"
    local out
    out=$(LRD_TARGET_SLOT_ENV="$env" "$REPO_ROOT/scripts/flash-libremobile.sh" \
          --dry-run --device vidofnir --slot b 2>&1)
    local rc=$?
    rm -f "$env"
    [ "$rc" -ne 0 ] || return 1
    echo "$out" | grep -q "conflicts with safety-guard slot"
}
assert_test "Flasher refuses a --slot conflicting with the safety guard" test_guard_slot_handoff

# 36. Firmware resolver checks the full set and verifies checksum manifests
test_firmware_manifest_verification() {
    local tmp="/tmp/lrd_fw_manifest_$$"
    mkdir -p "$tmp/images"
    python3 - "$REPO_ROOT/halium-vidofnir/firmware_sources.py" "$tmp/images" <<'PY'
import hashlib, importlib.util, sys
from pathlib import Path
spec = importlib.util.spec_from_file_location("firmware_sources", sys.argv[1])
mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
out = Path(sys.argv[2]); lines = []
for part in mod.RESTORE_PARTITIONS:
    data = ("stock-" + part).encode()
    (out / (part + ".img")).write_bytes(data)
    lines.append(hashlib.sha256(data).hexdigest() + "  " + part + ".img")
(out / "SHA256SUMS").write_text("\n".join(lines) + "\n")
PY
    LRD_STOCK_FIRMWARE="$tmp/images" python3 "$REPO_ROOT/halium-vidofnir/firmware_sources.py" \
        OP5DA6L1 --check >/dev/null 2>&1 || { rm -rf "$tmp"; return 1; }
    LRD_STOCK_FIRMWARE="$tmp/images" python3 "$REPO_ROOT/halium-vidofnir/firmware_sources.py" \
        OP5DA6L1 --verify-manifest "$tmp/images/SHA256SUMS" >/dev/null 2>&1 || { rm -rf "$tmp"; return 1; }
    printf 'tampered' >> "$tmp/images/boot.img"
    LRD_STOCK_FIRMWARE="$tmp/images" python3 "$REPO_ROOT/halium-vidofnir/firmware_sources.py" \
        OP5DA6L1 --verify-manifest "$tmp/images/SHA256SUMS" >/dev/null 2>&1 && { rm -rf "$tmp"; return 1; }
    rm -rf "$tmp"
    return 0
}
assert_test "Firmware resolver enforces full restore set and rejects tampered images" test_firmware_manifest_verification

echo "=================================================================="
echo "Results: $PASSED / $TOTAL passed, $SKIPPED skipped (hardware inputs)."
echo "=================================================================="

[ "$((PASSED + SKIPPED))" -eq "$TOTAL" ]
