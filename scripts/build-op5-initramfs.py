#!/usr/bin/env python3
"""build-op5-initramfs.py — build a coherent minimal generic ramdisk for OP5DA6L1.

Assembles a self-contained generic ramdisk compatible with OP5DA6L1's GKI 5.10
kernel (CONFIG_DEVTMPFS=n, vendor UFS/clock/PMIC drivers in vendor_boot
/lib/modules/) and Debian 12 systemd + dm-verity rootfs:
  - /lrd/bin/busybox (+ applets) avoiding vendor_ramdisk /bin -> /system/bin
  - /lrd/sbin/dmsetup + arm64 shared libs from the release rootfs
  - /lrd/etc/verity/ pinned verity metadata + keys/verity.pub.pem
  - /init: mounts proc/sys/tmpfs-dev, sets up /dev/kmsg + /dev/console, loads
    ordered SoC/UFS/WDT/USB modules from vendor_boot /lib/modules/, populates
    /dev via mdev -s, mounts userdata, verifies & opens root-<slot>.img via
    kernel dm-verity, mounts tmpfs overlayfs on /newroot, configures systemd
    runtime kmsg logging & USB gadget probe, and switch_roots to /sbin/init.

Usage: build-op5-initramfs.py <output.img> [release_dir]
"""
import gzip
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT / "halium-vidofnir"))
import build_halium_boot as b          # noqa: E402
from repack_v4 import repack_boot       # noqa: E402

SOURCE_DATE_EPOCH = int(os.environ.get("SOURCE_DATE_EPOCH", 1700000000))

# Ordered subset of vendor_boot modules.load: SoC clocks/pinctrl/scpsys/PMIC,
# mailbox/SCMI, watchdog (mtk_wdt keeps preloader TOPRGU fed), UFS storage,
# ADC/charger/Type-C/extcon, and USB gadget.
# Deliberately excludes hang-panic/phoenix/unused-panel/eMMC-autok modules.
MODULES_LOAD_ORDER = [
    "mkp.ko",
    "bootprof.ko",
    "dbgtop-drm.ko",
    "mrdump.ko",
    "mtk_disp_notify.ko",
    "aee_aed.ko",
    "mtk_printk_ctrl.ko",
    "log_store.ko",
    "nvmem_mtk-devinfo.ko",
    "mtk_wdt.ko",
    "sec-rng.ko",
    "device-apc-common.ko",
    "device-apc-mt6789.ko",
    "oplusboot.ko",
    "buildvariant.ko",
    "oplus_project.ko",
    "oplus_bootargs.ko",
    "pinctrl-mtk-v2.ko",
    "pinctrl-mt6789.ko",
    "clk-common.ko",
    "clk-mt6789.ko",
    "clk-mt6789-mmsys.ko",
    "clk-mt6789-i2c.ko",
    "clk-mt6789-bus.ko",
    "clk-mt6789-disp_dsc.ko",
    "clk-mt6789-impen.ko",
    "clk-mt6789-audiosys.ko",
    "clk-mt6789-cam.ko",
    "clk-mt6789-img.ko",
    "clk-mt6789-vcodec.ko",
    "clk-mt6789-mfgcfg.ko",
    "mtk-scpsys.ko",
    "mtk-scpsys-mt6789.ko",
    "mtk-scpsys-bringup.ko",
    "clk-bringup.ko",
    "clk-chk-mt6789.ko",
    "pd-chk-mt6789.ko",
    "mtk-mbox.ko",
    "mtk-mbox-mailbox.ko",
    "mtk_rpmsg_mbox.ko",
    "mtk_tinysys_ipi.ko",
    "tinysys-scmi.ko",
    "mtk_dramc.ko",
    "mtk-dvfsrc.ko",
    "mtk-dvfsrc-regulator.ko",
    "mtk-dvfsrc-devfreq.ko",
    "mtk-emi.ko",
    "mtk-smi.ko",
    "mtk-icc-core.ko",
    "mtk_slbc.ko",
    "mtk-cqdma.ko",
    "mtk-uart-apdma.ko",
    "mtk-pmic-wrap.ko",
    "mt6397.ko",
    "rtc-mt6397.ko",
    "regmap-spmi.ko",
    "spmi-mtk-pmif.ko",
    "mtk-spmi-pmic.ko",
    "mt6358-regulator.ko",
    "mtk_boot_common.ko",
    "8250_mtk.ko",
    "device_info.ko",
    "blocktag.ko",
    "rpmb.ko",
    "ufs-mediatek-dbg.ko",
    "phy-mtk-ufs.ko",
    "ufs-mediatek-mod.ko",
    "i2c-mt65xx.ko",
    "mt6577_auxadc.ko",
    "mt635x-auxadc.ko",
    "kfifo_buf.ko",
    "industrialio-triggered-buffer.ko",
    "mt6375.ko",
    "mt6375-adc.ko",
    "mt6375-auxadc.ko",
    "extdev_io_class.ko",
    "rt5133-regulator.ko",
    "mt6368-regulator.ko",
    "clkbuf.ko",
    "reset-ti-syscon.ko",
    "mtk-dvfsrc-helper.ko",
    "emi-mpu.ko",
    "emi.ko",
    "mtk-kpd.ko",
    "mtk-pmic-keys.ko",
    "phy-generic.ko",
    "phy-mtk-tphy.ko",
    "pd_dbg_info.ko",
    "tcpc_class.ko",
    "adapter_class.ko",
    "charger_class.ko",
    "mtk_charger_algorithm_class.ko",
    "kernel_fb.ko",
    "oplus_bsp_fw_update.ko",
    "olc.ko",
    "pmic_lbat_service.ko",
    "mt6375-charger.ko",
    "tcpc_mt6375.ko",
    "tcpc_sgm7220.ko",
    "tcpc_wusb3801x.ko",
    "musb_hdrc.ko",
    "oplus_chg.ko",
    "mt6358_battery.ko",
    "musb_boost.ko",
    "musb_main.ko",
    "extcon-mtk-usb.ko",
    "mtk_chg_type_det.ko",
    "rt_pd_manager.ko",
    "tcpci_late_sync.ko",
    "mtk_pd_charging.ko",
    "reboot-mode.ko",
    "syscon-reboot-mode.ko",
    "cfg80211.ko",
    "mac80211.ko",
]

