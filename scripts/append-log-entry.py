#!/usr/bin/env python3
"""append-log-entry.py — append a signed entry to keys/transparency.log.

Usage: append-log-entry.py <artifact-name> <path-to-artifact>

The signature covers the canonical JSON of the entry WITHOUT the signature
field, using the pinned release key. `scripts/verify-log.py` must validate the
result before this script exits 0.
"""
import hashlib
import json
import os
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
LOG = REPO_ROOT / "keys" / "transparency.log"
GNUPGHOME = REPO_ROOT / "keys" / "gnupg"
KEY = "53D33279DD306001CA3C4F0B58ED0D89A92ABAB3"


def canonical(entry: dict) -> bytes:
    return json.dumps(entry, sort_keys=True, separators=(",", ":")).encode()


def main() -> int:
    if len(sys.argv) != 3:
        print("Usage: append-log-entry.py <artifact-name> <artifact-path>", file=sys.stderr)
        return 2

    name, path = sys.argv[1], Path(sys.argv[2])
    if not path.is_file():
        print(f"FAIL: no such artifact: {path}", file=sys.stderr)
        return 1

    lines = [line for line in LOG.read_text().splitlines() if line.strip()]
    if not lines:
        print("FAIL: empty transparency log", file=sys.stderr)
        return 1

    previous = json.loads(lines[-1])
    previous_without_sig = dict(previous)
    previous_without_sig.pop("signature", None)
    prev_hash = hashlib.sha256(canonical(previous_without_sig)).hexdigest()

    entry = {
        "artifact": name,
        "prev": prev_hash,
        "seq": previous["seq"] + 1,
        "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
        "version": os.environ.get("LRD_LOG_VERSION", "phase0-truth-repair"),
        "timestamp": datetime.now(timezone.utc).isoformat(timespec="seconds"),
    }

    env = dict(os.environ, GNUPGHOME=str(GNUPGHOME))
    signed = subprocess.run(
        ["gpg", "--batch", "--yes", "--pinentry-mode", "loopback", "--passphrase", "",
         "--local-user", KEY, "--armor", "--detach-sign"],
        input=canonical(entry), capture_output=True, env=env,
    )
    if signed.returncode != 0:
        print(f"FAIL: gpg signing: {signed.stderr.decode(errors='replace')}", file=sys.stderr)
        return 1

    entry["signature"] = signed.stdout.decode()
    with LOG.open("a") as handle:
        handle.write(json.dumps(entry, sort_keys=True, separators=(",", ":")) + "\n")

    verified = subprocess.run([sys.executable, str(REPO_ROOT / "scripts" / "verify-log.py")],
                              capture_output=True, text=True)
    print(verified.stdout or verified.stderr, end="")
    return verified.returncode


if __name__ == "__main__":
    raise SystemExit(main())
