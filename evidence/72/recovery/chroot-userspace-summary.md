# LibreMobile arm64 userspace executed on the tablet — 2026-12-20

## What was done

With root on slot B, `dist-release/libremobile-arm64-generic.img` (2 GB ext4,
SHA-256 `6cbec7b400f2a901093cb922efc89ff79ef276ab5bc5acd1f0179a5d48d1ec9a`)
was pushed to `/sdcard/libremobile-rootfs.img`, attached read-only via a loop
device and mounted at `/data/local/tmp/lrdmnt`. No partition was written.

Kernel on the device: `Linux localhost 5.10.246-android12-9-o-g91bb76791cb7
aarch64` (stock 3101 kernel).

## Result — binaries actually run on target hardware

| Binary | Result |
|---|---|
| `/usr/bin/python3` | **Python 3.11.2** |
| `/usr/bin/phoc` | **Phoc 0.24.0 - Phone compositor** |
| `/usr/bin/squeekboard` | Executes (no `--version` option; warned and exited) |
| `/usr/bin/pipewire` | **Compiled with libpipewire 0.3.65**, runs after `/proc` bind |
| `/lib/systemd/systemd` | **systemd 252** |

Raw output: `chroot-userspace-20261220T091940Z/chroot-test.txt`.

This is the first evidence that the shipped arm64 userspace is real and
executes against the tablet kernel. It is **not** a booted OS: it is a chroot
test under stock Android with a read-only loop mount. It does not prove GUI,
GPU/HWC, input, modem, camera or audio operation.

## Caveats

- A nested-quoting error prevented the Python `sys.platform` check; Python's
  version check succeeded.
- `pipewire` initially warned it could not read cpuinfo because `/proc` was not
  mounted in the chroot; after bind-mounting `/proc` it reported normally.
- SELinux was temporarily set permissive to allow loop attachment; it should
  be restored to enforcing (or simply reboot) after cleanup.

## Cleanup

Unmount `/proc`, `/sys`, `/dev`, the rootfs loop mount; detach the loop device;
remove `/sdcard/libremobile-rootfs.img`.