HW_MODULE_TARGETS = [
    "mtk_iommu.ko",
    "cmdq-platform-mt6789.ko",
    "mmqos-mt6789.ko",
    "mediatek-drm.ko",
    "oplus23971_boe_nt36532_vdo_90hz.ko",
    "pwm-mtk-disp.ko",
    "leds-mtk-disp.ko",
    "spi-mt65xx.ko",
    "oplus_bsp_tp_nt36532_noflash.ko",
]

APPLETS = [
    "sh", "ash", "mount", "umount", "mkdir", "cat", "echo", "tr", "grep",
    "sed", "awk", "cut", "head", "tail", "wc", "losetup", "switch_root",
    "basename", "dirname", "sleep", "ls", "find", "test", "[", "rm", "cp",
    "mv", "ln", "dd", "sync", "reboot", "poweroff", "mknod", "chmod", "chown",
    "insmod", "modprobe", "mdev", "dmesg", "uname", "date", "stat", "touch",
    "printf", "readlink", "env", "seq", "kill", "ps", "which", "tee", "id",
    "httpd", "ifconfig", "ip", "udhcpd", "mountpoint",
]

# Shared libraries needed by Debian 12 arm64 /sbin/dmsetup, /sbin/resize2fs, /sbin/e2fsck.
ROOTFS_EXTRACT_MAP = {
    "/sbin/dmsetup": "lrd/sbin/dmsetup",
    "/sbin/resize2fs": "lrd/sbin/resize2fs",
    "/sbin/e2fsck": "lrd/sbin/e2fsck",
    "/lib/aarch64-linux-gnu/ld-linux-aarch64.so.1": "lib/aarch64-linux-gnu/ld-linux-aarch64.so.1",
    "/lib/aarch64-linux-gnu/libc.so.6": "lib/aarch64-linux-gnu/libc.so.6",
    "/lib/aarch64-linux-gnu/libm.so.6": "lib/aarch64-linux-gnu/libm.so.6",
    "/lib/aarch64-linux-gnu/libdevmapper.so.1.02.1": "lib/aarch64-linux-gnu/libdevmapper.so.1.02.1",
    "/lib/aarch64-linux-gnu/libselinux.so.1": "lib/aarch64-linux-gnu/libselinux.so.1",
    "/usr/lib/aarch64-linux-gnu/libudev.so.1.7.5": "lib/aarch64-linux-gnu/libudev.so.1",
    "/usr/lib/aarch64-linux-gnu/libpcre2-8.so.0.11.2": "lib/aarch64-linux-gnu/libpcre2-8.so.0",
    "/lib/aarch64-linux-gnu/libcom_err.so.2.1": "lib/aarch64-linux-gnu/libcom_err.so.2",
    "/lib/aarch64-linux-gnu/libe2p.so.2.3": "lib/aarch64-linux-gnu/libe2p.so.2",
    "/lib/aarch64-linux-gnu/libext2fs.so.2.4": "lib/aarch64-linux-gnu/libext2fs.so.2",
    "/usr/lib/aarch64-linux-gnu/libblkid.so.1.1.0": "lib/aarch64-linux-gnu/libblkid.so.1",
    "/usr/lib/aarch64-linux-gnu/libuuid.so.1.3.0": "lib/aarch64-linux-gnu/libuuid.so.1",
}


