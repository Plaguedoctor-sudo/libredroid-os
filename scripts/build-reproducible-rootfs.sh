#!/usr/bin/env bash
# ==============================================================================
# LibreMobile OS — Reproducible, Blob-Free, Privacy-First Rootfs Builder
# Spec compliance: LibreDroid System Design v0.1 §1, §2, §3, §8, §9, §14
#
# Principles Enforced:
# 1. Bit-for-bit reproducibility via pinned snapshot.debian.org and fixed seeds.
# 2. 100% Free Software in the rootfs image — ZERO proprietary vendor blobs.
# 3. Deny-by-default egress firewall and local Unbound DoT baked in.
# 4. Profile-driven hardware adaptation executed after boot.
# ==============================================================================
set -euo pipefail

# 1. Deterministic Reproducible Build Environment
export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-1700000000}"
export E2FSPROGS_FAKE_TIME="${SOURCE_DATE_EPOCH:-1700000000}"
export TZ="UTC"
export LC_ALL="C.UTF-8"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
OUTPUT_DIR="${1:-${REPO_ROOT}/dist-rootfs}"
ROOTFS_IMG="${OUTPUT_DIR}/libremobile-arm64-generic.img"
STAGE_DIR="/tmp/lrd_stage_$$"
SIZE="${ROOTFS_SIZE:-2G}"

# Pinned Debian Snapshot (Debian 12 Bookworm, locked timestamp)
DEBIAN_SUITE="bookworm"
DEBIAN_SNAPSHOT="20231201T000000Z"
DEBIAN_MIRROR="http://snapshot.debian.org/archive/debian/${DEBIAN_SNAPSHOT}/"

# Deterministic Filesystem Constants
MKE2FS_UUID="6a2659b4-f389-edff-e907-35ebf5f96cef"
MKE2FS_HASH_SEED="deadbeef-cafe-0000-0000-000000000000"

GREEN='\033[0;32m'
CYAN='\033[0;36m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

say(){ echo -e "${CYAN}::${NC} $*"; }
warn(){ echo -e "${YELLOW}!!${NC} $*" >&2; }
die(){ echo -e "${RED}xx${NC} $*" >&2; exit 1; }

echo -e "${CYAN}======================================================================${NC}"
echo -e "${CYAN}   LibreMobile OS — Reproducible Sovereign Rootfs Builder             ${NC}"
echo -e "${CYAN}   Target: ARM64 Generic Generic Rootfs (Zero Proprietary Blobs)      ${NC}"
echo -e "${CYAN}   Snapshot: ${DEBIAN_SUITE} @ ${DEBIAN_SNAPSHOT}                     ${NC}"
echo -e "${CYAN}======================================================================${NC}"

mkdir -p "$OUTPUT_DIR"
rm -rf "$STAGE_DIR"
mkdir -p "$STAGE_DIR"

cleanup() {
    rm -rf "$STAGE_DIR"
}
trap cleanup EXIT

# 2. Base Skeleton & Directory Structure
say "[1/6] Staging rootfs hierarchy..."
mkdir -p "$STAGE_DIR"/{bin,sbin,usr/bin,usr/sbin,usr/lib,usr/share,etc,var,run,tmp,root,home}
mkdir -p "$STAGE_DIR"/etc/{nftables,unbound/unbound.conf.d,firefox/policies,systemd/system/sysinit.target.wants,systemd/system/multi-user.target.wants}
mkdir -p "$STAGE_DIR"/usr/share/profiles
mkdir -p "$STAGE_DIR"/var/lib/{egress/policy,libredroid}
mkdir -p "$STAGE_DIR"/{dev,proc,sys,vendor,odm,product,system_ext}

# FHS links are only needed for the minimal base; a real Debian base already
# has populated /bin and /sbin and must keep them.
ensure_fhs_links() {
    local d
    for d in bin sbin; do
        if [ -d "${STAGE_DIR}/${d}" ] && [ -z "$(ls -A "${STAGE_DIR}/${d}" 2>/dev/null)" ]; then
            rmdir "${STAGE_DIR}/${d}"
            ln -s "usr/${d}" "${STAGE_DIR}/${d}"
        fi
    done
    if [ -f "${STAGE_DIR}/bin/dash" ] && [ ! -e "${STAGE_DIR}/bin/sh" ]; then
        ln -s dash "${STAGE_DIR}/bin/sh"
    fi
}

# 3. Base Packages Bootstrap
stage_minimal_base() {
    # Fail closed for release builds: a busybox-only tree has no compositor, no
    # IME and no real libc. It can only exist in an explicitly opted-in dev build.
    if [ "$BUILD_MODE" = "release" ]; then
        die "REFUSED: minimal busybox userspace cannot be a release rootfs (no compositor/IME/libc/init). Set LRD_BUILD_MODE=dev for an explicit NON-RELEASE test build."
    fi
    local busybox="${SCRIPT_DIR}/base/arm64-busybox"
    [ -x "$busybox" ] || die "Vendored ARM64 busybox base missing: $busybox"
    warn "Building an EXPLICIT minimal busybox userspace (no mmdebstrap)."
    warn "Python-dependent lrd daemons are staged but cannot run in this base."
    cp "$busybox" "${STAGE_DIR}/usr/bin/busybox"
    for applet in sh ash cat echo mount umount mkdir hostname reboot poweroff \
                  ps ls cp mv rm printf grep sed awk sleep touch kill; do
        ln -s busybox "${STAGE_DIR}/usr/bin/${applet}"
    done
    ln -s ../bin/busybox "${STAGE_DIR}/usr/sbin/init"
    cat > "${STAGE_DIR}/etc/inittab" <<'EOF'
::sysinit:/bin/mount -t proc proc /proc
::sysinit:/bin/mount -t sysfs sysfs /sys
::sysinit:/bin/mkdir -p /dev/pts
::sysinit:/bin/mount -t devpts devpts /dev/pts
::sysinit:/bin/hostname -F /etc/hostname
::respawn:/bin/sh
::ctrlaltdel:/sbin/reboot
EOF
    echo 'root:x:0:0:root:/root:/bin/sh' > "${STAGE_DIR}/etc/passwd"
    echo 'root:x:0:' > "${STAGE_DIR}/etc/group"
}

