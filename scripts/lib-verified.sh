#!/usr/bin/env bash
# lib-verified.sh — shared helpers for commit-bound, append-only step evidence.
#
# Source this file from checkers or from check-step.sh:
#   source "$ROOT/scripts/lib-verified.sh"
#
# Provides:
#   lrd_head                       current git HEAD (or LRD_GIT_HEAD override)
#   lrd_utc                        UTC timestamp (ISO-8601, Z suffix)
#   write_verified_manifest DIR STEP STATUS EXIT CHECKER [EVIDENCE_SHA256]
#                                 atomically write DIR/.verified.json
#   capture_run DIR STEP HEAD UTC EXIT
#                                 tee stdin to a unique, never-overwritten
#                                 content-addressed run log; set LRD_RUN_LOG
#   verify_manifest DIR STEP HEAD HEAD_EPOCH
#                                 validate a manifest (PASS, rc==0, bound to
#                                 HEAD, UTC not older than HEAD, sha match)
#
# A FAIL run can never overwrite a PASS run log: the log path contains the
# UTC timestamp (nanoseconds) and the exit code. The manifest is demoted to
# FAIL on a failed check, which is what generate-status.py consumes.
set -uo pipefail

LRD_VERIFIED_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"

lrd_repo_root() {
    (cd "$(dirname "${LRD_VERIFIED_LIB}")/.." && pwd)
}

lrd_head() {
    if [ -n "${LRD_GIT_HEAD:-}" ]; then
        printf '%s' "$LRD_GIT_HEAD"
        return 0
    fi
    git -C "$(lrd_repo_root)" rev-parse HEAD 2>/dev/null || printf 'UNKNOWN'
}

lrd_utc() {
    date -u +%Y-%m-%dT%H:%M:%SZ
}

write_verified_manifest() {
    local dir="$1" step="$2" status="$3" exit_code="$4" checker="${5:-unknown}" evidence="${6:-}"
    local head utc manifest tmp
    head="$(lrd_head)"
    utc="$(lrd_utc)"
    manifest="${dir}/.verified.json"
    mkdir -p "$dir"
    tmp="${manifest}.tmp.$$"
    python3 - "$tmp" "$step" "$status" "$exit_code" "$checker" "$head" "$utc" "$evidence" <<'PY'
import json, sys
path, step, status, code, checker, head, utc, evidence = sys.argv[1:9]
try:
    code = int(code)
except ValueError:
    code = 1
obj = {
    "manifest_version": 1,
    "step": step,
    "status": "PASS" if code == 0 and status == "PASS" else "FAIL",
    "exit_code": code,
    "checker": checker,
    "git_head": head,
    "utc": utc,
    "evidence_sha256": evidence,
    # The checker's verdict is bound to these three values. A status string in
    # PRODUCTION_TODO.md is deliberately NOT an input to this manifest.
    "verdict_source": "checker_exit_code",
}
with open(path, "w", encoding="utf-8") as fh:
    json.dump(obj, fh, indent=2, sort_keys=True)
    fh.write("\n")
PY
    local trc=$?
    if [ "$trc" -ne 0 ]; then
        rm -f "$tmp"
        return 1
    fi
    mv -f "$tmp" "$manifest"
}

capture_run() {
    local dir="$1" step="$2" head="$3" utc="$4" exit_code="$5"
    local runs="${dir}/runs"
    mkdir -p "$runs"
    local nonce out
    nonce="$(date -u +%Y%m%dT%H%M%S.%N)-$$"
    out="${runs}/${step}-${head}-${nonce}-exit${exit_code}.log"
    while [ -e "$out" ]; do
        out="${out}.$(date +%s%N)"
    done
    # stdout is the captured output; the path is exported via LRD_RUN_LOG.
    tee "$out"
    LRD_RUN_LOG="$out"
}

verify_manifest() {
    local dir="$1" step="$2" expected_head="$3" head_epoch="${4:-}"
    local manifest="${dir}/.verified.json"
    [ -f "$manifest" ] || { echo "FAIL: missing .verified.json (checker did not record a verdict)" >&2; return 1; }
    LRD_REPO_ROOT="$(lrd_repo_root)" python3 - "$manifest" "$step" "$expected_head" "$head_epoch" <<'PY'
import datetime, hashlib, json, os, subprocess, sys
path, step, expected_head, head_epoch = sys.argv[1:5]
try:
    with open(path, encoding="utf-8") as fh:
        m = json.load(fh)
except Exception as exc:
    print("FAIL: unreadable .verified.json: %s" % exc, file=sys.stderr)
    sys.exit(1)
problems = []
if m.get("step") != step:
    problems.append("manifest step mismatch")
if m.get("status") != "PASS":
    problems.append("manifest status is %r, not PASS" % m.get("status"))
try:
    if int(m.get("exit_code", -1)) != 0:
        problems.append("manifest exit_code is %r, not 0" % m.get("exit_code"))
except (TypeError, ValueError):
    problems.append("manifest exit_code is not an integer")
if m.get("verdict_source") != "checker_exit_code":
    problems.append("verdict not derived from checker exit code")
bound = m.get("git_head") or "UNKNOWN"
root = os.environ.get("LRD_REPO_ROOT", ".")
ancestor = bound == expected_head
if not ancestor:
    try:
        ancestor = subprocess.run(
            ["git", "-C", root, "merge-base", "--is-ancestor", bound, expected_head],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        ).returncode == 0
    except Exception:
        ancestor = False
if not ancestor:
    problems.append("evidence bound to %s, not an ancestor of HEAD %s" % (bound, expected_head))
utc = str(m.get("utc", ""))
try:
    when = datetime.datetime.fromisoformat(utc.replace("Z", "+00:00"))
    if when.tzinfo is None:
        raise ValueError("no timezone")
    # Compare against the commit the verdict was bound to, not unrelated later
    # commits that merely advanced HEAD after the evidence was generated.
    bound_epoch = head_epoch
    if bound != expected_head:
        try:
            r = subprocess.run(
                ["git", "-C", root, "log", "-1", "--format=%ct", bound],
                capture_output=True, text=True,
            )
            if r.returncode == 0 and r.stdout.strip().isdigit():
                bound_epoch = r.stdout.strip()
        except Exception:
            pass
    if bound_epoch:
        bound_time = datetime.datetime.fromtimestamp(int(bound_epoch), datetime.timezone.utc)
        if when < bound_time:
            problems.append("evidence UTC %s older than bound commit" % utc)
except Exception as exc:
    problems.append("invalid UTC timestamp %r (%s)" % (utc, exc))
check = os.path.join(os.path.dirname(path), "check.txt")
sha = m.get("evidence_sha256")
if sha:
    try:
        with open(check, "rb") as fh:
            actual = hashlib.sha256(fh.read()).hexdigest()
        if sha != actual:
            problems.append("evidence_sha256 does not match current check.txt")
    except OSError:
        problems.append("check.txt missing but manifest has evidence_sha256")
if problems:
    for p in problems:
        print("FAIL: %s" % p, file=sys.stderr)
    sys.exit(1)
sys.exit(0)
PY
}