def build_init_script() -> str:
    mod_list = " ".join(MODULES_LOAD_ORDER)
    return f"""#!/lrd/bin/sh
# LibreMobile initramfs for OP5DA6L1 (GKI 5.10 + vendor_boot modules + dm-verity + systemd).
export PATH=/lrd/bin:/lrd/sbin:/bin:/sbin:/usr/bin:/usr/sbin

mount -t proc proc /proc
mount -t sysfs sysfs /sys

# Kernel has CONFIG_DEVTMPFS=n; mount tmpfs on /dev so systemd sees /dev as a mountpoint.
mount -t tmpfs -o mode=0755 dev /dev
mkdir -p /dev/pts /dev/shm /dev/block /dev/block/by-name /dev/mapper /dev/disk/by-label
mkdir -p /run /tmpmnt /lower /ov /newroot

rm -f /dev/null /dev/kmsg /dev/console /dev/zero /dev/random /dev/urandom
mknod -m 666 /dev/null c 1 3
mknod -m 644 /dev/kmsg c 1 11 2>/dev/null || true
mknod -m 600 /dev/console c 5 1 2>/dev/null || true
mknod -m 666 /dev/zero c 1 5 2>/dev/null || true
mknod -m 666 /dev/random c 1 8 2>/dev/null || true
mknod -m 666 /dev/urandom c 1 9 2>/dev/null || true
mknod -m 600 /dev/mapper/control c 10 236 2>/dev/null || true
ln -sf /proc/self/fd /dev/fd
ln -sf /proc/self/fd/0 /dev/stdin
ln -sf /proc/self/fd/1 /dev/stdout
ln -sf /proc/self/fd/2 /dev/stderr

exec </dev/null >/dev/kmsg 2>&1

log() {{
    echo "[lrd-init] $*" >/dev/kmsg
}}

log_lines() {{
    while IFS= read -r line; do
        echo "[lrd-init] $line" >/dev/kmsg
    done
}}

setup_early_usb_gadget() {{
    mkdir -p /sys/kernel/config /run/lrd
    mount -t configfs none /sys/kernel/config 2>/dev/null || true
    G=/sys/kernel/config/usb_gadget/g1
    if [ -d /sys/kernel/config/usb_gadget ] && [ ! -d "$G" ]; then
        mkdir -p "$G/strings/0x409" "$G/configs/c.1/strings/0x409" "$G/functions/ecm.usb0" "$G/functions/acm.usb0"
        echo 0x1d6b > "$G/idVendor"
        echo 0x0104 > "$G/idProduct"
        echo "WOXKUCMNQKQWUGTG" > "$G/strings/0x409/serialnumber"
        echo "LibreMobile" > "$G/strings/0x409/manufacturer"
        echo "LibreMobile OP5DA6L1" > "$G/strings/0x409/product"
        echo "ECM+ACM" > "$G/configs/c.1/strings/0x409/configuration"
        echo "02:11:22:33:44:55" > "$G/functions/ecm.usb0/dev_addr"
        echo "02:11:22:33:44:56" > "$G/functions/ecm.usb0/host_addr"
        ln -sf "$G/functions/ecm.usb0" "$G/configs/c.1/ecm.usb0"
        ln -sf "$G/functions/acm.usb0" "$G/configs/c.1/acm.usb0"
        UDC="$(ls /sys/class/udc 2>/dev/null | grep -v '^dummy' | head -n 1)"
        [ -n "$UDC" ] && echo "$UDC" > "$G/UDC" || true
    fi
    for i in $(seq 1 10); do
        ip link show usb0 >/dev/null 2>&1 && break
        sleep 0.2
    done
    ifconfig usb0 10.42.0.2 netmask 255.255.255.0 up 2>/dev/null || true
    mdev -s 2>/dev/null || true
    chmod 0666 /dev/null /dev/zero /dev/random /dev/urandom 2>/dev/null || true
    touch /run/lrd/udhcpd.leases
    if ip link show usb0 >/dev/null 2>&1; then
        if [ ! -f /run/lrd/udhcpd.pid ] || ! kill -0 "$(cat /run/lrd/udhcpd.pid 2>/dev/null)" 2>/dev/null; then
            /run/lrd/busybox udhcpd -S /run/lrd/udhcpd.conf 2>/dev/null || true
        fi
    fi
    log "early usb gadget UDC=$(cat /sys/kernel/config/usb_gadget/g1/UDC 2>/dev/null || echo none) usb0=$(ip -4 -o addr show usb0 2>/dev/null || echo none)"
}}

fail() {{
    log "FATAL: $*"
    mkdir -p /run/lrd
    [ -x /run/lrd/busybox ] || cp /lrd/bin/busybox /run/lrd/busybox 2>/dev/null || true
    {{
        echo "FATAL: $*"
        echo "--- /sys/class/udc ---"
        ls -la /sys/class/udc /sys/devices/platform/soc/mt_usb /sys/devices/platform/soc/mt_usb/musb-hdrc 2>&1 || true
        echo "cmode=$(cat /sys/devices/platform/soc/mt_usb/musb-hdrc/cmode 2>/dev/null) role=$(cat /sys/class/usb_role/*/role 2>/dev/null)"
        echo "--- /sys/block ---"
        ls -la /sys/block /dev/mapper 2>&1 || true
        echo "--- /proc/modules ---"
        cat /proc/modules 2>&1 || true
    }} > /run/lrd/fail.txt 2>&1
    dmesg > /run/lrd/dmesg.txt 2>&1 || true
    log_lines < /run/lrd/fail.txt
    if ip link show usb0 >/dev/null 2>&1; then
        /run/lrd/busybox udhcpd -S /run/lrd/udhcpd.conf 2>/dev/null || true
        /run/lrd/busybox httpd -p 10.42.0.2:8099 -h /run/lrd 2>/dev/null || true
        sleep 25
    fi
    sync 2>/dev/null || true
    sleep 3
    exit 1
}}

mount -t tmpfs -o mode=0755,nosuid,nodev tmpfs /run
mkdir -p /run/lrd
cp /lrd/bin/busybox /run/lrd/busybox
chmod 0755 /run/lrd/busybox
cat > /run/lrd/udhcpd.conf <<'EOF'
start 10.42.0.10
end 10.42.0.20
interface usb0
lease_file /run/lrd/udhcpd.leases
pidfile /run/lrd/udhcpd.pid
opt subnet 255.255.255.0
opt lease 3600
EOF
log "start (kernel=$(uname -r))"

# 1. Load vendor_boot SoC, watchdog, UFS storage, and USB modules in dependency order.
MOD_LOADED=0
MOD_FAILED=0
for mod in {mod_list}; do
    if [ -f "/lib/modules/$mod" ]; then
        if insmod "/lib/modules/$mod" 2>/dev/null; then
            MOD_LOADED=$((MOD_LOADED + 1))
        else
            MOD_FAILED=$((MOD_FAILED + 1))
            log "warn: insmod $mod failed"
        fi
    fi
done
log "modules loaded=$MOD_LOADED failed=$MOD_FAILED"

# 2. Populate /dev nodes via busybox mdev, bring up early USB gadget, and locate userdata.
mdev -s 2>/dev/null || true
chmod 0666 /dev/null /dev/zero /dev/random /dev/urandom 2>/dev/null || true
if [ -r /sys/class/misc/device-mapper/dev ]; then
    DM_DEV="$(cat /sys/class/misc/device-mapper/dev)"
    DM_MAJ="${{DM_DEV%%:*}}"
    DM_MIN="${{DM_DEV##*:}}"
    rm -f /dev/mapper/control
    mknod -m 600 /dev/mapper/control c "$DM_MAJ" "$DM_MIN"
fi
setup_early_usb_gadget

UD=""
UD_NAME=""
for i in $(seq 1 50); do
    for p in /sys/block/sd*/sd*/uevent /sys/block/*/uevent; do
        [ -f "$p" ] || continue
        if grep -q '^PARTNAME=userdata$' "$p" 2>/dev/null; then
            sysdir="$(dirname "$p")"
            UD_NAME="$(basename "$sysdir")"
            break
        fi
    done
    [ -n "$UD_NAME" ] && break
    sleep 0.2
done

mdev -s 2>/dev/null || true
chmod 0666 /dev/null /dev/zero /dev/random /dev/urandom 2>/dev/null || true
if [ -n "$UD_NAME" ] && [ -r "/sys/class/block/$UD_NAME/dev" ]; then
    NODE_NUM="$(cat "/sys/class/block/$UD_NAME/dev")"
    MAJ="${{NODE_NUM%%:*}}"
    MIN="${{NODE_NUM##*:}}"
    [ -b "/dev/$UD_NAME" ] || mknod -m 660 "/dev/$UD_NAME" b "$MAJ" "$MIN"
    [ -b "/dev/block/$UD_NAME" ] || mknod -m 660 "/dev/block/$UD_NAME" b "$MAJ" "$MIN"
    ln -sf "/dev/$UD_NAME" /dev/block/by-name/userdata
    UD="/dev/$UD_NAME"
fi

[ -n "$UD" ] && [ -b "$UD" ] || fail "userdata block device not found"
log "userdata=$UD ($UD_NAME)"

# The device's userdata is f2fs (verified via fastboot getvar and a rooted dd
# backup). Never assume ext4: that was the original brick, producing
# "mount -t ext4 ... Invalid argument" and a 30s panic. Detect by attempting
# mounts in order and fail closed if neither filesystem works.
UD_FSTYPE=""
if mount -t f2fs -o ro "$UD" /tmpmnt 2>/dev/null; then
    UD_FSTYPE=f2fs
elif mount -t ext4 -o ro "$UD" /tmpmnt 2>/dev/null; then
    UD_FSTYPE=ext4
else
    fail "userdata mount failed: tried f2fs then ext4 on $UD"
fi
log "userdata filesystem=$UD_FSTYPE"

if [ "$UD_FSTYPE" = "ext4" ] && [ ! -f /tmpmnt/.lrd-resized ] && [ -x /lrd/sbin/resize2fs ]; then
    umount /tmpmnt 2>/dev/null || true
    /lrd/sbin/e2fsck -p -f "$UD" >/dev/kmsg 2>&1 || true
    if /lrd/sbin/resize2fs "$UD" >/dev/kmsg 2>&1; then
        log "expanded userdata ext4 to full partition capacity"
    else
        log "warn: resize2fs skipped or failed on $UD"
    fi
    mount -t ext4 -o rw,noatime "$UD" /tmpmnt || fail "userdata ext4 rw mount failed on $UD"
    touch /tmpmnt/.lrd-resized 2>/dev/null || true
else
    # f2fs has no resize2fs/e2fsck here; just remount read-write.
    mount -o remount,rw,noatime /tmpmnt 2>/dev/null || {{
        umount /tmpmnt 2>/dev/null || true
        mount -t "$UD_FSTYPE" -o rw,noatime "$UD" /tmpmnt || \
            fail "userdata $UD_FSTYPE rw mount failed on $UD"
    }}
fi

# 3. Determine active slot and verify dm-verity metadata against pinned AVB-signed values.
CMDLINE="$(cat /proc/cmdline 2>/dev/null || true)"
SLOT_ARG="$(printf '%s' "$CMDLINE" | tr ' ' '\\n' | sed -n 's/^androidboot\\.slot_suffix=//p' | sed 's/^_//' | head -n 1)"
if [ -z "$SLOT_ARG" ] && [ -r /proc/bootconfig ]; then
    SLOT_ARG="$(sed -n 's/^[[:space:]]*androidboot\\.slot_suffix[[:space:]]*=[[:space:]]*"\\?_\\?\\([ab]\\)"\\?.*/\\1/p' /proc/bootconfig | head -n 1)"
fi
SLOT_FILE="$(cat /tmpmnt/slot 2>/dev/null | tr -d ' \\n\\r\\t')"
SLOT="${{SLOT_ARG:-${{SLOT_FILE:-b}}}}"
log "selected slot=$SLOT (cmdline=${{SLOT_ARG:-none}} file=${{SLOT_FILE:-none}})"

IMG="/tmpmnt/root-${{SLOT}}.img"
HASH_IMG="/tmpmnt/rootfs.verity.img"
META="/tmpmnt/verity/lrd-verity_${{SLOT}}.json"
PINNED="/lrd/etc/verity/lrd-verity_${{SLOT}}.json"

[ -f "$IMG" ] || fail "missing rootfs image $IMG"
[ -f "$HASH_IMG" ] || fail "missing verity hash image $HASH_IMG"
[ -f "$META" ] || fail "missing verity metadata $META"
[ -f "$PINNED" ] || fail "missing pinned verity metadata $PINNED"

json_str() {{
    sed -n 's/.*"'"$1"'"[[:space:]]*:[[:space:]]*"\\([^"]*\\)".*/\\1/p' "$2" | head -n 1
}}
json_num() {{
    sed -n 's/.*"'"$1"'"[[:space:]]*:[[:space:]]*\\([0-9][0-9]*\\).*/\\1/p' "$2" | head -n 1
}}

RH="$(json_str rootHash "$META")"
SALT="$(json_str salt "$META")"
BLOCKS="$(json_num dataBlocks "$META")"
PIN_RH="$(json_str rootHash "$PINNED")"
PIN_SALT="$(json_str salt "$PINNED")"
PIN_BLOCKS="$(json_num dataBlocks "$PINNED")"

[ -n "$RH" ] && [ -n "$SALT" ] && [ -n "$BLOCKS" ] || fail "unparseable verity metadata $META"
[ "$RH" = "$PIN_RH" ] && [ "$SALT" = "$PIN_SALT" ] && [ "$BLOCKS" = "$PIN_BLOCKS" ] || \
    fail "verity metadata mismatch (got rh=$RH pinned=$PIN_RH)"
log "verity metadata verified (blocks=$BLOCKS)"

# 4. Bind loop devices (respecting loop.max_part=7 -> loopN minor N*8) and activate dm-verity.
if [ -r /sys/class/misc/loop-control/dev ]; then
    LC_DEV="$(cat /sys/class/misc/loop-control/dev)"
    rm -f /dev/loop-control
    mknod -m 660 /dev/loop-control c "${{LC_DEV%%:*}}" "${{LC_DEV##*:}}"
fi
for idx in 0 1; do
    if [ -r "/sys/class/block/loop${{idx}}/dev" ]; then
        LDEV="$(cat "/sys/class/block/loop${{idx}}/dev")"
        rm -f "/dev/loop${{idx}}"
        mknod -m 660 "/dev/loop${{idx}}" b "${{LDEV%%:*}}" "${{LDEV##*:}}"
    else
        [ -b "/dev/loop${{idx}}" ] || mknod -m 660 "/dev/loop${{idx}}" b 7 "$((idx * 8))"
    fi
done
losetup -r /dev/loop0 "$IMG" || fail "losetup failed for $IMG"
losetup -r /dev/loop1 "$HASH_IMG" || fail "losetup failed for $HASH_IMG"
log "loop devices bound"

SECTORS=$((BLOCKS * 8))
MAPPER_NAME="lrdroot-${{SLOT}}"
/lrd/sbin/dmsetup create "$MAPPER_NAME" --readonly --noudevsync \
    --table "0 $SECTORS verity 1 /dev/loop0 /dev/loop1 4096 4096 $BLOCKS 1 sha256 $RH $SALT" || \
    fail "dmsetup create $MAPPER_NAME failed"

mdev -s 2>/dev/null || true
chmod 0666 /dev/null /dev/zero /dev/random /dev/urandom 2>/dev/null || true
DM_KNAME=""
for d in /sys/block/dm-*; do
    [ -f "$d/dm/name" ] || continue
    if [ "$(cat "$d/dm/name")" = "$MAPPER_NAME" ]; then
        DM_KNAME="$(basename "$d")"
        DNUM="$(cat "$d/dev")"
        [ -b "/dev/$DM_KNAME" ] || mknod -m 660 "/dev/$DM_KNAME" b "${{DNUM%%:*}}" "${{DNUM##*:}}"
        [ -b "/dev/mapper/$MAPPER_NAME" ] || mknod -m 660 "/dev/mapper/$MAPPER_NAME" b "${{DNUM%%:*}}" "${{DNUM##*:}}"
        break
    fi
done
[ -b "/dev/mapper/$MAPPER_NAME" ] || fail "verity device /dev/mapper/$MAPPER_NAME missing"

log "dm-verity status: $(/lrd/sbin/dmsetup status "$MAPPER_NAME")"
log "dm-verity table:  $(/lrd/sbin/dmsetup table "$MAPPER_NAME")"

# 5. Mount verified rootfs read-only, assemble persistent userdata overlay, prepare systemd runtime.
mount -t ext4 -o ro "/dev/mapper/$MAPPER_NAME" /lower || fail "mount verified rootfs failed"
log "mounted verified /lower"

PERSISTENT_OV="no"
OV_DESC="tmpfs"
mkdir -p /tmpmnt/persist/upper /tmpmnt/persist/work 2>/dev/null || true
if [ -d /tmpmnt/persist/upper ] && mount -t overlay overlay \
    -o "lowerdir=/lower,upperdir=/tmpmnt/persist/upper,workdir=/tmpmnt/persist/work" /newroot 2>/dev/null; then
    PERSISTENT_OV="yes"
    OV_DESC="/tmpmnt/persist"
    log "mounted persistent overlayfs /newroot (userdata)"
else
    log "warn: persistent overlay failed, falling back to tmpfs"
    mount -t tmpfs -o mode=0755,size=50% tmpfs /ov || fail "overlay tmpfs mount failed"
    mkdir -p /ov/upper /ov/work
    mount -t overlay overlay -o lowerdir=/lower,upperdir=/ov/upper,workdir=/ov/work /newroot || \
        fail "overlayfs mount failed"
    log "mounted tmpfs overlayfs /newroot"
fi

mkdir -p /newroot/dev /newroot/proc /newroot/sys /newroot/run /newroot/userdata /newroot/overlay /newroot/vendor /newroot/odm /newroot/vendor_dlkm /newroot/odm_dlkm
mount -t devpts -o mode=620,gid=5 devpts /dev/pts 2>/dev/null || true
mount -t tmpfs -o mode=1777 tmpfs /dev/shm 2>/dev/null || true
mkdir -p /dev/binderfs
mount -t binder binder /dev/binderfs 2>/dev/null || true

ln -sf "../../$UD_NAME" /dev/disk/by-label/LRDDATA
ln -sf "../../${{DM_KNAME:-dm-0}}" /dev/disk/by-label/LRDROOT

if [ ! -f /tmpmnt/.lrd-home-init ] && [ -d /newroot/home/lrd ]; then
    chown -R 1000:1000 /newroot/home/lrd 2>/dev/null || true
    touch /tmpmnt/.lrd-home-init 2>/dev/null || true
fi
if [ -f /tmpmnt/authorized_keys ] && [ -d /newroot/home/lrd ]; then
    mkdir -p /newroot/home/lrd/.ssh
    cp /tmpmnt/authorized_keys /newroot/home/lrd/.ssh/authorized_keys
    chown 1000:1000 /newroot/home/lrd/.ssh /newroot/home/lrd/.ssh/authorized_keys
    chmod 0700 /newroot/home/lrd/.ssh
    chmod 0600 /newroot/home/lrd/.ssh/authorized_keys
    log "installed SSH authorized_keys for user lrd"
fi
if [ -f /tmpmnt/.lrd-shadow ] && [ -f /newroot/etc/shadow ]; then
    LRD_PW_HASH="$(tr -d '\\n\\r' < /tmpmnt/.lrd-shadow)"
    if [ -n "$LRD_PW_HASH" ]; then
        awk -F: -v OFS=: -v h="$LRD_PW_HASH" '$1=="lrd"{{$2=h}} {{print}}' /newroot/etc/shadow > /newroot/etc/shadow.tmp && \
            mv /newroot/etc/shadow.tmp /newroot/etc/shadow && \
            chmod 0640 /newroot/etc/shadow && \
            rm -f /tmpmnt/.lrd-shadow && \
            log "applied initial lrd user password hash"
    fi
fi

mkdir -p /newroot/etc/systemd/system.conf.d /newroot/etc/systemd/journald.conf.d /newroot/etc/libredroid
printf '%s\\n' OP5DA6L1 > /newroot/etc/libredroid/profile.override
if [ ! -s /newroot/etc/machine-id ]; then
    printf '0123456789abcdef0123456789abcdef\\n' > /newroot/etc/machine-id
fi
if grep -qE 'LRDROOT|LRDDATA|[[:space:]]/run[[:space:]]' /newroot/etc/fstab 2>/dev/null; then
    cat > /newroot/etc/fstab <<'EOF'
# Configured at runtime by LibreMobile initramfs (dm-verity + persistent overlayfs)
tmpfs           /tmp       tmpfs  defaults,nosuid,nodev         0 0
EOF
fi

cat > /newroot/etc/systemd/system.conf.d/10-lrd-kmsg.conf <<'EOF'
[Manager]
LogLevel=info
LogTarget=journal-or-kmsg
LogColor=no
EOF

cat > /newroot/etc/systemd/journald.conf.d/10-lrd-kmsg.conf <<'EOF'
[Journal]
Storage=volatile
ForwardToKMsg=yes
MaxLevelKMsg=info
RateLimitBurst=0
EOF

mkdir -p /run/systemd/system/multi-user.target.wants /run/systemd/network /run/lrd /run/libredroid
cat > /run/systemd/network/10-usb0.network <<'EOF'
[Match]
Name=usb0

[Network]
Address=10.42.0.2/24
ConfigureWithoutCarrier=yes
EOF
# Mask fstab/VT units incompatible with loop+overlay root and CONFIG_VT=n.
for unit in overlay.mount systemd-remount-fs.service systemd-fsck@.service systemd-fsck-root.service getty@tty1.service systemd-binfmt.service proc-sys-fs-binfmt_misc.automount systemd-firstboot.service; do
    ln -sf /dev/null "/run/systemd/system/$unit"
done

printf '%s\\n' "$SLOT" > /run/lrd/slot
printf '{{"verified":true,"tier":2,"slot":"%s","rootHash":"%s","mapper":"/dev/mapper/%s"}}\\n' \
    "$SLOT" "$RH" "$MAPPER_NAME" > /run/lrd/verity.json
printf '{{"slot":"_%s","root":"%s","overlay":"%s","persistent":"%s","verity":"enforced","verityDevice":"/dev/mapper/%s"}}\\n' \
    "$SLOT" "$IMG" "$OV_DESC" "$PERSISTENT_OV" "$MAPPER_NAME" > /run/lrd/boot.json

cat > /run/lrd/usb-gadget.sh <<'EOF'
#!/bin/sh
set -u
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
mkdir -p /sys/kernel/config
mount -t configfs none /sys/kernel/config 2>/dev/null || true
G=/sys/kernel/config/usb_gadget/g1
if [ -d /sys/kernel/config/usb_gadget ] && [ ! -d "$G" ]; then
    mkdir -p "$G/strings/0x409" "$G/configs/c.1/strings/0x409" "$G/functions/ecm.usb0" "$G/functions/acm.usb0"
    echo 0x1d6b > "$G/idVendor"
    echo 0x0104 > "$G/idProduct"
    echo "WOXKUCMNQKQWUGTG" > "$G/strings/0x409/serialnumber"
    echo "LibreMobile" > "$G/strings/0x409/manufacturer"
    echo "LibreMobile OP5DA6L1" > "$G/strings/0x409/product"
    echo "ECM+ACM" > "$G/configs/c.1/strings/0x409/configuration"
    echo "02:11:22:33:44:55" > "$G/functions/ecm.usb0/dev_addr"
    echo "02:11:22:33:44:56" > "$G/functions/ecm.usb0/host_addr"
    ln -sf "$G/functions/ecm.usb0" "$G/configs/c.1/ecm.usb0"
    ln -sf "$G/functions/acm.usb0" "$G/configs/c.1/acm.usb0"
    UDC="$(ls /sys/class/udc 2>/dev/null | grep -v '^dummy' | head -n 1)"
    [ -n "$UDC" ] && echo "$UDC" > "$G/UDC"
fi
for i in 1 2 3 4 5 6 7 8 9 10; do
    ip link show usb0 >/dev/null 2>&1 && break
    sleep 0.2
done
ip link set usb0 up 2>/dev/null || true
ip addr replace 10.42.0.2/24 dev usb0 2>/dev/null || true
if [ ! -e /dev/ttyGS0 ] && [ -r /sys/class/tty/ttyGS0/dev ]; then
    GS="$(cat /sys/class/tty/ttyGS0/dev 2>/dev/null)"
    [ -n "$GS" ] && mknod -m 660 /dev/ttyGS0 c "${{GS%%:*}}" "${{GS##*:}}" 2>/dev/null || true
fi
touch /run/lrd/udhcpd.leases
if [ ! -f /run/lrd/udhcpd.pid ] || ! kill -0 "$(cat /run/lrd/udhcpd.pid 2>/dev/null)" 2>/dev/null; then
    /run/lrd/busybox udhcpd -S /run/lrd/udhcpd.conf 2>/dev/null || true
fi
echo "[lrd-usb] UDC=$(cat /sys/kernel/config/usb_gadget/g1/UDC 2>/dev/null || echo none) ip=$(ip -4 -o addr show usb0 2>/dev/null || echo none)" >/dev/kmsg
EOF
chmod 0755 /run/lrd/usb-gadget.sh

cat > /run/lrd/boot-probe.sh <<'EOF'
#!/bin/sh
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
OUT=/run/lrd/boot-probe.txt
dmesg > /run/lrd/dmesg.txt 2>&1 || true
journalctl -b --no-pager > /run/lrd/journal.txt 2>&1 || true
{{
    echo "=== LIBREMOBILE OP5DA6L1 BOOT PROBE ==="
    uname -a
    echo "--- /run/lrd/boot.json ---"
    cat /run/lrd/boot.json 2>/dev/null || true
    echo "--- /run/lrd/verity.json ---"
    cat /run/lrd/verity.json 2>/dev/null || true
    echo "--- dmsetup status ---"
    dmsetup status 2>/dev/null || true
    dmsetup table 2>/dev/null || true
    echo "--- udc & usb0 ---"
    ls -la /sys/class/udc 2>/dev/null || true
    ip -br addr 2>/dev/null || true
    echo "--- lsmod ---"
    lsmod 2>/dev/null || true
    echo "--- /proc/mounts ---"
    cat /proc/mounts 2>/dev/null || true
    echo "--- /run/libredroid/profile.env ---"
    cat /run/libredroid/profile.env 2>/dev/null || true
    echo "--- hw-bringup ---"
    cat /run/lrd/hw-bringup.txt 2>/dev/null || true
    echo "--- systemctl status ---"
    systemctl is-system-running 2>&1 || true
    systemctl --no-pager --failed 2>&1 || true
    systemctl --no-pager list-units --state=active --no-legend 2>&1 || true
    echo "=== END BOOT PROBE ==="
}} > "$OUT" 2>&1
while IFS= read -r line; do
    echo "[lrd-probe] $line" >/dev/kmsg
done < "$OUT"
EOF
chmod 0755 /run/lrd/boot-probe.sh

cat > /run/systemd/system/lrd-usb-gadget.service <<'EOF'
[Unit]
Description=LibreMobile USB Gadget (CDC-ECM + CDC-ACM)
DefaultDependencies=no
After=local-fs.target
Before=sysinit.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/run/lrd/usb-gadget.sh

[Install]
WantedBy=sysinit.target
EOF

cat > /run/systemd/system/lrd-boot-probe.service <<'EOF'
[Unit]
Description=LibreMobile Boot Diagnostics Probe
After=sysinit.target lrd-usb-gadget.service lrd-hw-bringup.service lrd-cgroup.service lrd-sshd-keygen.service ssh.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/run/lrd/boot-probe.sh

[Install]
WantedBy=multi-user.target
EOF

cat > /run/lrd/probe-httpd.sh <<'EOF'
#!/bin/sh
set -u
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
(
    for n in 1 2 3 4 5 6 7 8 9 10 11 12; do
        dmesg > /run/lrd/dmesg.txt.tmp 2>&1 || true
        mv /run/lrd/dmesg.txt.tmp /run/lrd/dmesg.txt 2>/dev/null || true
        journalctl -b --no-pager > /run/lrd/journal.txt.tmp 2>&1 || true
        mv /run/lrd/journal.txt.tmp /run/lrd/journal.txt 2>/dev/null || true
        {{
            systemctl is-system-running 2>&1 || true
            echo "--- failed ---"
            systemctl --no-pager --failed 2>&1 || true
            echo "--- jobs ---"
            systemctl --no-pager list-jobs 2>&1 || true
            echo "--- mounts ---"
            cat /proc/mounts 2>/dev/null || true
        }} > /run/lrd/boot-status.txt.tmp 2>&1 || true
        mv /run/lrd/boot-status.txt.tmp /run/lrd/boot-status.txt 2>/dev/null || true
        sleep 3
    done
) &
exec /run/lrd/busybox httpd -f -p 10.42.0.2:8099 -h /run/lrd
EOF
chmod 0755 /run/lrd/probe-httpd.sh

cat > /run/systemd/system/lrd-probe-httpd.service <<'EOF'
[Unit]
Description=LibreMobile Read-Only Boot Probe HTTP Responder
DefaultDependencies=no
After=local-fs.target lrd-usb-gadget.service
Before=sysinit.target

[Service]
Type=simple
ExecStart=/run/lrd/probe-httpd.sh
Restart=on-failure
RestartSec=2

[Install]
WantedBy=sysinit.target
EOF

mkdir -p /run/systemd/system/sysinit.target.wants /run/systemd/system/emergency.target.wants /run/systemd/system/rescue.target.wants
ln -sf /run/systemd/system/lrd-usb-gadget.service /run/systemd/system/sysinit.target.wants/lrd-usb-gadget.service
ln -sf /run/systemd/system/lrd-probe-httpd.service /run/systemd/system/sysinit.target.wants/lrd-probe-httpd.service
ln -sf /run/systemd/system/lrd-usb-gadget.service /run/systemd/system/emergency.target.wants/lrd-usb-gadget.service
ln -sf /run/systemd/system/lrd-probe-httpd.service /run/systemd/system/emergency.target.wants/lrd-probe-httpd.service
ln -sf /run/systemd/system/lrd-usb-gadget.service /run/systemd/system/rescue.target.wants/lrd-usb-gadget.service
ln -sf /run/systemd/system/lrd-probe-httpd.service /run/systemd/system/rescue.target.wants/lrd-probe-httpd.service
ln -sf /run/systemd/system/lrd-boot-probe.service /run/systemd/system/multi-user.target.wants/lrd-boot-probe.service

[ -d /lrd/lib/hwmodules ] && mv /lrd/lib/hwmodules /run/lrd/hwmodules 2>/dev/null || true
[ -L /newroot/sbin/init ] || [ -x /newroot/sbin/init ] || fail "missing /newroot/sbin/init"
[ -x /newroot/lib/systemd/systemd ] || fail "missing /newroot/lib/systemd/systemd"
log "switching root to /newroot/sbin/init"

mount --move /tmpmnt /newroot/userdata
mount --move /dev /newroot/dev
mount --move /proc /newroot/proc
mount --move /sys /newroot/sys
mount --move /run /newroot/run

exec switch_root /newroot /sbin/init
"""