# --- Build mode: `release` (default, fail-closed) vs explicit `dev` -------------
# The minimal busybox userspace is a DEVELOPMENT AID ONLY. It has no compositor,
# no IME and no real libc, and is NEVER a shippable release artifact. Absence of
# LRD_BASE_ROOTFS must NOT silently select it for a release build.
BUILD_MODE="${LRD_BUILD_MODE:-release}"
case "$BUILD_MODE" in
  release|dev) ;;
  *) die "LRD_BUILD_MODE must be 'release' or 'dev' (got: '$BUILD_MODE')" ;;
esac
# Legacy explicit dev switches; these are the only way to opt into the hollow base.
if [ "${LRD_DEV_MODE:-0}" = "1" ] || [ "${LRD_ALLOW_MINIMAL:-0}" = "1" ]; then
  BUILD_MODE="dev"
fi
STAGED_USERSPACE=0
if [ "$BUILD_MODE" = "release" ]; then
  say "Build mode: RELEASE — hollow/minimal rootfs is rejected (fail-closed)."
else
  warn "Build mode: DEV — minimal busybox fallback permitted; this is NOT a release artifact."
fi

BASE_MODE="minimal-busybox"
if [ -n "${LRD_BASE_ROOTFS:-}" ]; then
    # A real, pinned arm64 userspace prepared by mmdebstrap (variant=extract).
    [ -d "$LRD_BASE_ROOTFS" ] || die "LRD_BASE_ROOTFS is not a directory: $LRD_BASE_ROOTFS"
    [ -L "$LRD_BASE_ROOTFS/sbin/init" ] || [ -f "$LRD_BASE_ROOTFS/sbin/init" ] || \
        die "LRD_BASE_ROOTFS has no /sbin/init"
    if [ -f "$LRD_BASE_ROOTFS/lib/systemd/systemd" ]; then
        INIT_TARGET="$LRD_BASE_ROOTFS/lib/systemd/systemd"
    else
        INIT_TARGET="$LRD_BASE_ROOTFS/sbin/init"
    fi
    file "$INIT_TARGET" | grep -q 'aarch64' || \
        die "LRD_BASE_ROOTFS init binary is not ARM64"
    [ -f "$LRD_BASE_ROOTFS/bin/dash" ] || [ -f "$LRD_BASE_ROOTFS/bin/bash" ] || \
        die "LRD_BASE_ROOTFS has no real shell"
    say "[2/6] Using prepared ARM64 Debian base: $LRD_BASE_ROOTFS"
    case "$LRD_BASE_ROOTFS" in
      */build/arm64-userspace/rootfs|*/build/arm64-userspace/rootfs/)
        say "      Detected STAGED arm64 userspace (build/arm64-userspace/rootfs)."
        STAGED_USERSPACE=1 ;;
    esac
    # A real Debian base has /bin /sbin /lib as symlinks into /usr. The stage
    # skeleton above pre-created them as directories; drop those empty dirs so
    # the base symlinks can be copied verbatim instead of failing the build.
    for d in bin sbin lib lib64; do
        if [ -L "${LRD_BASE_ROOTFS}/${d}" ] && [ -d "${STAGE_DIR}/${d}" ] && \
           [ -z "$(ls -A "${STAGE_DIR}/${d}" 2>/dev/null)" ]; then
            rmdir "${STAGE_DIR}/${d}"
        fi
    done
    cp -a "${LRD_BASE_ROOTFS}/." "${STAGE_DIR}/"
    BASE_MODE="debian-arm64-extracted"
    mkdir -p "${STAGE_DIR}/usr/share/doc/libremobile"
    cat > "${STAGE_DIR}/usr/share/doc/libremobile/base-provenance.txt" <<EOF
ARM64 userspace extracted from Debian bookworm pinned snapshot
${DEBIAN_SNAPSHOT}
Source: ${DEBIAN_MIRROR}
Prepared via LRD_BASE_ROOTFS; no maintainer scripts were run on the host.
Staged userspace: ${STAGED_USERSPACE} (1 = build/arm64-userspace/rootfs)
Build mode: ${BUILD_MODE}
NOTE: presence of a compositor/IME in this tree does NOT imply working hardware
acceleration or a booted GUI on the target. See docs/STATUS.md and POST_MORTEM.md.
EOF
    cp "${REPO_ROOT}/build/arm64-base-packages.txt" \
        "${STAGE_DIR}/usr/share/doc/libremobile/base-packages.txt"
    ensure_fhs_links
else
MMDEBSTRAP="$(which mmdebstrap 2>/dev/null || echo "${HOME}/.local/bin/mmdebstrap")"
if [ -x "$MMDEBSTRAP" ] && [ "${FAST_STAGE:-0}" -ne 1 ]; then
    say "[2/6] Bootstrapping pristine Debian arm64 rootfs via mmdebstrap from snapshot..."
    say "      Mirror: $DEBIAN_MIRROR"
    if "$MMDEBSTRAP" \
        --mode=chrootless \
        --arch=arm64 \
        --variant=essential \
        --aptopt='Acquire::Check-Valid-Until "false";' \
        --aptopt='Acquire::Retries "3";' \
        --include="dash,bash,python3-minimal,systemd,systemd-sysv,udev,dbus,nftables,unbound,wireguard-tools,iproute2,phoc,phosh,cage,squeekboard,wvkbd,pipewire,pipewire-pulse,wireplumber,libinput,libinput-bin" \
        "$DEBIAN_SUITE" \
        "$STAGE_DIR" \
        "$DEBIAN_MIRROR" 2>/dev/null; then
        BASE_MODE="debian-mmdebstrap"
        [ -e "${STAGE_DIR}/usr/bin/sh" ] || [ -e "${STAGE_DIR}/bin/sh" ] || \
            die "mmdebstrap produced no shell; refusing to package a non-bootable rootfs."
    else
        die "mmdebstrap failed. Install a working arm64 bootstrap tool; refusing to emit a hollow rootfs."
    fi
    ensure_fhs_links
else
    stage_minimal_base
    ensure_fhs_links
fi
fi

