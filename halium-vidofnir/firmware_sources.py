#!/usr/bin/env python3
"""Resolve device-specific stock firmware images that are intentionally kept outside git.

Proprietary vendor firmware must never be committed or distributed (see
docs/GOVERNANCE.md). Build, test and recovery tools instead locate the images
from a device owner's local stock backup using this module.

Resolution order for each partition:
  1. LRD_STOCK_FIRMWARE_<CODENAME> / LRD_STOCK_FIRMWARE (colon separated dirs)
  2. Known stock_firmware/ extraction directories
  3. Known local backup directories (out-pad-go, halium-vidofnir/partitions)

Usage:
  firmware_sources.py <device> [--part NAME] [--json] [--view DIR] [--check]
"""

import argparse
import json
import os
import sys
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent

PARTITIONS = (
    "boot",
    "vendor_boot",
    "dtbo",
    "vbmeta",
    "vbmeta_system",
    "vbmeta_vendor",
)

DEVICES = {
    "vidofnir": {
        "model": "Volla Phone X23",
        "aliases": ("X23", "volla_x23", "volla-phone-x23"),
        "dirs": (
            "stock_firmware/Volla_Phone_X23_MT6789/Firmware/IMAGES",
            "halium-vidofnir/partitions",
        ),
        "files": {part: (part + ".img",) for part in PARTITIONS},
    },
    "OP5DA6L1": {
        "model": "OnePlus Pad Go",
        "aliases": ("OPD2304", "ossi", "oneplus_pad_go"),
        "dirs": (
            "stock_firmware/OnePlus_Pad_Go_OPD2304_MT6789_EX_11_A.30_231025_MXML/Firmware/IMAGES",
            "out-pad-go",
        ),
        "files": {
            "boot": ("boot.img", "stock_boot.img"),
            "vendor_boot": ("vendor_boot.img", "vendor_boot_a.img"),
            "dtbo": ("dtbo.img", "dtbo_a.img"),
            "vbmeta": ("vbmeta.img", "vbmeta_a.img"),
            "vbmeta_system": ("vbmeta_system.img", "vbmeta_system_a.img"),
            "vbmeta_vendor": ("vbmeta_vendor.img", "vbmeta_vendor_a.img"),
        },
    },
}


class FirmwareNotFound(FileNotFoundError):
    """Raised when a required stock partition image cannot be located locally."""


def canonical_device(device: str) -> str:
    name = device.strip()
    for canonical, spec in DEVICES.items():
        if name == canonical or name in spec["aliases"]:
            return canonical
    raise FirmwareNotFound(
        f"Unknown device '{device}'. Supported: {', '.join(DEVICES)}"
    )


def _env_dirs(device: str) -> list[Path]:
    keys = (f"LRD_STOCK_FIRMWARE_{device.upper()}", "LRD_STOCK_FIRMWARE")
    dirs = []
    for key in keys:
        for entry in os.environ.get(key, "").split(":"):
            if entry:
                dirs.append(Path(entry).expanduser())
    return dirs


def search_dirs(device: str, repo_root: Path | None = None) -> list[Path]:
    root = Path(repo_root or REPO_ROOT)
    spec = DEVICES[device]
    candidates = _env_dirs(device) + [root / rel for rel in spec["dirs"]]
    seen = set()
    unique = []
    for path in candidates:
        resolved = path.resolve()
        if resolved not in seen:
            seen.add(resolved)
            unique.append(path)
    return unique


def resolve_partition(device: str, part: str, repo_root: Path | None = None) -> Path:
    canonical = canonical_device(device)
    if part not in PARTITIONS:
        raise FirmwareNotFound(
            f"Unknown partition '{part}'. Supported: {', '.join(PARTITIONS)}"
        )
    spec = DEVICES[canonical]
    searched = []
    for directory in search_dirs(canonical, repo_root):
        for filename in spec["files"][part]:
            candidate = directory / filename
            searched.append(str(candidate))
            if candidate.is_file():
                return candidate.resolve()
    raise FirmwareNotFound(
        f"No local {part}.img for {canonical} ({spec['model']}).\n"
        "  Searched:\n    " + "\n    ".join(searched) + "\n"
        "  Provide a stock backup via LRD_STOCK_FIRMWARE_<CODENAME> or place it in\n"
        "  one of the directories above. Vendor firmware is never committed to git."
    )


def resolve_all(device: str, repo_root: Path | None = None) -> dict[str, Path]:
    return {
        part: resolve_partition(device, part, repo_root) for part in PARTITIONS
    }


def materialize_view(device: str, view_dir: Path, repo_root: Path | None = None) -> Path:
    """Expose resolved images under canonical <partition>.img names via symlinks."""
    view_dir = Path(view_dir)
    resolved = resolve_all(device, repo_root)
    view_dir.mkdir(parents=True, exist_ok=True)
    for part, source in resolved.items():
        link = view_dir / f"{part}.img"
        if link.is_symlink() or link.exists():
            link.unlink()
        link.symlink_to(source)
    return view_dir


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Resolve local stock firmware for LibreMobile bare-metal builds"
    )
    parser.add_argument("device", help="Device codename or alias")
    parser.add_argument("--part", choices=PARTITIONS, help="Resolve one partition only")
    parser.add_argument("--json", action="store_true", help="Emit JSON mapping")
    parser.add_argument("--view", metavar="DIR", help="Create canonical symlink view")
    parser.add_argument("--check", action="store_true", help="Verify all partitions")
    args = parser.parse_args()

    try:
        device = canonical_device(args.device)
        if args.view:
            print(materialize_view(device, Path(args.view)))
            return 0
        if args.part:
            print(resolve_partition(device, args.part))
            return 0
        mapping = resolve_all(device)
        if args.json:
            print(json.dumps({"device": device, "partitions": {k: str(v) for k, v in mapping.items()}}, indent=2))
            return 0
        for part, path in mapping.items():
            print(f"{part}: {path} ({path.stat().st_size} bytes)")
        if args.check:
            print(f"✔ All {len(mapping)} stock partitions resolved for {device}")
        return 0
    except FirmwareNotFound as exc:
        print(f"xx {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