def extract_rootfs_tools(rootfs_img: Path, stage: Path) -> None:
    debugfs = shutil.which("debugfs") or "/sbin/debugfs"
    if not Path(debugfs).exists():
        raise FileNotFoundError(f"debugfs not found at {debugfs}")
    for src_path, dst_rel in ROOTFS_EXTRACT_MAP.items():
        dst = stage / dst_rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(
            [debugfs, "-R", f"dump {src_path} {dst}", str(rootfs_img)],
            check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
        )
        if not dst.exists() or dst.stat().st_size == 0:
            raise RuntimeError(f"Failed to extract {src_path} from {rootfs_img}")
        os.chmod(dst, 0o755)
    ld_link = stage / "lib" / "ld-linux-aarch64.so.1"
    if ld_link.is_symlink() or ld_link.exists():
        ld_link.unlink()
    ld_link.symlink_to("aarch64-linux-gnu/ld-linux-aarch64.so.1")


def clamp_mtimes(path: Path, epoch: int) -> None:
    os.utime(path, (epoch, epoch), follow_symlinks=False)
    for root, dirs, files in os.walk(path):
        for name in dirs + files:
            p = Path(root) / name
            try:
                os.utime(p, (epoch, epoch), follow_symlinks=False)
            except OSError:
                pass