# 4. Inject Verified LibreMobile Profiles & Early-Boot Applier
say "[3/6] Installing device profiles & early-boot loader..."
# Compile profiles to flat .env
"${REPO_ROOT}/profiles/lrd-profile-compiler" "${REPO_ROOT}/profiles/vidofnir.toml" "${STAGE_DIR}/usr/share/profiles/vidofnir.env"
"${REPO_ROOT}/profiles/lrd-profile-compiler" "${REPO_ROOT}/profiles/OP5DA6L1.toml" "${STAGE_DIR}/usr/share/profiles/OP5DA6L1.env"
cp "${REPO_ROOT}/profiles/vidofnir.toml" "${STAGE_DIR}/usr/share/profiles/"
cp "${REPO_ROOT}/profiles/OP5DA6L1.toml" "${STAGE_DIR}/usr/share/profiles/"
ln -sf vidofnir.toml "${STAGE_DIR}/usr/share/profiles/X23.toml"
ln -sf OP5DA6L1.toml "${STAGE_DIR}/usr/share/profiles/OPD2304.toml"
ln -sf OP5DA6L1.toml "${STAGE_DIR}/usr/share/profiles/ossi.toml"
ln -sf vidofnir.env "${STAGE_DIR}/usr/share/profiles/X23.env"
ln -sf OP5DA6L1.env "${STAGE_DIR}/usr/share/profiles/OPD2304.env"
ln -sf OP5DA6L1.env "${STAGE_DIR}/usr/share/profiles/ossi.env"

cp "${REPO_ROOT}/profiles/lrd-profile-apply" "${STAGE_DIR}/usr/bin/"
chmod 0755 "${STAGE_DIR}/usr/bin/lrd-profile-apply"

cp "${REPO_ROOT}/profiles/lrd-profile.service" "${STAGE_DIR}/etc/systemd/system/"
ln -sf /etc/systemd/system/lrd-profile.service "${STAGE_DIR}/etc/systemd/system/sysinit.target.wants/"

# 5. Inject Deny-by-Default Egress Firewall Stack & Daemon
say "[4/6] Installing egress firewall subsystem (nftables) & audit supervisor..."
cp "${REPO_ROOT}/egress/nftables/lrd-egress.nft" "${STAGE_DIR}/etc/nftables/"
cp "${REPO_ROOT}/egress/bin/lrd-egress-reload" "${STAGE_DIR}/usr/bin/"
cp "${REPO_ROOT}/egress/bin/lrd-egressctl" "${STAGE_DIR}/usr/bin/"
cp "${REPO_ROOT}/egress/daemon/lrd-egressd.py" "${STAGE_DIR}/usr/bin/lrd-egressd"
cp "${REPO_ROOT}/egress/daemon/lrd-waydroid-apk-hook.py" "${STAGE_DIR}/usr/bin/lrd-waydroid-apk-hook"
cp "${REPO_ROOT}/egress/vpn/lrd-vpn-manager.py" "${STAGE_DIR}/usr/bin/lrd-vpn-manager"
cp "${REPO_ROOT}/android/waydroid/lrd-waydroid-freezer" "${STAGE_DIR}/usr/bin/lrd-waydroid-freezer"
cp "${REPO_ROOT}/android/waydroid/lrd-fdroid-installer" "${STAGE_DIR}/usr/bin/lrd-fdroid-installer"
cp "${REPO_ROOT}/scripts/lrd-security-harness.py" "${STAGE_DIR}/usr/bin/lrd-security-harness"
cp "${REPO_ROOT}/os/security/boot/lrd-boot-integrity" "${STAGE_DIR}/usr/bin/lrd-boot-integrity"
cp "${REPO_ROOT}/os/verity/lrd-verity" "${STAGE_DIR}/usr/bin/lrd-verity"
cp "${REPO_ROOT}/os/verity/lrd-verity-check" "${STAGE_DIR}/usr/bin/lrd-verity-check"
cp "${REPO_ROOT}/os/security/rollback/lrd-rollback" "${STAGE_DIR}/usr/bin/lrd-rollback"
cp "${REPO_ROOT}/os/settings/security/lrd-security" "${STAGE_DIR}/usr/bin/lrd-security"
cp "${REPO_ROOT}/os/account/lrd-user" "${STAGE_DIR}/usr/bin/lrd-user"
cp "${REPO_ROOT}/os/security/harden/lrd-apparmor-enforce.sh" "${STAGE_DIR}/usr/bin/lrd-apparmor-enforce"
cp "${REPO_ROOT}/os/security/harden/lrd-cgroup-enforce.sh" "${STAGE_DIR}/usr/bin/lrd-cgroup-enforce"
cp "${REPO_ROOT}/os/security/bridge/lrd-bridge-auth" "${STAGE_DIR}/usr/bin/lrd-bridge-auth"
cp "${REPO_ROOT}/os/desktop/lrd-shell-launch" "${STAGE_DIR}/usr/bin/lrd-shell-launch"
cp "${REPO_ROOT}/os/boot/lrd-super-mount" "${STAGE_DIR}/usr/bin/lrd-super-mount"
mkdir -p "${STAGE_DIR}/usr/sbin"
cp "${REPO_ROOT}/os/crypt/lrd-crypt" "${STAGE_DIR}/usr/sbin/lrd-crypt"
cp "${REPO_ROOT}/os/crypt/lrd-crypt-policy" "${STAGE_DIR}/usr/sbin/lrd-crypt-policy"
chmod 0755 "${STAGE_DIR}/usr/sbin/lrd-crypt" "${STAGE_DIR}/usr/sbin/lrd-crypt-policy"

# Seccomp profile for Chromium shell fallback (step 57)
mkdir -p "${STAGE_DIR}/etc/lrd/seccomp"
cp "${REPO_ROOT}/os/security/harden/lrd-chromium-seccomp.json" "${STAGE_DIR}/etc/lrd/seccomp/lrd-chromium-seccomp.json"

# PAM, pwquality, scoped sudo, and hardened sshd configuration (step 49)
mkdir -p "${STAGE_DIR}/etc/pam.d" "${STAGE_DIR}/etc/security" "${STAGE_DIR}/etc/sudoers.d" "${STAGE_DIR}/etc/ssh/sshd_config.d"
cp "${REPO_ROOT}/os/account/pam.d/"* "${STAGE_DIR}/etc/pam.d/"
if ! find "${STAGE_DIR}/usr/lib" "${STAGE_DIR}/lib" -name "pam_pwquality.so" 2>/dev/null | grep -q .; then
    sed -i '/pam_pwquality\.so/d' "${STAGE_DIR}/etc/pam.d/common-password"
