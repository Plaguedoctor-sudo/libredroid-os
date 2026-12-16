#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# lrd-apparmor-enforce.sh — Generate and enforce AppArmor profiles targeting actual /usr/bin/lrd-* binaries
# Integrates with lrd-apparmor.service and lrd-harden.service.

set -euo pipefail

readonly TAG="lrd-apparmor"
PROFILE_DIR="${LRD_APPARMOR_DIR:-/etc/apparmor.d/libredroid}"
DROP_IN_DIR="${LRD_SYSTEMD_DIR:-/etc/systemd/system}/lrd-harden.service.d"
DROP_IN_FILE="${DROP_IN_DIR}/90-apparmor-enforce.conf"

log()  { logger -t "${TAG}" -- "$*" 2>/dev/null || echo "[${TAG}] $*"; }
info() { log "INFO  $*"; }
warn() { log "WARN  $*"; }
die()  { log "ERROR $*"; exit 1; }

write_profile_lrdd() {
    cat > "${PROFILE_DIR}/usr.bin.lrdd" <<'PROFILE'
# SPDX-License-Identifier: GPL-3.0-or-later
# AppArmor profile for lrdd (LibreDroid display/session daemon)
#include <tunables/global>

profile lrdd /usr/bin/lrdd flags=(attach_disconnected) {
  #include <abstractions/base>
  #include <abstractions/dbus-session-strict>
  #include <abstractions/wayland>
  #include <abstractions/fonts>

  owner /run/libredroid/** rw,
  owner /run/libredroid/  rw,

  /etc/libredroid/** r,
  /etc/lrd/** r,
  owner /var/lib/libredroid/** rw,

  /run/libredroid/notify.sock rw,
  /run/libredroid/bridge.sock r,
  /run/user/[0-9]*/wayland-* rw,
  /run/systemd/journal/socket w,

  /dev/dri/** rw,
  /sys/class/drm/** r,
  /sys/class/backlight/** rw,
  /sys/class/power_supply/** r,

  deny network,
  deny capability sys_admin,
  deny capability sys_rawio,
  deny capability sys_ptrace,
}
PROFILE
}

write_profile_lrd_dnsd() {
    cat > "${PROFILE_DIR}/usr.bin.lrd-dnsd" <<'PROFILE'
# SPDX-License-Identifier: GPL-3.0-or-later
# AppArmor profile for lrd-dnsd (privacy DNS resolver daemon)
#include <tunables/global>

profile lrd-dnsd /usr/bin/lrd-dnsd flags=(attach_disconnected) {
  #include <abstractions/base>
  #include <abstractions/nameservice>

  network inet  stream,
  network inet6 stream,
  network inet  dgram,
  network inet6 dgram,

  /var/cache/libredroid/dns/** rw,
  /etc/libredroid/dns.conf r,
  /etc/libredroid/dnsd/** r,

  /run/libredroid/dns.sock rw,
  owner /run/libredroid/ r,
  /run/systemd/journal/socket w,

  deny /etc/** w,
  deny /usr/** w,
  deny /bin/** w,

  deny capability net_admin,
  deny capability sys_admin,
}
PROFILE
}

write_profile_lrd_poisoner() {
    cat > "${PROFILE_DIR}/usr.bin.lrd-poisoner" <<'PROFILE'
# SPDX-License-Identifier: GPL-3.0-or-later
# AppArmor profile for lrd-poisoner (network traffic anonymiser / tor wrapper)
#include <tunables/global>

profile lrd-poisoner /usr/bin/lrd-poisoner flags=(attach_disconnected) {
  #include <abstractions/base>

  network inet  stream,
  network inet6 stream,

  /var/lib/libredroid/tor/** rw,
  /etc/libredroid/torrc r,
  /etc/libredroid/poisoner/** r,

  /run/libredroid/tor-control.sock rw,
  /run/libredroid/socks.sock rw,
  owner /run/libredroid/ r,

  deny ptrace,
  deny capability sys_ptrace,
  deny capability net_admin,
  deny capability sys_admin,

  /run/systemd/journal/socket w,
}
PROFILE
}

write_profile_lrd_bridge() {
    cat > "${PROFILE_DIR}/usr.bin.lrd-bridge" <<'PROFILE'
# SPDX-License-Identifier: GPL-3.0-or-later
# AppArmor profile for LibreDroid bridge (/opt/libredroid/server.js on node)
#include <tunables/global>

profile lrd-bridge /usr/bin/node flags=(attach_disconnected) {
  #include <abstractions/base>
  #include <abstractions/nameservice>

  /opt/libredroid/** r,
  /usr/share/nodejs/** r,
  /usr/lib/nodejs/** r,
  /usr/lib/*/nodejs/** r,
  /usr/share/novnc/** r,
  /etc/ssl/certs/** r,
  /usr/share/ca-certificates/** r,
  /etc/lrd/bridge.token r,
  /etc/lrd/bridge.env r,
  /etc/lrd/bridge/** r,
  /run/lrd/** rw,
  /run/libredroid/** rw,
  /var/lib/libredroid/** rw,
  /tmp/** rwk,

  owner /proc/[0-9]*/** r,
  /proc/cpuinfo r,
  /proc/meminfo r,
  /proc/stat r,
  /proc/uptime r,
  /proc/loadavg r,
  /proc/net/** r,

  /usr/bin/lrd-bridge-auth Cx -> lrd-bridge-auth,
  /usr/bin/lrd-* rix,
  /usr/bin/systemctl rix,
  /usr/bin/uptime rix,
  /usr/bin/uname rix,
  /usr/bin/ip rix,
  /usr/bin/nmcli rix,
  /usr/bin/brightnessctl rix,
  /usr/bin/dash rix,
  /bin/sh rix,

  /run/systemd/journal/socket w,
  /sys/fs/cgroup/** r,
  /sys/devices/system/cpu/** r,
  /sys/class/power_supply/** r,
  /sys/class/backlight/** rw,

  network inet stream,
  network inet dgram,
  network inet6 stream,
  network inet6 dgram,
  network unix stream,
  network netlink raw,

  deny capability sys_admin,
  deny capability sys_ptrace,
  deny ptrace,

  profile lrd-bridge-auth /usr/bin/lrd-bridge-auth flags=(attach_disconnected) {
    #include <abstractions/base>
    /run/libredroid/bridge-tokens.json r,
    /etc/lrd/bridge.token r,
    /run/systemd/journal/socket w,
    deny network,
  }
}
PROFILE
}

write_profile_lrd_telephonyd() {
    cat > "${PROFILE_DIR}/usr.bin.lrd-telephonyd" <<'PROFILE'
# SPDX-License-Identifier: GPL-3.0-or-later
# AppArmor profile for lrd-telephonyd (modem / telephony daemon)
#include <tunables/global>

profile lrd-telephonyd /usr/bin/lrd-telephonyd flags=(attach_disconnected) {
  #include <abstractions/base>
  #include <abstractions/dbus-strict>

  dbus (send) bus=system interface="org.freedesktop.ModemManager1*",

  /dev/ttyUSB[0-9]* rw,
  /dev/ttyACM[0-9]* rw,
  /dev/modem rw,

  /run/libredroid/telephony.sock rw,
  /var/lib/libredroid/telephony/** rw,
  /etc/libredroid/telephony/** r,
  owner /run/libredroid/ r,

  network inet  stream,
  /run/systemd/journal/socket w,

  deny capability sys_admin,
  deny capability sys_rawio,
  deny ptrace,
}
PROFILE
}

write_profile_lrd_sensord() {
    cat > "${PROFILE_DIR}/usr.bin.lrd-sensord" <<'PROFILE'
# SPDX-License-Identifier: GPL-3.0-or-later
# AppArmor profile for lrd-sensord (hardware sensor aggregator)
#include <tunables/global>

profile lrd-sensord /usr/bin/lrd-sensord flags=(attach_disconnected) {
  #include <abstractions/base>

  /sys/bus/iio/devices/** r,
  /dev/input/event[0-9]* r,
  /sys/class/input/** r,

  /run/libredroid/sensors.sock rw,
  owner /run/libredroid/ r,
  /etc/libredroid/sensors/** r,

  /run/systemd/journal/socket w,

  deny network,
  deny capability sys_admin,
  deny capability sys_rawio,
  deny ptrace,
}
PROFILE
}

create_profiles() {
    info "Creating profile directory: ${PROFILE_DIR}"
    mkdir -p "${PROFILE_DIR}"

    write_profile_lrdd
    write_profile_lrd_dnsd
    write_profile_lrd_poisoner
    write_profile_lrd_bridge
    write_profile_lrd_telephonyd
    write_profile_lrd_sensord

    info "All profiles written to ${PROFILE_DIR}"
}

validate_profiles() {
    local ok=0 fail=0 profile name parser
    parser="$(command -v apparmor_parser || echo /usr/sbin/apparmor_parser)"
    [ -x "$parser" ] || die "apparmor_parser not found"

    shopt -s nullglob
    for profile in "${PROFILE_DIR}"/*; do
        [ -f "${profile}" ] || continue
        name="$(basename "${profile}")"
        if "$parser" -Q -K "${profile}" >/dev/null 2>&1; then
            info "Syntax OK: ${name}"
            ok=$((ok + 1))
        else
            warn "Syntax FAIL: ${name}"
            "$parser" -Q -K "${profile}" >&2 || true
            fail=$((fail + 1))
        fi
    done
    shopt -u nullglob
    [ "$ok" -gt 0 ] || die "No profiles found in ${PROFILE_DIR}"
    [ "$fail" -eq 0 ] || die "${fail} profile(s) failed parser validation"
}

enforce_profiles() {
    local ok=0 fail=0 profile name parser
    parser="$(command -v apparmor_parser || echo /usr/sbin/apparmor_parser)"

    shopt -s nullglob
    for profile in "${PROFILE_DIR}"/*; do
        [ -f "${profile}" ] || continue
        name="$(basename "${profile}")"
        if command -v aa-enforce >/dev/null 2>&1; then
            if aa-enforce "${profile}" 2>&1 | logger -t "${TAG}" 2>/dev/null || aa-enforce "${profile}" >/dev/null 2>&1; then
                info "Enforced (aa-enforce): ${name}"
                ok=$((ok + 1))
            else
                warn "Failed to enforce: ${name}"
                fail=$((fail + 1))
            fi
        elif [ -x "$parser" ]; then
            if "$parser" -r -W "${profile}" >/dev/null 2>&1; then
                info "Loaded enforcing (apparmor_parser): ${name}"
                ok=$((ok + 1))
            else
                warn "Failed to load: ${name}"
                fail=$((fail + 1))
            fi
        else
            die "Neither aa-enforce nor apparmor_parser available"
        fi
    done
    shopt -u nullglob

    info "Enforcement complete — OK: ${ok}, FAILED: ${fail}"
    [ "$fail" -eq 0 ] || die "${fail} profile(s) could not be enforced"
}

install_dropin() {
    mkdir -p "${DROP_IN_DIR}"
    cat > "${DROP_IN_FILE}" <<'DROPIN'
# Auto-generated by lrd-apparmor-enforce.sh — do not edit manually
[Service]
ExecStartPost=/usr/bin/lrd-apparmor-enforce --enforce-only
DROPIN
    info "Drop-in installed at ${DROP_IN_FILE}"
    systemctl daemon-reload 2>/dev/null || true
}

main() {
    local enforce_only=false generate_only=false validate_only=false
    for arg in "$@"; do
        case "${arg}" in
            --enforce-only) enforce_only=true ;;
            --generate-only) generate_only=true ;;
            --validate) validate_only=true ;;
            --help|-h)
                echo "Usage: $0 [--generate-only|--validate|--enforce-only]"
                exit 0 ;;
            *) die "Unknown argument: ${arg}" ;;
        esac
    done

    if [[ "${generate_only}" == true ]]; then
        create_profiles
        exit 0
    fi

    if [[ "${validate_only}" == true ]]; then
        create_profiles
        validate_profiles
        exit 0
    fi

    if [[ "${EUID}" -ne 0 ]]; then
        die "Must run as root"
    fi

    if [[ "${enforce_only}" == false ]]; then
        create_profiles
        install_dropin
    fi

    enforce_profiles
    info "lrd-apparmor-enforce complete"
}

main "$@"