def inspect_vendor_boot(hw_modules_dst: Path | None = None) -> tuple[str, dict[str, list[str]]]:
    """Read vermagic and modules.dep from OP5DA6L1 vendor_boot so kernel and load order match."""
    vboot_img = b.resolve_partition("OP5DA6L1", "vendor_boot", REPO_ROOT)
    vboot_stage = Path("/tmp/lrd-vboot-check")
    if vboot_stage.exists():
        shutil.rmtree(vboot_stage)
    b.unpack_vendor_boot(vboot_img, vboot_stage)
    raw = b.decompress_legacy_lz4((vboot_stage / "vendor_ramdisk.img").read_bytes())
    vroot = vboot_stage / "ramdisk"
    b.unpack_cpio_pure(raw, vroot)

    wdt = (vroot / "lib" / "modules" / "mtk_wdt.ko").read_bytes()
    m = re.search(rb"vermagic=([^\x00\s]+)", wdt)
    if not m:
        raise RuntimeError("Could not extract vermagic from vendor_boot mtk_wdt.ko")
    vermagic = m.group(1).decode()

    deps: dict[str, list[str]] = {}
    dep_file = vroot / "lib" / "modules" / "modules.dep"
    for line in dep_file.read_text().splitlines():
        if ":" not in line:
            continue
        mod, rest = line.split(":", 1)
        deps[Path(mod.strip()).name] = [Path(x.strip()).name for x in rest.split() if x.strip()]

    seen: set[str] = set()
    for mod in MODULES_LOAD_ORDER:
        if not (vroot / "lib" / "modules" / mod).is_file():
            raise RuntimeError(f"Module {mod} missing from {vboot_img}")
        missing = [d for d in deps.get(mod, []) if d not in seen]
        if missing:
            raise RuntimeError(f"Module {mod} precedes dependencies {missing} in MODULES_LOAD_ORDER")
        seen.add(mod)

    if hw_modules_dst is not None:
        hw_modules_dst.mkdir(parents=True, exist_ok=True)
        hw_order: list[str] = []
        hw_seen = set(MODULES_LOAD_ORDER)

        def add_hw(mod_name: str) -> None:
            if mod_name in hw_seen:
                return
            for dep in reversed(deps.get(mod_name, [])):
                add_hw(dep)
            if mod_name not in hw_seen:
                src_ko = vroot / "lib" / "modules" / mod_name
                if src_ko.is_file():
                    shutil.copy2(src_ko, hw_modules_dst / mod_name)
                    hw_seen.add(mod_name)
                    hw_order.append(mod_name)

        for target_mod in HW_MODULE_TARGETS:
            add_hw(target_mod)
        (hw_modules_dst / "load.order").write_text("\n".join(hw_order) + ("\n" if hw_order else ""))

    shutil.rmtree(vboot_stage)
    return vermagic, deps


