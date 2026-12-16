#!/usr/bin/env python3
"""Generate CycloneDX 1.5 SBOM JSON from build/arm64-base-packages.txt and package.json."""

import argparse
import hashlib
import json
import os
import uuid
from datetime import datetime, timezone
from pathlib import Path


def parse_dpkg_manifest(path: Path) -> list[dict]:
    components = []
    if not path.is_file():
        return components
    for raw in path.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        parts = line.split("\t")
        if len(parts) < 2:
            parts = line.split()
        name = parts[0]
        version = parts[1] if len(parts) > 1 else "unknown"
        arch = parts[2] if len(parts) > 2 else "arm64"
        components.append({
            "type": "library" if name.startswith("lib") else "application",
            "bom-ref": f"pkg:deb/debian/{name}@{version}?arch={arch}",
            "name": name,
            "version": version,
            "purl": f"pkg:deb/debian/{name}@{version}?arch={arch}",
            "properties": [
                {"name": "lrd:source", "value": path.name},
                {"name": "lrd:architecture", "value": arch},
                {"name": "lrd:distro", "value": "debian-bookworm-20231201T000000Z"},
            ],
        })
    return components


def parse_package_json(path: Path) -> list[dict]:
    components = []
    if not path.is_file():
        return components
    data = json.loads(path.read_text(encoding="utf-8"))
    for section, scope in (("dependencies", "required"), ("devDependencies", "optional")):
        deps = data.get(section) or {}
        for name, ver in sorted(deps.items()):
            clean_ver = str(ver).lstrip("^~>=< ")
            components.append({
                "type": "library",
                "bom-ref": f"pkg:npm/{name}@{clean_ver}",
                "name": name,
                "version": str(ver),
                "scope": scope,
                "purl": f"pkg:npm/{name}@{clean_ver}",
                "properties": [
                    {"name": "lrd:source", "value": "package.json"},
                    {"name": "lrd:npmSection", "value": section},
                ],
            })
    return components


def build_sbom(repo_root: Path) -> dict:
    pkg_manifest = repo_root / "build" / "arm64-base-packages.txt"
    npm_manifest = repo_root / "package.json"
    deb_components = parse_dpkg_manifest(pkg_manifest)
    npm_components = parse_package_json(npm_manifest)
    all_components = deb_components + npm_components

    seed = hashlib.sha256(
        json.dumps([c["bom-ref"] for c in all_components], sort_keys=True).encode("utf-8")
    ).hexdigest()
    serial = str(uuid.UUID(seed[:32]))

    return {
        "bomFormat": "CycloneDX",
        "specVersion": "1.5",
        "serialNumber": f"urn:uuid:{serial}",
        "version": 1,
        "metadata": {
            "timestamp": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "component": {
                "type": "operating-system",
                "name": "libredroid-os",
                "version": "0.1.0",
            },
            "tools": [{"vendor": "LibreDroid", "name": "generate-sbom.py", "version": "1.0.0"}],
        },
        "summary": {
            "totalComponents": len(all_components),
            "debianArm64Packages": len(deb_components),
            "npmPackages": len(npm_components),
        },
        "components": all_components,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="Generate CycloneDX SBOM for LibreDroid")
    parser.add_argument("--output", default=None, help="Output JSON path (default: dist-release/sbom.json + build/sbom.json)")
    args = parser.parse_args()

    repo_root = Path(__file__).resolve().parent.parent
    sbom = build_sbom(repo_root)
    payload = json.dumps(sbom, indent=2) + "\n"

    targets = [Path(args.output)] if args.output else [
        repo_root / "dist-release" / "sbom.json",
        repo_root / "build" / "sbom.json",
    ]
    for out in targets:
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(payload, encoding="utf-8")
        print(f"SBOM written: {out} ({sbom['summary']['totalComponents']} components)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
