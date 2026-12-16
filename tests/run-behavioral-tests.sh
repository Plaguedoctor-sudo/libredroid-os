#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Unified behavioral test runner invoked by `npm test` and CI workflows.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export TMPDIR="${TMPDIR:-/tmp}"
cd "$REPO_ROOT" || exit 1

echo "=== Running LibreDroid Behavioral & Host Suites ==="
bash android/test/run-all-tests.sh

for suite in \
  os/test/test-phase0-baseline.sh \
  os/test/test-lrdd.sh \
  os/test/test-phase2-shell.sh \
  os/test/test-phase3-telemetry.sh \
  os/test/test-phase4-isolation.sh \
  os/test/test-phase7-audio.sh \
  os/test/test-phase8-sensors.sh \
  os/test/test-phase9-power.sh \
  os/test/test-phase11-settings.sh \
  os/test/test-phase13-secureboot-tpm.sh \
  os/test/test-phase14-build-ci.sh \
  os/test/test-phase15-ota-rollback.sh \
  os/test/test-phase16-release-audit.sh; do
  echo ">>> $suite"
  bash "$suite"
done

for step in 63 64 65 68 92 97 98; do
  echo ">>> scripts/check-step-${step}.sh"
  bash "scripts/check-step-${step}.sh"
done

echo "ALL BEHAVIORAL TEST SUITES PASSED"