fi
cp "${REPO_ROOT}/os/account/security/pwquality.conf" "${STAGE_DIR}/etc/security/pwquality.conf"
cp "${REPO_ROOT}/os/account/sudoers.d/10-lrd-policy" "${STAGE_DIR}/etc/sudoers.d/10-lrd-policy"
chmod 0440 "${STAGE_DIR}/etc/sudoers.d/10-lrd-policy"
cp "${REPO_ROOT}/os/account/ssh/sshd_config.d/10-lrd-hardening.conf" "${STAGE_DIR}/etc/ssh/sshd_config.d/10-lrd-hardening.conf"

if [ "${BASE_MODE}" != "minimal-busybox" ]; then
    rm -rf "${STAGE_DIR}/var/run" "${STAGE_DIR}/var/lock"
    ln -s /run "${STAGE_DIR}/var/run"
    ln -s /run/lock "${STAGE_DIR}/var/lock"
    chmod 1777 "${STAGE_DIR}/tmp"
    mkdir -p "${STAGE_DIR}/run/sshd" "${STAGE_DIR}/vendor_dlkm" "${STAGE_DIR}/odm_dlkm"
    chmod 0755 "${STAGE_DIR}/run/sshd"

    # Restore setuid/setgid permissions stripped by chrootless extraction
    for suid_bin in usr/bin/sudo bin/su usr/bin/passwd usr/bin/chfn usr/bin/chsh usr/bin/newgrp; do
        [ -f "${STAGE_DIR}/${suid_bin}" ] && chmod 4755 "${STAGE_DIR}/${suid_bin}"
    done
    for sgid_bin in sbin/unix_chkpwd usr/bin/chage usr/bin/expiry; do
        [ -f "${STAGE_DIR}/${sgid_bin}" ] && chmod 2755 "${STAGE_DIR}/${sgid_bin}"
    done
    [ -f "${STAGE_DIR}/etc/sudoers" ] && chmod 0440 "${STAGE_DIR}/etc/sudoers"
    [ -f "${STAGE_DIR}/etc/sudoers.d/README" ] && chmod 0440 "${STAGE_DIR}/etc/sudoers.d/README"
    [ -x "${STAGE_DIR}/usr/bin/gawk" ] && [ ! -e "${STAGE_DIR}/usr/bin/awk" ] && ln -sf gawk "${STAGE_DIR}/usr/bin/awk"
    [ -x "${STAGE_DIR}/usr/bin/nano" ] && [ ! -e "${STAGE_DIR}/usr/bin/editor" ] && ln -sf nano "${STAGE_DIR}/usr/bin/editor"

    # Populate Debian base accounts, service users, and admin user 'lrd' (uid 1000)
    if [ ! -f "${STAGE_DIR}/etc/passwd" ]; then
        cat > "${STAGE_DIR}/etc/passwd" <<'EOF'
root:x:0:0:root:/root:/bin/bash
daemon:x:1:1:daemon:/usr/sbin:/usr/sbin/nologin
bin:x:2:2:bin:/bin:/usr/sbin/nologin
sys:x:3:3:sys:/dev:/usr/sbin/nologin
sync:x:4:65534:sync:/bin:/bin/sync
games:x:5:60:games:/usr/games:/usr/sbin/nologin
man:x:6:12:man:/var/cache/man:/usr/sbin/nologin
lp:x:7:7:lp:/var/spool/lpd:/usr/sbin/nologin
mail:x:8:8:mail:/var/mail:/usr/sbin/nologin
news:x:9:9:news:/var/spool/news:/usr/sbin/nologin
uucp:x:10:10:uucp:/var/spool/uucp:/usr/sbin/nologin
proxy:x:13:13:proxy:/bin:/usr/sbin/nologin
www-data:x:33:33:www-data:/var/www:/usr/sbin/nologin
backup:x:34:34:backup:/var/backups:/usr/sbin/nologin
_apt:x:42:65534::/nonexistent:/usr/sbin/nologin
systemd-network:x:100:102:systemd Network Management:/:/usr/sbin/nologin
systemd-resolve:x:101:103:systemd Resolver:/:/usr/sbin/nologin
systemd-timesync:x:102:104:systemd Time Synchronization:/:/usr/sbin/nologin
messagebus:x:103:105::/nonexistent:/usr/sbin/nologin
sshd:x:104:65534::/run/sshd:/usr/sbin/nologin
unbound:x:105:106::/var/lib/unbound:/usr/sbin/nologin
lrd:x:1000:1000:LibreMobile User:/home/lrd:/bin/bash
nobody:x:65534:65534:nobody:/nonexistent:/usr/sbin/nologin
EOF
    fi
    if [ ! -f "${STAGE_DIR}/etc/group" ]; then
        cat > "${STAGE_DIR}/etc/group" <<'EOF'
root:x:0:
daemon:x:1:
bin:x:2:
sys:x:3:
adm:x:4:lrd
tty:x:5:
disk:x:6:
lp:x:7:
mail:x:8:
news:x:9:
uucp:x:10:
man:x:12:
proxy:x:13:
kmem:x:15:
dialout:x:20:lrd
cdrom:x:24:
sudo:x:27:lrd
audio:x:29:lrd
dip:x:30:
www-data:x:33:
backup:x:34:
operator:x:37:
utmp:x:43:
shadow:x:42:
video:x:44:lrd
sasl:x:45:
plugdev:x:46:lrd
staff:x:50:
users:x:100:
systemd-journal:x:101:
systemd-network:x:102:
systemd-resolve:x:103:
systemd-timesync:x:104:
messagebus:x:105:
unbound:x:106:
kvm:x:107:
render:x:108:lrd
input:x:109:lrd
sgx:x:110:
netdev:x:111:lrd
bluetooth:x:112:lrd
libredroid-admin:x:113:lrd
lrd:x:1000:
nogroup:x:65534:
EOF
    fi
    if [ ! -f "${STAGE_DIR}/etc/shadow" ]; then
        cat > "${STAGE_DIR}/etc/shadow" <<'EOF'
