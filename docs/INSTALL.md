# LibreMobile OS — Installation & Flashing Guide

> [!WARNING]
> Read [`WHAT_THIS_IS.md`](WHAT_THIS_IS.md) first. **No device has been booted on
> metal in this repository.** `vidofnir` is SUSPENDED (incomplete firmware
> backup); `OP5DA6L1` is buildable but unverified. A successful `fastboot flash`
> means "images written", not "OS working". Do not install on a daily-driver
> device. See `docs/STATUS.md` and `BARE_METAL_READINESS_PLAN.md`.

**Release Version:** 1.0-RC  
**Supported Platforms:** Volla Phone X23 (`vidofnir`, **SUSPENDED**), OnePlus Pad Go (`OP5DA6L1`, **buildable; boot pending**)

---

## 1. Prerequisites

Before flashing LibreMobile OS, ensure your host computer has the necessary fastboot and USB tools installed:

```bash
# Debian / Ubuntu / Linux Mint
sudo apt install android-tools-fastboot android-tools-adb xz-utils

# Fedora
sudo dnf install android-tools xz

# Arch Linux
sudo pacman -S android-tools xz
```

### OEM Bootloader Unlock
1. On your device running stock Android, navigate to:
   **Settings → About Phone → Tap 'Build Number' 7 times** to unlock Developer Options.
2. Go to **Settings → System → Developer Options**:
   - Enable **OEM Unlocking**.
   - Enable **USB Debugging**.
3. Connect the device via USB to your host computer.
4. Reboot into Fastboot mode:
   ```bash
   adb reboot bootloader
   ```
5. Confirm fastboot communication:
   ```bash
   fastboot devices
   ```
6. Unlock the bootloader:
   ```bash
   fastboot flashing unlock
   # Confirm on device screen using Volume Up + Power
   ```

---

## 2. Flashing LibreMobile OS

### On-Device Firmware Prerequisites

LibreMobile replaces only the generic boot components. The device's stock
`vendor` partition (camera HAL, display panel DTB, modem RIL, Widevine keybox)
stays untouched. To build or flash a device image you need a local stock backup:

```bash
# Show every partition image the build needs and where it was found
python3 halium-vidofnir/firmware_sources.py OP5DA6L1 --check

# Or point the tools at your own backup directory (<partition>.img names)
export LRD_STOCK_FIRMWARE=/path/to/stock/firmware/images
```

Proprietary firmware is intentionally gitignored (`*.img`, `stock_firmware/`,
`out-pad-go/`); it is never shipped in a release archive. Missing firmware is
reported as an explicit error or test `SKIP`, never as a successful build.

### Building a Flashable Release

A complete userspace needs a real ARM64 Debian base. The builder refuses to
emit a hollow image; without one it falls back to an explicit minimal static
busybox shell (the Python `lrd-*` daemons are staged but cannot run there).

```bash
# One-time: install mmdebstrap and prepare a pinned arm64 base
sudo apt install mmdebstrap
mmdebstrap --mode=chrootless --arch=arm64 --variant=extract \
  --keyring /usr/share/keyrings/debian-archive-bookworm-automatic.gpg \
  --include=dash,bash,python3-minimal,systemd,systemd-sysv,udev,dbus,nftables,unbound,wireguard-tools,iproute2 \
  bookworm /path/to/arm64-base http://snapshot.debian.org/archive/debian/20231201T000000Z/

# Build with that real base
LRD_BASE_ROOTFS=/path/to/arm64-base ./scripts/package-libremobile-release.sh
```

```bash
# Produces dist-release/libremobile-1.0-rc-<device>.tar.xz with boot.img,
# vendor_boot.img, rootfs.img, dm-verity table, profile, flash.sh and
# validate-boot-image.py
LRD_BASE_ROOTFS=/path/to/arm64-base ./scripts/package-libremobile-release.sh

# Verify deterministic rebuilds and the whole foundation suite
bash tests/test-foundation-v01.sh
```

Every flash is preceded by `validate-boot-image.py`, which checks image magic,
header fields, payload sizes and SHA-256 hashes. It fails closed on a real
flash; in dry-run mode a failure is only a warning.

### Writing the rootfs (required)

The Halium initramfs mounts userdata and switch_roots into
`/tmpmnt/root-<slot>.img`. `flash.sh` therefore builds a userdata image that
contains that file. Installing it **erases all user data** and requires an
explicit flag:

```bash
./flash.sh --dry-run --device OP5DA6L1 --slot b --force --wipe-userdata
# On real hardware (will prompt for "WIPE"):
./flash.sh --device OP5DA6L1 --slot b --wipe-userdata
```

Without `--wipe-userdata`, only boot/vendor_boot are written and the device
will not have a LibreMobile rootfs. A/B images distributed by this repository
are not interchangeable with symlinked slot backups; the flasher rejects
symlinked slot images because they make the failsafe fake.

### Automated Factory Flashing
Extract the release bundle for your target device and run the universal installer:

```bash
# For Volla Phone X23
tar -xf libremobile-1.0-rc-vidofnir.tar.xz
cd vidofnir
./flash.sh

# For OnePlus Pad Go
tar -xf libremobile-1.0-rc-OP5DA6L1.tar.xz
cd OP5DA6L1
./flash.sh
```

### Dry-Run Pre-Flight Check
To simulate the flashing process without modifying any device partitions:

```bash
./flash.sh --dry-run
```

### Manual Fastboot Flashing Steps
If you prefer flashing partition by partition:

```bash
# Determine active slot (usually 'a' or 'b')
fastboot getvar current-slot

# Flash Halium kernel and initramfs to active slot (e.g., slot a)
fastboot flash boot_a boot.img

# Flash vendor boot partition (contains display panel DTB and kernel drivers)
fastboot flash vendor_boot_a vendor_boot.img

# Set slot active and reboot
fastboot set_active a
fastboot reboot
```

---

## 3. Emergency MTK BROM Unbrick Recovery

If an interrupted flash causes the device not to boot into fastboot, recovery is guaranteed via the MediaTek BROM safety harness:

1. Power off device completely.
2. Run the recovery tool:
   ```bash
   ./scripts/mtk-brom-recovery.sh restore-stock OP5DA6L1
   ```
3. Hold **Volume Up + Volume Down** simultaneously and plug in the USB cable.
4. `mtkclient` must be installed; the harness refuses real writes without it.
5. Restore targets one slot at a time (`--slot a|b`); the other slot is untouched.

Acceptance and sign-off rules for every build are defined in [ACCEPTANCE.md](ACCEPTANCE.md): no signature means no flash, and no hardware log means no "supported" claim.

### Known hardware-only gaps

No device in this repository has been booted on metal as part of these tests.
There is no serial/dmesg capture proving a successful boot. The minimal
userspace built without `mmdebstrap` is a static busybox shell: the Python
`lrd-*` daemons are staged but cannot run in that base. Play Integrity,
Widevine L1, VoLTE and Camera2 levels are **not** verified by any installer;
they require real on-device attestation/DRM sessions and vendor-signed blobs
that this project intentionally does not redistribute. Treat a successful
`fastboot flash` as "images written", not "OS working".
