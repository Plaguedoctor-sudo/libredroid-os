#!/usr/bin/env python3
"""Validate LibreMobile flashable images before any write to a device.

Checks image magic, header version, payload sizes and optional SHA-256
attestations. This is deliberately independent of the build scripts so a
corrupted or truncated bundle cannot be flashed by accident.

Usage:
  validate-boot-image.py --boot FILE --vendor FILE [--rootfs FILE]
                         [--manifest FILE] [--sha256sums FILE]
"""

import argparse
import hashlib
import json
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

BOOT_MAGIC = b"ANDROID!"
VENDOR_MAGIC = b"VNDRBOOT"
EXT4_MAGIC = 0xEF53


class ValidationError(Exception):
    pass


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def validate_boot(path: Path) -> dict:
    with path.open("rb") as handle:
        header = handle.read(4096)
    if header[:8] != BOOT_MAGIC:
        raise ValidationError(f"{path}: missing ANDROID! magic")
    kernel_size, ramdisk_size = struct.unpack_from("<II", header, 8)
    header_size = struct.unpack_from("<I", header, 20)[0]
    header_version = struct.unpack_from("<I", header, 40)[0]
    if header_version not in (3, 4):
        raise ValidationError(f"{path}: unsupported boot header version {header_version}")
    if not (256 <= header_size <= 4096):
        raise ValidationError(f"{path}: implausible header_size {header_size}")
    if kernel_size == 0 or ramdisk_size == 0:
        raise ValidationError(f"{path}: empty kernel or ramdisk")
    payload = 4096 + ((kernel_size + 4095) // 4096) * 4096 + ((ramdisk_size + 4095) // 4096) * 4096
    if path.stat().st_size < payload:
        raise ValidationError(f"{path}: truncated payload (need >= {payload}, have {path.stat().st_size})")
    return {
        "header_version": header_version,
        "header_size": header_size,
        "kernel_size": kernel_size,
        "ramdisk_size": ramdisk_size,
        "sha256": sha256(path),
    }


def validate_vendor_boot(path: Path) -> dict:
    with path.open("rb") as handle:
        header = handle.read(4096)
    if header[:8] != VENDOR_MAGIC:
        raise ValidationError(f"{path}: missing VNDRBOOT magic")
    header_version, page_size = struct.unpack_from("<II", header, 8)
    vendor_ramdisk_size = struct.unpack_from("<I", header, 24)[0]
    dtb_size = struct.unpack_from("<I", header, 2100)[0]
    if header_version not in (3, 4):
        raise ValidationError(f"{path}: unsupported vendor header version {header_version}")
    if page_size not in (2048, 4096, 8192, 16384):
        raise ValidationError(f"{path}: implausible page size {page_size}")
    if vendor_ramdisk_size == 0 or dtb_size == 0:
        raise ValidationError(f"{path}: empty vendor ramdisk or DTB")
    need = page_size + ((vendor_ramdisk_size + page_size - 1) // page_size) * page_size + ((dtb_size + page_size - 1) // page_size) * page_size
    if path.stat().st_size < need:
        raise ValidationError(f"{path}: truncated vendor payload")
    return {
        "header_version": header_version,
        "page_size": page_size,
        "vendor_ramdisk_size": vendor_ramdisk_size,
        "dtb_size": dtb_size,
        "sha256": sha256(path),
    }


def validate_rootfs(path: Path) -> dict:
    with path.open("rb") as handle:
        handle.seek(1080)
        magic = struct.unpack("<H", handle.read(2))[0]
    if magic != EXT4_MAGIC:
        raise ValidationError(f"{path}: missing ext4 superblock magic")
    return {"sha256": sha256(path), "size": path.stat().st_size}


def check_attestations(info: dict, boot: Path, vendor: Path, manifest: Path | None, sums: Path | None):
    if manifest:
        data = json.loads(manifest.read_text())
        artifacts = data.get("artifacts", data)
        expected_boot = artifacts.get("boot_sha256")
        expected_vendor = artifacts.get("vendor_boot_sha256")
        if expected_boot and expected_boot != info["boot"]["sha256"]:
            raise ValidationError(f"boot SHA-256 mismatch with {manifest}")
        if expected_vendor and expected_vendor != info["vendor"]["sha256"]:
            raise ValidationError(f"vendor_boot SHA-256 mismatch with {manifest}")
    if sums:
        expected = {}
        for line in sums.read_text().splitlines():
            parts = line.split(None, 1)
            if len(parts) == 2:
                expected[Path(parts[1]).name] = parts[0]
        for label, path in (("boot", boot), ("vendor", vendor)):
            name = path.name
            if name in expected and expected[name] != info[label]["sha256"]:
                raise ValidationError(f"{name}: SHA-256 mismatch with {sums}")


def check_signatures(paths: list[Path], pubkey: Path, fingerprint: str):
    """Verify detached GPG signatures against a pinned public key."""
    result = subprocess.run(
        ["gpg", "--show-keys", "--with-colons", str(pubkey)],
        stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True,
    )
    actual = next(
        (line.split(":")[9] for line in result.stdout.splitlines()
         if line.startswith("fpr:")), ""
    )
    if actual != fingerprint.upper():
        raise ValidationError(f"public key fingerprint {actual} != pinned {fingerprint}")

    with tempfile.TemporaryDirectory() as tmp:
        keyring = Path(tmp) / "release.gpg"
        with keyring.open("wb") as handle:
            subprocess.run(["gpg", "--dearmor"], stdin=pubkey.open("rb"),
                           stdout=handle, check=True)
        for path in paths:
            sig = Path(str(path) + ".sig")
            if not sig.is_file():
                raise ValidationError(f"missing detached signature: {sig}")
            if not sig.read_bytes().endswith(b"-----END PGP SIGNATURE-----\n"):
                raise ValidationError(f"malformed armored signature: {sig}")
            result = subprocess.run(
                ["gpg", "--no-default-keyring", "--keyring", str(keyring),
                 "--verify", str(sig), str(path)],
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            )
            if result.returncode != 0:
                raise ValidationError(f"signature verification failed: {path.name}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--boot", type=Path, required=True)
    parser.add_argument("--vendor", type=Path, required=True)
    parser.add_argument("--rootfs", type=Path)
    parser.add_argument("--manifest", type=Path)
    parser.add_argument("--sha256sums", type=Path)
    parser.add_argument("--pubkey", type=Path)
    parser.add_argument("--fingerprint", default="53D33279DD306001CA3C4F0B58ED0D89A92ABAB3")
    args = parser.parse_args()

    try:
        info = {
            "boot": validate_boot(args.boot),
            "vendor": validate_vendor_boot(args.vendor),
        }
        if args.rootfs:
            info["rootfs"] = validate_rootfs(args.rootfs)
        check_attestations(info, args.boot, args.vendor, args.manifest, args.sha256sums)
        if args.pubkey:
            signed = [args.boot, args.vendor]
            if args.rootfs:
                signed.append(args.rootfs)
            check_signatures(signed, args.pubkey, args.fingerprint)
            info["signatures"] = "verified"
        print(json.dumps(info, indent=2))
        print("✔ Image validation passed")
        return 0
    except (ValidationError, OSError, ValueError, json.JSONDecodeError) as exc:
        print(f"xx Image validation FAILED: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