root:!:19675:0:99999:7:::
daemon:*:19675:0:99999:7:::
bin:*:19675:0:99999:7:::
sys:*:19675:0:99999:7:::
sync:*:19675:0:99999:7:::
_apt:*:19675:0:99999:7:::
systemd-network:*:19675:0:99999:7:::
systemd-resolve:*:19675:0:99999:7:::
systemd-timesync:*:19675:0:99999:7:::
messagebus:*:19675:0:99999:7:::
sshd:*:19675:0:99999:7:::
unbound:*:19675:0:99999:7:::
lrd:!:19675:0:99999:7:::
nobody:*:19675:0:99999:7:::
EOF
        chmod 0640 "${STAGE_DIR}/etc/shadow"
    fi
    if [ ! -f "${STAGE_DIR}/etc/gshadow" ]; then
        cat > "${STAGE_DIR}/etc/gshadow" <<'EOF'
root:*::
sudo:*::lrd
shadow:*::
lrd:!::
nogroup:*::
EOF
        chmod 0640 "${STAGE_DIR}/etc/gshadow"
    fi

    mkdir -p "${STAGE_DIR}/home/lrd/.ssh" "${STAGE_DIR}/home/lrd/.lrd" "${STAGE_DIR}/root"
    chmod 0755 "${STAGE_DIR}/home/lrd"
    chmod 0700 "${STAGE_DIR}/home/lrd/.ssh"
    [ -f "${STAGE_DIR}/usr/share/base-files/dot.bashrc" ] && {
        cp "${STAGE_DIR}/usr/share/base-files/dot.bashrc" "${STAGE_DIR}/home/lrd/.bashrc"
        cp "${STAGE_DIR}/usr/share/base-files/dot.bashrc" "${STAGE_DIR}/root/.bashrc"
    }
    [ -f "${STAGE_DIR}/usr/share/base-files/dot.profile" ] && {
        cp "${STAGE_DIR}/usr/share/base-files/dot.profile" "${STAGE_DIR}/home/lrd/.profile"
        cp "${STAGE_DIR}/usr/share/base-files/dot.profile" "${STAGE_DIR}/root/.profile"
    }
    [ -f "${STAGE_DIR}/usr/share/base-files/profile" ] && [ ! -f "${STAGE_DIR}/etc/profile" ] && \
        cp "${STAGE_DIR}/usr/share/base-files/profile" "${STAGE_DIR}/etc/profile"

    cat > "${STAGE_DIR}/etc/nsswitch.conf" <<'EOF'
passwd:         files
group:          files
shadow:         files
hosts:          files dns
networks:       files
protocols:      db files
services:       db files
ethers:         db files
rpc:            db files
EOF
    cat > "${STAGE_DIR}/etc/shells" <<'EOF'
/bin/sh
/bin/dash
/bin/bash
/usr/bin/sh
/usr/bin/bash
EOF
    mkdir -p "${STAGE_DIR}/etc/default"
    printf 'LANG=C.UTF-8\n' > "${STAGE_DIR}/etc/default/locale"

    # Build ca-certificates.crt deterministically from extracted Mozilla roots
    if [ -d "${STAGE_DIR}/usr/share/ca-certificates/mozilla" ]; then
        mkdir -p "${STAGE_DIR}/etc/ssl/certs"
        LC_ALL=C find "${STAGE_DIR}/usr/share/ca-certificates/mozilla" -type f -name '*.crt' | LC_ALL=C sort | \
            xargs cat > "${STAGE_DIR}/etc/ssl/certs/ca-certificates.crt"
        chmod 0644 "${STAGE_DIR}/etc/ssl/certs/ca-certificates.crt"
    fi

    # PAM session includes required by sshd/sudo/su/login (missing in extract mode)
    cat > "${STAGE_DIR}/etc/pam.d/common-session" <<'EOF'
session [default=1]                     pam_permit.so
session requisite                       pam_deny.so
session required                        pam_permit.so
session required                        pam_unix.so
session [success=ok module_unknown=ignore default=ignore] pam_systemd.so
EOF
    if ! find "${STAGE_DIR}/usr/lib" "${STAGE_DIR}/lib" -name "pam_systemd.so" 2>/dev/null | grep -q .; then
        sed -i '/pam_systemd\.so/d' "${STAGE_DIR}/etc/pam.d/common-session"
    fi
    cat > "${STAGE_DIR}/etc/pam.d/common-session-noninteractive" <<'EOF'
session [default=1]                     pam_permit.so
session requisite                       pam_deny.so
session required                        pam_permit.so
session required                        pam_unix.so
EOF

    # OpenSSH daemon config + first-boot host key generator
    if [ -f "${STAGE_DIR}/usr/share/openssh/sshd_config" ] && [ ! -f "${STAGE_DIR}/etc/ssh/sshd_config" ]; then
        cp "${STAGE_DIR}/usr/share/openssh/sshd_config" "${STAGE_DIR}/etc/ssh/sshd_config"
    fi
    if [ -f "${STAGE_DIR}/etc/pam.d/sshd" ]; then
        # GKI Android kernels may not support audit_loginuid writes; do not fail logins on ENOENT/EPERM.
        sed -i 's/^\(session[[:space:]]*\)required\([[:space:]]*pam_loginuid\.so\)/\1optional\2/' "${STAGE_DIR}/etc/pam.d/sshd"
    fi
    cat > "${STAGE_DIR}/etc/systemd/system/lrd-sshd-keygen.service" <<'EOF'
[Unit]
Description=LibreMobile First-Boot OpenSSH Host Key Generator
Before=ssh.service
ConditionPathExists=!/etc/ssh/ssh_host_ed25519_key

[Service]
Type=oneshot
ExecStartPre=/bin/mkdir -p /run/sshd
ExecStart=/usr/bin/ssh-keygen -A

[Install]
WantedBy=multi-user.target
EOF
    ln -sf /etc/systemd/system/lrd-sshd-keygen.service "${STAGE_DIR}/etc/systemd/system/multi-user.target.wants/lrd-sshd-keygen.service"
    if [ -f "${STAGE_DIR}/lib/systemd/system/ssh.service" ]; then
        ln -sf /lib/systemd/system/ssh.service "${STAGE_DIR}/etc/systemd/system/multi-user.target.wants/ssh.service"
    fi

    # Enable USB CDC-ACM serial console login on /dev/ttyGS0 without waiting on dev-ttyGS0.device (CONFIG_DEVTMPFS=n)
    mkdir -p "${STAGE_DIR}/etc/systemd/system/getty.target.wants"
    cat > "${STAGE_DIR}/etc/systemd/system/lrd-ttygs0-getty.service" <<'EOF'
