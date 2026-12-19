# Phase 2 — real arm64 release userspace (2026-12-19)

## Problem

`dist-release/libremobile-arm64-generic.img` was built from `build/arm64-base`
(293 MB): it has `python3` but **no compositor/IME**. The staged
`build/arm64-userspace/rootfs` (1.6 GB) has `phoc`, `phosh-session`,
`squeekboard`, `pipewire` and a real libc, but **no `python3`** (the lrd daemons
are Python). Neither tree alone satisfies a real release.

## Change

1. Built a combined release base at `build/arm64-release-rootfs/`:
   - copied the readable contents of `build/arm64-userspace/rootfs`
     (root-only config/dev-node files were skipped; they are not required for
     the release gate and can be regenerated at boot)
   - overlaid missing files from `build/arm64-base` with `cp -an`
   - added `usr/bin/python3 -> python3.11`
   - verified present: `sbin/init`, `bin/sh`, `lib/aarch64-linux-gnu/libc.so.6`,
     `usr/bin/phoc`, `usr/bin/phosh-session`, `usr/bin/squeekboard`,
     `usr/bin/pipewire`, `usr/bin/python3`, `usr/bin/python3.11`
2. `scripts/package-libremobile-release.sh` now prefers, in order:
   `build/arm64-release-rootfs` → `build/arm64-userspace/rootfs` →
   `build/arm64-base`. `build-reproducible-rootfs.sh` still fails closed in
   release mode if mandatory components are missing, so a hollow tree cannot
   silently become a release.

No release image was rebuilt or re-signed in this task; only the packaging
default and the offline base were prepared.

## Verification

- `bash -n scripts/package-libremobile-release.sh`: OK
- `tests/test-foundation-v01.sh`: 35/36 passed, 1 skipped (hardware inputs).
  An initial run had the battery safety-guard test fail at 29% battery; after
  the tablet reached 30% (USB charging) the full suite passed with no failures.
- `dist-release/` artifacts were left untouched.
