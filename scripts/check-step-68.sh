#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 68 (OTA client + UI status matching bootcount & signed metadata).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/68"
mkdir -p "$EVIDENCE_DIR"
TMP="$(mktemp -d /tmp/lrd-step68-XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

cp -f "${REPO_ROOT}/legacy/server.js" "${REPO_ROOT}/os/build/config/includes.chroot/opt/libredroid/bridge/server.js"

mkdir -p "$TMP/store/updates" "$TMP/store/verity" "$TMP/var/lib/lrd" "$TMP/run" "$TMP/keys" "$TMP/home"
openssl genrsa -out "$TMP/keys/ota.key" 2048 2>/dev/null
openssl rsa -in "$TMP/keys/ota.key" -pubout -out "$TMP/keys/ota.pub.pem" 2>/dev/null

# Prepare signed verity metadata (rollbackIndex=7) and signed OTA manifest (1.3.0)
cat > "$TMP/store/verity/lrd-verity_a.json" <<'EOF'
{"layout":"verity-separate","rootHash":"abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789","buildId":"libredroid-1.0.0","rollbackIndex":7,"tier":2}
EOF
openssl dgst -sha256 -sign "$TMP/keys/ota.key" -out "$TMP/store/verity/lrd-verity_a.json.sig" "$TMP/store/verity/lrd-verity_a.json"

cat > "$TMP/store/updates/lrd-update_1.3.0.json" <<'EOF'
{"version":"1.3.0","buildId":"libredroid-1.3.0","channel":"stable","rollbackIndex":8,"slot":"b"}
EOF
openssl dgst -sha256 -sign "$TMP/keys/ota.key" -out "$TMP/store/updates/lrd-update_1.3.0.json.sig" "$TMP/store/updates/lrd-update_1.3.0.json"

printf '1.3.0\n' > "$TMP/store/lrd-version_b"
printf 'androidboot.slot_suffix=_a lrd.rollback_index=7\n' > "$TMP/cmdline"

# Seed misc bootloader_control
LRD_MISC="$TMP/misc.bin" "${REPO_ROOT}/os/boot/lrd-bootcount" --mark-success a >/dev/null
LRD_MISC="$TMP/misc.bin" "${REPO_ROOT}/os/boot/lrd-bootcount" --arm b 2 >/dev/null
LRD_MISC="$TMP/misc.bin" "${REPO_ROOT}/os/boot/lrd-bootcount" --mark-success a >/dev/null

{
    printf '# Step 68 check — OTA client & Settings UI telemetry matches bootcount & signed metadata\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    echo "--- Check 1: npm run build (tsc && vite build) ---"
    (cd "$REPO_ROOT" && npm run build)

    echo "--- Check 2: bridge /api/ota/status & /api/ota/manifest match bootcount + signed metadata ---"
    PORT=3968 \
    LRD_DEV_INSTALL=0 \
    LRD_HOME="$TMP/home" \
    LRD_STORE="$TMP/store" \
    LRD_MISC="$TMP/misc.bin" \
    LRD_SLOT="_a" \
    LRD_CMDLINE="$TMP/cmdline" \
    LRD_VERITY_KEY="$TMP/keys/ota.pub.pem" \
    LRD_VERITY_META="$TMP/store/verity/lrd-verity_a.json" \
    LRD_ROLLBACK_STORE="$TMP/var/lib/lrd/rollback_counter" \
    LRD_VAR_LIB_DIR="$TMP/var/lib/lrd" \
    LRD_RUN_DIR="$TMP/run" \
    LRD_BOOTCOUNT_BIN="${REPO_ROOT}/os/boot/lrd-bootcount" \
    node - <<'NODE'
const { spawn } = require('child_process');
const http = require('http');

function req(path) {
  return new Promise((resolve, reject) => {
    http.get({ hostname: '127.0.0.1', port: 3968, path, headers: { host: '127.0.0.1:3968' } }, (res) => {
      let d = '';
      res.on('data', (c) => d += c);
      res.on('end', () => resolve({ status: res.statusCode, json: JSON.parse(d) }));
    }).on('error', reject);
  });
}

(async () => {
  const proc = spawn('node', ['legacy/server.js'], { env: process.env, stdio: 'ignore' });
  try {
    for (let i = 0; i < 30; i++) {
      await new Promise((r) => setTimeout(r, 200));
      try { const h = await req('/healthz'); if (h.status === 200) break; } catch {}
    }
    const st = await req('/api/ota/status');
    console.log('GET /api/ota/status ->', JSON.stringify(st.json));
    if (st.status !== 200) throw new Error('bad status ' + st.status);
    if (st.json.currentSlot !== 'a' || st.json.slotSuffix !== '_a') throw new Error('slot mismatch');
    if (st.json.stagedVersion !== '1.3.0' || st.json.latestVersion !== '1.3.0') throw new Error('version mismatch');
    if (st.json.rollbackIndex !== 7 || st.json.signatureStatus !== 'verified' || st.json.verityVerified !== true) {
      throw new Error('verity/rollback/signature mismatch');
    }
    const slotB = st.json.bootcount.slots_info.find((s) => s.slot === 'b');
    if (!slotB || slotB.tries !== 2 || slotB.success !== 0) throw new Error('bootcount slot b mismatch');

    const mf = await req('/api/ota/manifest');
    console.log('GET /api/ota/manifest (signed) ->', mf.status, mf.json.signatureVerified, mf.json.version);
    if (mf.status !== 200 || mf.json.signatureVerified !== true || mf.json.version !== '1.3.0') {
      throw new Error('manifest verification failed');
    }

    // Tamper manifest signature and ensure fail-closed rejection
    const fs = require('fs');
    const sigPath = `${process.env.LRD_STORE}/updates/lrd-update_1.3.0.json.sig`;
    const buf = fs.readFileSync(sigPath);
    buf[0] ^= 0xff;
    fs.writeFileSync(sigPath, buf);

    const badSt = await req('/api/ota/status');
    const badMf = await req('/api/ota/manifest');
    console.log('Tampered sig status ->', badSt.json.signatureStatus, 'manifest http ->', badMf.status);
    if (badSt.json.signatureStatus !== 'invalid' || badMf.status !== 422 || badMf.json.signatureVerified !== false) {
      throw new Error('tampered manifest signature not rejected');
    }
  } finally {
    proc.kill();
  }
})().catch((e) => { console.error(e); process.exit(1); });
NODE

    echo ""
    echo "PASS: OTA client, bridge /api/ota/* endpoints, and Settings UI build verified against signed metadata & lrd-bootcount."
} | tee "${EVIDENCE_DIR}/check.txt"