[Unit]
Description=LibreMobile USB Gadget Serial Getty (ttyGS0)
After=lrd-usb-gadget.service systemd-user-sessions.service
ConditionPathExists=/dev/ttyGS0
Conflicts=rescue.service
Before=getty.target rescue.service

[Service]
ExecStart=-/sbin/agetty -o '-p -- \\u' --keep-baud 115200,57600,38400,9600 ttyGS0 vt102
Type=idle
Restart=always
UtmpIdentifier=ttyGS0
StandardInput=tty
StandardOutput=tty
TTYPath=/dev/ttyGS0
TTYReset=yes
TTYVHangup=yes
IgnoreSIGPIPE=no
SendSIGHUP=yes

[Install]
WantedBy=getty.target
EOF
    ln -sf /etc/systemd/system/lrd-ttygs0-getty.service "${STAGE_DIR}/etc/systemd/system/getty.target.wants/lrd-ttygs0-getty.service"

    # Non-blocking hardware/vendor bringup unit (mounts super /vendor + loads display/touch modules + refreshes /dev nodes)
    cat > "${STAGE_DIR}/etc/systemd/system/lrd-hw-bringup.service" <<'EOF'
[Unit]
Description=LibreMobile Hardware Vendor Mount & Display/Touch Bringup
After=local-fs.target lrd-usb-gadget.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/sh -c '/usr/bin/lrd-super-mount > /run/lrd/hw-bringup.txt 2>&1 || true; if [ -f /run/lrd/hwmodules/load.order ]; then while IFS= read -r m; do [ -f "/run/lrd/hwmodules/$m" ] && insmod "/run/lrd/hwmodules/$m" >> /run/lrd/hw-bringup.txt 2>&1 || true; done < /run/lrd/hwmodules/load.order; fi; if [ -x /run/lrd/busybox ]; then /run/lrd/busybox mdev -s 2>/dev/null || true; chmod 0666 /dev/null /dev/zero /dev/random /dev/urandom 2>/dev/null || true; chgrp video /dev/dri/card* 2>/dev/null || true; chmod 0660 /dev/dri/card* 2>/dev/null || true; chgrp input /dev/input/event* 2>/dev/null || true; chmod 0660 /dev/input/event* 2>/dev/null || true; chgrp dialout /dev/ttyGS0 2>/dev/null || true; chmod 0660 /dev/ttyGS0 2>/dev/null || true; fi; { ls -la /dev/dri /dev/input /sys/class/drm /sys/class/backlight 2>&1 || true; } >> /run/lrd/hw-bringup.txt'

[Install]
WantedBy=multi-user.target
EOF
    ln -sf /etc/systemd/system/lrd-hw-bringup.service "${STAGE_DIR}/etc/systemd/system/multi-user.target.wants/lrd-hw-bringup.service"
fi

# Install pinned verity public key & strict verity policy
mkdir -p "${STAGE_DIR}/etc/lrd/keys"
[ -f "${REPO_ROOT}/keys/verity.pub.pem" ] && cp "${REPO_ROOT}/keys/verity.pub.pem" "${STAGE_DIR}/etc/lrd/keys/verity.pub.pem"
[ -f "${REPO_ROOT}/keys/verity.fingerprint" ] && cp "${REPO_ROOT}/keys/verity.fingerprint" "${STAGE_DIR}/etc/lrd/keys/verity.fingerprint"
cat > "${STAGE_DIR}/etc/lrd/verity.conf" <<'EOF'
policy=strict
allow_tofu=0
require_for=rootfs
EOF

# Native ARM64 daemons (cross-compiled in step 12); never ship x86-64 ELFs.
for daemon in telephony/lrd-telephonyd telephony/lrd-telephony sensors/lrd-sensord power/lrd-wakelockd; do
    src="${REPO_ROOT}/android/${daemon}"
    file "$src" | grep -q 'aarch64' || die "Refusing to ship non-ARM64 daemon: $src"
    cp "$src" "${STAGE_DIR}/usr/bin/"
done

chmod 0755 "${STAGE_DIR}/usr/bin/"lrd-*

# Copy AppArmor profiles & enable MAC + cgroup units at boot (steps 54, 55, 58)
mkdir -p "${STAGE_DIR}/etc/apparmor.d/libredroid"
cp -r "${REPO_ROOT}/config/apparmor/"* "${STAGE_DIR}/etc/apparmor.d/" 2>/dev/null || true
LRD_APPARMOR_DIR="${STAGE_DIR}/etc/apparmor.d/libredroid" bash "${REPO_ROOT}/os/security/harden/lrd-apparmor-enforce.sh" --generate-only
cp "${REPO_ROOT}/os/systemd/system/lrd-apparmor.service" "${STAGE_DIR}/etc/systemd/system/"
ln -sf /etc/systemd/system/lrd-apparmor.service "${STAGE_DIR}/etc/systemd/system/sysinit.target.wants/"
ln -sf /etc/systemd/system/lrd-apparmor.service "${STAGE_DIR}/etc/systemd/system/multi-user.target.wants/"

cp "${REPO_ROOT}/os/systemd/system/lrd.slice" "${STAGE_DIR}/etc/systemd/system/"
cp "${REPO_ROOT}/os/systemd/system/lrd-domains.slice" "${STAGE_DIR}/etc/systemd/system/"
cp "${REPO_ROOT}/os/systemd/system/lrd-cgroup.service" "${STAGE_DIR}/etc/systemd/system/"
ln -sf /etc/systemd/system/lrd-cgroup.service "${STAGE_DIR}/etc/systemd/system/multi-user.target.wants/"
LRD_SYSTEMD_DIR="${STAGE_DIR}/etc/systemd/system" bash "${REPO_ROOT}/os/security/harden/lrd-cgroup-enforce.sh" --write-only

# Copy standard egress policy definitions
cp -r "${REPO_ROOT}/egress/policy/"*.toml "${STAGE_DIR}/var/lib/egress/policy/" 2>/dev/null || true

cp "${REPO_ROOT}/egress/systemd/lrd-egress.service" "${STAGE_DIR}/etc/systemd/system/"
ln -sf /etc/systemd/system/lrd-egress.service "${STAGE_DIR}/etc/systemd/system/sysinit.target.wants/"

