#!/usr/bin/env python3
"""verify-log.py — validate the signed release transparency log.

Each JSON line contains: seq, prev, artifact, sha256, version, timestamp,
signature. The signature is a GPG detached signature by the pinned release key
over the canonical JSON of the entry without the signature field.
"""
import hashlib
import json
import subprocess
import sys
import tempfile
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
LOG = REPO_ROOT / "keys" / "transparency.log"
PUBKEY = REPO_ROOT / "keys" / "release.pub"
FINGERPRINT = "54485FD232136704BB27AAF48A56867E194EE01A"


def canonical(entry: dict) -> bytes:
    return json.dumps(entry, sort_keys=True, separators=(",", ":")).encode()


def main() -> int:
    try:
        with tempfile.TemporaryDirectory() as tmp:
            keyring = Path(tmp) / "release.gpg"
            with keyring.open("wb") as handle:
                subprocess.run(["gpg", "--homedir", str(tmp), "--dearmor"], stdin=PUBKEY.open("rb"),
                               stdout=handle, check=True, stderr=subprocess.DEVNULL)
            lines = [line for line in LOG.read_text().splitlines() if line.strip()]
            if not lines:
                print("FAIL: empty log", file=sys.stderr)
                return 1
            previous_hash = "0" * 64
            for index, line in enumerate(lines, start=1):
                entry = json.loads(line)
                signature = entry.pop("signature")
                if entry.get("seq") != index:
                    raise ValueError(f"seq mismatch at line {index}")
                if entry.get("prev") != previous_hash:
                    raise ValueError(f"chain break at line {index}")
                sig_path = Path(tmp) / f"{index}.sig"
                sig_path.write_text(signature)
                data_path = Path(tmp) / f"{index}.json"
                data_path.write_bytes(canonical(entry))
                result = subprocess.run(
                    ["gpg", "--homedir", str(tmp), "--no-default-keyring", "--keyring", str(keyring),
                     "--verify", str(sig_path), str(data_path)],
                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                )
                if result.returncode != 0:
                    raise ValueError(f"bad signature at line {index}")
                previous_hash = hashlib.sha256(canonical(entry)).hexdigest()
            print(f"✔ Transparency log valid: {len(lines)} signed entries, genesis -> head {previous_hash}")
            return 0
    except (OSError, ValueError, json.JSONDecodeError, subprocess.CalledProcessError) as exc:
        print(f"xx Transparency log FAILED: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