def kernel_release(kernel_path: Path) -> str:
    data = kernel_path.read_bytes()
    if data[:2] == b"\x1f\x8b":
        data = gzip.decompress(data)
    m = re.search(rb"Linux version (\d+\.\d+\.\d+[^\x00\s]*)", data)
    return m.group(1).decode() if m else ""


def resolve_matching_stock_boot(vermagic: str, stock_dir: Path) -> None:
    """Select the local stock boot image whose kernel matches vendor_boot vermagic."""
    candidates: list[Path] = []
    for p in (REPO_ROOT / "out-pad-go" / "stock_boot_b.img",):
        if p.is_file():
            candidates.append(p)
    try:
        candidates.append(b.resolve_partition("OP5DA6L1", "boot", REPO_ROOT))
    except Exception:
        pass
    seen: set[Path] = set()
    for cand in candidates:
        rcand = cand.resolve()
        if rcand in seen:
            continue
        seen.add(rcand)
        if stock_dir.exists():
            shutil.rmtree(stock_dir)
        b.unpack_boot(rcand, stock_dir)
        kver = kernel_release(stock_dir / "kernel")
        if kver == vermagic:
            print(f"✔ Matched kernel {kver} from {rcand} to vendor_boot vermagic")
            return
        print(f"  Skipping {rcand} (kernel {kver} != vendor_boot {vermagic})")
    raise RuntimeError(f"No stock boot image matches vendor_boot vermagic {vermagic}")


