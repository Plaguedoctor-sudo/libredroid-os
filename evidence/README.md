# Evidence directory

One directory per step: `evidence/NN/` (e.g. `evidence/01/`).

Each directory must contain:
- raw command output (logs, hashes, `file`/`readelf` reports),
- a `check.txt` showing the check protocol commands and their results,
- for hardware steps: serial/dmesg capture plus a tester signature (`*.sig`).

Rules:
1. A step is DONE only when `bash scripts/check-step.sh NN` exits 0.
2. Evidence is never edited after the step is marked DONE without re-running the check.
3. `BLOCKED:<resource>` steps keep an empty directory and stay unchecked in `PRODUCTION_TODO.md`.
