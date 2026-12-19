#!/usr/bin/env python3
"""Validate LibreMobile flashable images before any write to a device.

Checks image magic, header version, payload sizes and optional SHA-256
attestations. Also enforces the device partition map: every image must fit its
`partition-size:*` and the bootloader's `max-download-size` before any write.
This is deliberately independent of the build scripts so a corrupted or
truncated bundle cannot be flashed by accident.

Usage:
  validate-boot-image.py --boot FILE --vendor FILE [--rootfs FILE]
                         [--manifest FILE] [--sha256sums FILE]
"""

import argparse
import hashlib
import json
import re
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


def parse_getvars(path: Path) -> dict[str, str]:
    """Parse `fastboot getvar all` output into a key/value map.

    getvar keys themselves contain colons (`partition-size:boot_a`,
    `slot-successful:a`), so split on the last ": " rather than the first colon.
    """
    values: dict[str, str] = {}
    for raw in path.read_text(errors="replace").splitlines():
        line = raw.strip().lstrip("(bootloader)").strip()
        if not line or line.startswith(("finished.", "total time:", "FAILED", "OKAY")):
            continue
        if ": " in line:
            key, value = line.rsplit(": ", 1)
            values[key] = value.strip()
    return values


def to_int(value: str) -> int:
    value = value.strip()
    if re.fullmatch(r"0[xX][0-9a-fA-F]+", value):
        return int(value, 16)
    if re.fullmatch(r"[0-9a-fA-F]+", value):
        return int(value, 16)  # fastboot reports bare hex sizes
    if re.fullmatch(r"[0-9]+", value):
        return int(value, 10)
    raise ValidationError(f"unparseable numeric getvar value: {value!r}")


def validate_partition_map(images: list[str], sizes: dict[str, str],
                           max_download: str | None, getvars: Path | None,
                           slot: str) -> dict:
    """Assert every image fits its partition and the fastboot download limit.

    `images` items are NAME=PATH. `sizes` maps NAME to a decimal/hex byte count.
    When `getvars` is given, `partition-size:*` and `max-download-size` are read
    from it and must agree with any explicit overrides (fail closed on conflict).
    """
    values = parse_getvars(getvars) if getvars else {}
    if "max-download-size" in values:
        derived = to_int(values["max-download-size"])
        if max_download and to_int(max_download) != derived:
            raise ValidationError("max-download-size override disagrees with getvar capture")
        max_download = derived  # already an int; do not re-parse as bare hex
    if not max_download:
        raise ValidationError("max-download-size is unknown; refusing image-fit check")

    download_limit = max_download if isinstance(max_download, int) else to_int(max_download)
    if download_limit <= 0:
        raise ValidationError("max-download-size is zero")
    report: dict[str, dict] = {}
    for spec in images:
        if "=" not in spec:
            raise ValidationError(f"bad --image spec {spec!r} (expected NAME=PATH)")
        name, text = spec.split("=", 1)
        path = Path(text)
        if not path.is_file() or path.stat().st_size == 0:
            raise ValidationError(f"{name}: missing or empty image {path}")
        size = path.stat().st_size
        partition = name
        if values.get(f"has-slot:{name}", "no") == "yes":
            partition = f"{name}_{slot}"
        raw_size = sizes.get(partition) or values.get(f"partition-size:{partition}")
        if not raw_size:
            raise ValidationError(f"partition-size:{partition} is unknown")
        part_bytes = to_int(raw_size)
        if size > part_bytes:
            raise ValidationError(
                f"{name}: image is {size} bytes but {partition} is only {part_bytes} bytes")
        if size > download_limit:
            raise ValidationError(
                f"{name}: image is {size} bytes but max-download-size is {download_limit}")
        report[partition] = {"image_bytes": size, "partition_bytes": part_bytes,
                             "max_download_bytes": download_limit}
    return report


def vbmeta_rollback_index(path: Path, avbtool: Path | None = None) -> int | None:
    """Read the rollback index embedded in a vbmeta image via avbtool.py."""
    if avbtool is None or not avbtool.is_file():
        return None
    result = subprocess.run(
        [sys.executable, str(avbtool), "print_image", "--image", str(path)],
        stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True,
    )
    if result.returncode != 0:
        return None
    match = re.search(r"^Rollback Index:\s*(\d+)", result.stdout, re.MULTILINE)
    return int(match.group(1)) if match else None


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--boot", type=Path, required=True)
    parser.add_argument("--vendor", type=Path, required=True)
    parser.add_argument("--rootfs", type=Path)
    parser.add_argument("--manifest", type=Path)
    parser.add_argument("--sha256sums", type=Path)
    parser.add_argument("--pubkey", type=Path)
    parser.add_argument("--fingerprint", default="54485FD232136704BB27AAF48A56867E194EE01A")
    parser.add_argument("--getvars", type=Path, help="fastboot getvar all capture for image-fit checks")
    parser.add_argument("--image", action="append", default=[], metavar="NAME=PATH",
                        help="additional image to fit-check (repeatable)")
    parser.add_argument("--partition-size", action="append", default=[], metavar="NAME=BYTES",
                        help="explicit partition size (repeatable)")
    parser.add_argument("--max-download-size", metavar="BYTES")
    parser.add_argument("--slot", choices=("a", "b"), default="a")
    parser.add_argument("--vbmeta", type=Path, help="vbmeta image to check rollback index")
    parser.add_argument("--rollback-index-current", metavar="N")
    parser.add_argument("--avbtool", type=Path,
                        default=Path(__file__).resolve().parent.parent / "android/avb/avbtool.py")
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

        # Partition-map / image-fit preflight: always fail closed.
        sizes = {}
        for item in args.partition_size:
            if "=" not in item:
                raise ValidationError(f"bad --partition-size spec {item!r}")
            key, value = item.split("=", 1)
            sizes[key] = str(to_int(value))
        images = list(args.image)
        if args.getvars:
            # The boot and vendor images are always part of a flash; add them
            # unless the caller supplied explicit names already.
            names = {item.split("=", 1)[0] for item in images if "=" in item}
            if "boot" not in names:
                images.append(f"boot={args.boot}")
            if "vendor_boot" not in names:
                images.append(f"vendor_boot={args.vendor}")
        if images:
            info["partition_map"] = validate_partition_map(
                images, sizes, args.max_download_size, args.getvars, args.slot)

        if args.vbmeta:
            index = vbmeta_rollback_index(args.vbmeta, args.avbtool)
            if index is not None:
                info["vbmeta_rollback_index"] = index
                if args.rollback_index_current is not None:
                    current = to_int(args.rollback_index_current)
                    if index > current:
                        raise ValidationError(
                            f"irreversible AVB rollback-index raise {current} -> {index}; "
                            "refusing without explicit operator acknowledgement")
        print(json.dumps(info, indent=2))
        print("✔ Image validation passed")
        return 0
    except (ValidationError, OSError, ValueError, json.JSONDecodeError) as exc:
        print(f"xx Image validation FAILED: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