def main() -> int:
    if len(sys.argv) < 2 or len(sys.argv) > 3:
        print("Usage: build-op5-initramfs.py <output.img> [release_dir]", file=sys.stderr)
        return 2
    out_img = Path(sys.argv[1])
    release_dir = Path(sys.argv[2]) if len(sys.argv) == 3 else (REPO_ROOT / "dist-release")
    rootfs_img = release_dir / "libremobile-arm64-generic.img"
    if not rootfs_img.is_file():
        print(f"Missing release rootfs image: {rootfs_img}", file=sys.stderr)
        return 2

    stage = Path("/tmp/lrd-mini-initramfs")
    if stage.exists():
        shutil.rmtree(stage)
    vermagic, _ = inspect_vendor_boot(stage / "lrd" / "lib" / "hwmodules")
    stock_dir = Path("/tmp/lrd-stockgen")
    resolve_matching_stock_boot(vermagic, stock_dir)

    (stage / "lrd" / "bin").mkdir(parents=True)
    (stage / "lrd" / "sbin").mkdir(parents=True)
    (stage / "lrd" / "etc" / "verity").mkdir(parents=True)
    (stage / "lrd" / "etc" / "keys").mkdir(parents=True)
    for d in ("proc", "sys", "dev", "run", "tmpmnt", "lower", "ov", "newroot"):
        (stage / d).mkdir()

    (stage / "init").write_text(build_init_script())
    os.chmod(stage / "init", 0o755)

    busybox_dst = stage / "lrd" / "bin" / "busybox"
    shutil.copy2(REPO_ROOT / "scripts" / "base" / "arm64-busybox", busybox_dst)
    os.chmod(busybox_dst, 0o755)
    for applet in APPLETS:
        target = stage / "lrd" / "bin" / applet
        if not target.exists():
            target.symlink_to("busybox")

    extract_rootfs_tools(rootfs_img, stage)

    for fname in ("lrd-verity_a.json", "lrd-verity_b.json", "verity-table.json"):
        src = release_dir / fname
        if not src.is_file():
            src = release_dir / "verity" / fname
        if not src.is_file():
            raise FileNotFoundError(f"Missing {fname} in {release_dir}")
        shutil.copy2(src, stage / "lrd" / "etc" / "verity" / fname)
    shutil.copy2(REPO_ROOT / "keys" / "verity.pub.pem", stage / "lrd" / "etc" / "keys" / "verity.pub.pem")

    clamp_mtimes(stage, SOURCE_DATE_EPOCH)

    # Deterministic newc cpio.
    file_list = ["."]
    for root, dirs, files in os.walk(stage):
        rel = os.path.relpath(root, stage)
        rel = "" if rel == "." else rel
        for d in sorted(dirs):
            file_list.append(os.path.join(rel, d) if rel else d)
        for f in sorted(files):
            file_list.append(os.path.join(rel, f) if rel else f)
    file_list = sorted(set(file_list), key=lambda p: (p != ".", p))
    proc = subprocess.run(
        ["cpio", "-o", "-H", "newc", "-R", "0:0", "--reproducible"],
        input="\n".join(file_list).encode(), cwd=stage, capture_output=True,
    )
    if proc.returncode != 0:
        print(proc.stderr.decode(), file=sys.stderr)
        return 1

    ramdisk = b.compress_legacy_lz4(proc.stdout)

    boot_stage = Path("/tmp/lrd-mini-boot")
    if boot_stage.exists():
        shutil.rmtree(boot_stage)
    boot_stage.mkdir()
    shutil.copy2(stock_dir / "kernel", boot_stage / "kernel")
    (boot_stage / "ramdisk.img").write_bytes(ramdisk)
    info = json.loads((stock_dir / "boot_info.json").read_text())
    info["ramdisk_size"] = len(ramdisk)
    info["signature_size"] = 0
    (boot_stage / "boot_info.json").write_text(json.dumps(info, indent=2))

    repack_boot(boot_stage, out_img, target_size=67108864)
    b.add_avb_hash_footer(out_img, "boot")
    print(f"✔ Built {out_img} ({out_img.stat().st_size} bytes, ramdisk {len(ramdisk)} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