# Ensure strict non-world-writable permissions on all systemd units and drop-ins
find "${STAGE_DIR}/etc/systemd/system" -type d -exec chmod 0755 {} +
find "${STAGE_DIR}/etc/systemd/system" -type f -exec chmod 0644 {} +

# 6. Inject Local Unbound DoT (DNS-over-TLS) Resolver Config
say "[5/6] Hardening DNS resolution (Unbound DoT to 9.9.9.9 / 1.1.1.1)..."
cat << 'EOF' > "${STAGE_DIR}/etc/unbound/unbound.conf.d/lrd-dot.conf"
# LibreMobile Encrypted DNS Resolver (DoT)
# Enforces DNS privacy: local apps query 127.0.0.1:53, unbound queries upstream DoT on 853.
server:
    interface: 127.0.0.1
    interface: ::1
    port: 53
    do-ip4: yes
    do-ip6: yes
    do-udp: yes
    do-tcp: yes
    access-control: 127.0.0.0/8 allow
    access-control: ::1/128 allow
    hide-identity: yes
    hide-version: yes
    qname-minimisation: yes
    tls-cert-bundle: "/etc/ssl/certs/ca-certificates.crt"

forward-zone:
    name: "."
    forward-tls-upstream: yes
    # Quad9 DoT Upstream
    forward-addr: 9.9.9.9@853#dns.quad9.net
    forward-addr: 149.112.112.112@853#dns.quad9.net
    # Cloudflare DoT Fallback
    forward-addr: 1.1.1.1@853#cloudflare-dns.com
    forward-addr: 1.0.0.1@853#cloudflare-dns.com
EOF

# 7. Inject Hardened Firefox Enterprise Policy
cat << 'EOF' > "${STAGE_DIR}/etc/firefox/policies/policies.json"
{
  "policies": {
    "DisableTelemetry": true,
    "DisableFirefoxStudies": true,
    "DisablePocket": true,
    "DisableFeedbackCommands": true,
    "DisableFirefoxAccounts": true,
    "OverrideFirstRunPage": "",
    "DontCheckDefaultBrowser": true,
    "DNSOverHTTPS": {
      "Enabled": false,
      "Locked": true
    },
    "SearchEngines": {
      "Default": "Mojeek",
      "PreventInstalls": false
    },
    "Preferences": {
      "privacy.resistFingerprinting": true,
      "privacy.trackingprotection.enabled": true,
      "media.autoplay.default": 5,
      "dom.security.https_only_mode": true,
      "layout.css.devPixelsPerPx": "-1.0"
    }
  }
}
EOF

# 8. Sovereign OS Identity & Legal Cleanliness
cat << 'EOF' > "${STAGE_DIR}/etc/os-release"
NAME="LibreMobile OS"
ID=libremobile
ID_LIKE="debian"
VERSION="1.0 (Sovereign)"
VERSION_ID="1.0"
PRETTY_NAME="LibreMobile OS 1.0 (Free & Sovereign GNU/Linux)"
HOME_URL="https://libremobile.org"
SUPPORT_URL="https://libremobile.org"
BUG_REPORT_URL="https://libremobile.org"
EOF

echo "libremobile" > "${STAGE_DIR}/etc/hostname"
cat << 'EOF' > "${STAGE_DIR}/etc/hosts"
127.0.0.1 localhost libremobile
::1       localhost ip6-localhost ip6-loopback
EOF

# Runtime fstab (dm-verity / + persistent userdata overlay + moved /run managed by initramfs)
cat << 'EOF' > "${STAGE_DIR}/etc/fstab"
tmpfs           /tmp       tmpfs  defaults,nosuid,nodev         0 0
EOF

# 8b. RELEASE FAIL-CLOSED GATE --------------------------------------------------
# A release rootfs must be a real userspace, not a hollow busybox shell. We check
# the staged tree before generating the image. Optional stack members (pipewire,
# libinput) are reported truthfully: absent means absent, never fabricated.
verify_release_rootfs() {
    local init_path="" sh_path="" libc="" comp="" ime=""
    local p b missing_list="" missing_json=""
    local pipewire_st="absent" libinput_st="absent" units_st="absent"
    mark_missing() {
        [ -n "$missing_list" ] && missing_list+=", "
        missing_list+="$1"
        [ -n "$missing_json" ] && missing_json+=","
        missing_json+="\"${1//\"/\\\"}\""
    }

    for p in sbin/init usr/sbin/init lib/systemd/systemd usr/lib/systemd/systemd; do
        [ -e "${STAGE_DIR}/${p}" ] && { init_path="$p"; break; }
    done
    [ -n "$init_path" ] || mark_missing "/sbin/init"

    for p in bin/sh usr/bin/sh; do
        [ -e "${STAGE_DIR}/${p}" ] && { sh_path="$p"; break; }
    done
    [ -n "$sh_path" ] || mark_missing "/bin/sh"

    for p in lib/aarch64-linux-gnu/libc.so.6 usr/lib/aarch64-linux-gnu/libc.so.6 \
             lib/libc.so.6 usr/lib/libc.so.6; do
        [ -e "${STAGE_DIR}/${p}" ] && { libc="$p"; break; }
    done
    [ -n "$libc" ] || mark_missing "libc.so.6"

    for b in phoc phosh cage; do
        if [ -e "${STAGE_DIR}/usr/bin/$b" ] || [ -e "${STAGE_DIR}/usr/libexec/$b" ]; then
            comp="$b"; break
        fi
    done
    [ -n "$comp" ] || mark_missing "compositor (phoc/phosh/cage)"

    for b in squeekboard wvkbd; do
        if [ -e "${STAGE_DIR}/usr/bin/$b" ] || [ -e "${STAGE_DIR}/usr/libexec/$b" ]; then
            ime="$b"; break
        fi
    done
    [ -n "$ime" ] || mark_missing "IME (squeekboard/wvkbd)"

    [ -e "${STAGE_DIR}/usr/bin/pipewire" ] && pipewire_st="present"
    find "${STAGE_DIR}/usr/bin" "${STAGE_DIR}/usr/sbin" -maxdepth 1 \
         \( -name 'libinput' -o -name 'libinput-bin' \) 2>/dev/null | grep -q . && libinput_st="present"
    if find "${STAGE_DIR}/etc/systemd" "${STAGE_DIR}/lib/systemd" -name '*.service' \
           2>/dev/null | grep -q .; then units_st="present"; fi

    RELEASE_GATE_JSON="{\"init\":\"$init_path\",\"shell\":\"$sh_path\",\"libc\":\"$libc\",\"compositor\":\"$comp\",\"ime\":\"$ime\",\"pipewire\":\"$pipewire_st\",\"libinput\":\"$libinput_st\",\"systemd_units\":\"$units_st\",\"missing\":[${missing_json}]}"

    if [ -n "$missing_list" ]; then
        warn "Release gate: missing mandatory components: $missing_list"
        if [ "$BUILD_MODE" = "release" ]; then
            die "RELEASE FAIL-CLOSED: rootfs lacks mandatory components ($missing_list). An init-less, shell-less, libc-less, compositor-less or IME-less tree is NOT shippable. Use LRD_BUILD_MODE=dev for an explicit NON-RELEASE test build."
        fi
    else
        say "Release gate passed: init=$init_path shell=$sh_path libc=$libc compositor=$comp ime=$ime"
    fi
    [ "$pipewire_st" = "present" ] || warn "pipewire absent from staged userspace (declared absent — not fabricated)."
    [ "$libinput_st" = "present" ] || warn "libinput absent from staged userspace (declared absent — not fabricated)."
    say "Stack report: pipewire=$pipewire_st libinput=$libinput_st systemd_units=$units_st"
}
verify_release_rootfs

