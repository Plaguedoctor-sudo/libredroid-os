#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 98 (Runtime permissions + SBOM generator/viewer).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/98"
mkdir -p "$EVIDENCE_DIR"
TMP="$(mktemp -d /tmp/lrd-step98-XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

cp -f "${REPO_ROOT}/legacy/server.js" "${REPO_ROOT}/os/build/config/includes.chroot/opt/libredroid/bridge/server.js"

{
    printf '# Step 98 check — Runtime per-app permissions & CycloneDX SBOM\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    echo "--- Check 1: Generate CycloneDX SBOM from step 16 package manifest + package.json ---"
    python3 "${REPO_ROOT}/scripts/generate-sbom.py"

    echo "--- Check 2: Verify npm run build (UI compiles with Permissions & SBOM tab) ---"
    (cd "$REPO_ROOT" && npm run build)

    echo "--- Check 3: Runtime permission fail-closed enforcement, grant, revocation & SBOM API ---"
    LRD_HOME="$TMP/lrd_home" \
    LRD_DEV_INSTALL=0 \
    LRD_SIMULATE=1 \
    node - <<'NODE'
const http = require('http');
const { spawn } = require('child_process');
const fs = require('fs');
const assert = require('assert');

function req(port, method, path, headers = {}, body = null) {
  return new Promise((resolve, reject) => {
    const r = http.request({ hostname: '127.0.0.1', port, path, method, headers: { host: `127.0.0.1:${port}`, ...headers } }, (res) => {
      let d = '';
      res.on('data', (c) => d += c);
      res.on('end', () => resolve({ status: res.statusCode, text: d, json: (() => { try { return JSON.parse(d); } catch { return null; } })() }));
    });
    r.on('error', reject);
    if (body) r.write(JSON.stringify(body));
    r.end();
  });
}

(async () => {
  const proc = spawn('node', ['legacy/server.js'], {
    env: { ...process.env, PORT: '3980' },
    stdio: 'ignore',
  });
  try {
    for (let i = 0; i < 100; i++) {
      await new Promise((r) => setTimeout(r, 150));
      try { const h = await req(3980, 'GET', '/healthz'); if (h.status === 200) break; } catch {}
    }
    const indexRes = await req(3980, 'GET', '/', { accept: 'text/html' });
    const m = indexRes.text.match(/window\.__LRD_BRIDGE_TOKEN__\s*=\s*"([^"]+)";/);
    assert.ok(m && m[1], 'bridge token extracted from SPA index.html');
    const token = m[1];
    const rootHdr = { 'content-type': 'application/json', 'x-lrd-token': token };

    // Register test app requesting camera, microphone, location capabilities
    const reg = await req(3980, 'POST', '/api/app/register', rootHdr, {
      appId: 'org.test.camapp',
      capabilities: ['camera', 'microphone', 'location'],
    });
    assert.strictEqual(reg.status, 200);
    const appHdr = {
      'x-lrd-app-id': 'org.test.camapp',
      'x-lrd-app-token': reg.json.token,
    };

    // 1. Sensor endpoints fail closed with PERMISSION_DENIED before user grants (never black frames)
    const camDenied = await req(3980, 'GET', '/api/camera/capture', appHdr);
    assert.strictEqual(camDenied.status, 403);
    assert.strictEqual(camDenied.json.error, 'PERMISSION_DENIED');
    assert.strictEqual(camDenied.json.deniedPath, 'runtime_permission_denied');
    const micDenied = await req(3980, 'GET', '/api/audio', appHdr);
    assert.strictEqual(micDenied.status, 403);
    assert.strictEqual(micDenied.json.error, 'PERMISSION_DENIED');
    const locDenied = await req(3980, 'GET', '/api/location/current', appHdr);
    assert.strictEqual(locDenied.status, 403);
    assert.strictEqual(locDenied.json.error, 'PERMISSION_DENIED');
    console.log('PASS: camera/microphone/location denied by default until granted (403 PERMISSION_DENIED)');

    // 2. App token cannot grant itself permissions
    const esc = await req(3980, 'POST', '/api/permissions/org.test.camapp', { ...appHdr, 'content-type': 'application/json' }, {
      permission: 'camera',
      state: 'granted',
    });
    assert.strictEqual(esc.status, 403);
    console.log('PASS: self-grant escalation blocked (403)');

    // 3. Root grants camera -> capture works under LRD_SIMULATE=1; revoking immediately denies again
    const grantRes = await req(3980, 'POST', '/api/permissions/org.test.camapp', rootHdr, {
      permission: 'camera',
      state: 'granted',
    });
    assert.strictEqual(grantRes.status, 200);
    const camOk = await req(3980, 'GET', '/api/camera/capture', appHdr);
    assert.strictEqual(camOk.status, 200);
    assert.strictEqual(camOk.json.ok, true);

    const revokeRes = await req(3980, 'POST', '/api/permissions/org.test.camapp', rootHdr, {
      permission: 'camera',
      state: 'denied',
    });
    assert.strictEqual(revokeRes.status, 200);
    const camRevoked = await req(3980, 'GET', '/api/camera/capture', appHdr);
    assert.strictEqual(camRevoked.status, 403);
    assert.strictEqual(camRevoked.json.deniedPath, 'runtime_permission_denied');
    console.log('PASS: runtime camera grant + immediate revocation enforced');

    // 4. SBOM endpoint returns Debian arm64 base packages + npm packages from step 16
    const sbomRes = await req(3980, 'GET', '/api/system/sbom');
    assert.strictEqual(sbomRes.status, 200);
    const comps = sbomRes.json.sbom.components || [];
    assert.ok(comps.length >= 130, `expected >= 130 SBOM components, got ${comps.length}`);
    assert.ok(comps.some((c) => c.name === 'libcryptsetup12'), 'SBOM must list arm64 base package libcryptsetup12');
    console.log(`PASS: /api/system/sbom returned ${comps.length} CycloneDX components`);
  } finally {
    proc.kill();
  }
})();
NODE

    echo "STEP98_PASS"
} 2>&1 | tee "$EVIDENCE_DIR/check.txt"