# 9. Deterministic Ext4 Compilation
say "[6/6] Generating bit-for-bit deterministic ext4 filesystem (${ROOTFS_IMG})..."
rm -f "$ROOTFS_IMG"

# Compile time/ctime normalization shim if missing
REPRO_SO="${SCRIPT_DIR}/repro_time.so"
if [ ! -f "$REPRO_SO" ] || [ "${SCRIPT_DIR}/repro_time.c" -nt "$REPRO_SO" ]; then
    gcc -O2 -shared -fPIC -o "$REPRO_SO" "${SCRIPT_DIR}/repro_time.c" -ldl
fi

# Normalize all timestamps to SOURCE_DATE_EPOCH
find "$STAGE_DIR" -exec touch -h -d "@${SOURCE_DATE_EPOCH}" {} +

# Generate bit-for-bit deterministic ext4 image
# -O ^extra_isize,^has_journal eliminates host nanosecond time jitter
# and volatile journal state, strictly required for read-only dm-verity images.
# LD_PRELOAD clamps inode ctime/time and normalizes uid/gid to 0:0 (root).
LRD_ROOT_OWNER=1 LD_PRELOAD="$REPRO_SO" mke2fs -t ext4 \
       -T default \
       -U "$MKE2FS_UUID" \
       -E hash_seed="$MKE2FS_HASH_SEED" \
       -O "^extra_isize,^has_journal" \
       -L "LRDROOT" \
       -d "$STAGE_DIR" \
       -b 4096 \
       "$ROOTFS_IMG" "$SIZE" >/dev/null

# Refuse to ship a filesystem that has no init and no shell.
HAS_INIT=0
for dir in /sbin /usr/sbin; do
    debugfs -R "ls -l $dir" "$ROOTFS_IMG" 2>/dev/null | grep -q " init$" && HAS_INIT=1
done
[ "$HAS_INIT" -eq 1 ] || die "Rootfs has no /sbin/init; refusing to declare it bootable."
HAS_SH=0
for dir in /bin /usr/bin; do
    debugfs -R "ls -l $dir" "$ROOTFS_IMG" 2>/dev/null | grep -q " sh$" && HAS_SH=1
done
[ "$HAS_SH" -eq 1 ] || die "Rootfs has no /bin/sh; refusing to declare it bootable."

# Generate Cryptographic Hashes & Provenance Manifest
cd "$OUTPUT_DIR" || exit 1
sha256sum "$(basename "$ROOTFS_IMG")" > "$(basename "$ROOTFS_IMG").sha256"

cat << EOF > "${OUTPUT_DIR}/build-manifest.json"
{
  "os_name": "LibreMobile OS",
  "version": "1.0.0",
  "architecture": "arm64",
  "userspace_base": "${BASE_MODE}",
  "build_mode": "${BUILD_MODE}",
  "release_artifact": $([ "$BUILD_MODE" = "release" ] && echo true || echo false),
  "staged_userspace": ${STAGED_USERSPACE},
  "release_gate": ${RELEASE_GATE_JSON:-null},
  "license": "GPL-3.0",
  "rootfs_image": "$(basename "$ROOTFS_IMG")",
  "rootfs_sha256": "$(awk '{print $1}' "$(basename "$ROOTFS_IMG").sha256")",
  "source_date_epoch": ${SOURCE_DATE_EPOCH},
  "mke2fs_uuid": "${MKE2FS_UUID}",
  "debian_snapshot": "${DEBIAN_SNAPSHOT}",
  "base_packages_file": "usr/share/doc/libremobile/base-packages.txt",
  "proprietary_blobs_in_rootfs": false,
  "supported_profiles": [
    "vidofnir (Volla Phone X23)",
    "OP5DA6L1 (OnePlus Pad Go)"
  ]
}
EOF

IMG_SIZE=$(du -h "$ROOTFS_IMG" | cut -f1)
echo -e "\n${GREEN}======================================================================${NC}"
echo -e "${GREEN}   REPRODUCIBLE BUILD COMPLETE: LibreMobile Rootfs Ready!            ${NC}"
echo -e "${GREEN}======================================================================${NC}"
echo -e "Image Path:    $ROOTFS_IMG ($IMG_SIZE)"
echo -e "SHA256:        $(cat "${ROOTFS_IMG}.sha256")"
echo -e "Manifest:      ${OUTPUT_DIR}/build-manifest.json"
echo -e "Build mode:    ${BUILD_MODE} (release_artifact=$([ "$BUILD_MODE" = "release" ] && echo true || echo false))"
echo -e "Release gate:  ${RELEASE_GATE_JSON:-not-run}"
echo -e "Blobs in rootfs: 0 vendor blobs (rootfs only; boot/vendor_boot still carry stock blobs — see docs/STATUS.md)"
warn "A compositor/IME in the image does NOT prove working GPU/hardware on the target. See docs/STATUS.md."
echo ""
