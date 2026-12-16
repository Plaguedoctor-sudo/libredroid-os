import { spawn } from 'child_process';
import http from 'http';
import fs from 'fs';
import path from 'path';

import os from 'os';

const PORT = 3899;
const TEST_LRD_HOME = path.join(os.tmpdir(), `lrd-audit-home-${process.pid}`);
const TEST_ENV = {
  ...process.env,
  PORT: String(PORT),
  LRD_DEV_INSTALL: '0',
  LRD_HOME: TEST_LRD_HOME,
};

async function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function httpRequest(method, reqPath, headers = {}, body = null) {
  return new Promise((resolve, reject) => {
    const opts = {
      hostname: '127.0.0.1',
      port: PORT,
      path: reqPath,
      method,
      headers: {
        'host': `127.0.0.1:${PORT}`,
        ...headers,
      },
    };
    const req = http.request(opts, (res) => {
      let data = '';
      res.on('data', (c) => (data += c));
      res.on('end', () => {
        let json = null;
        try { json = JSON.parse(data); } catch {}
        resolve({ status: res.statusCode, headers: res.headers, body: data, json });
      });
    });
    req.on('error', reject);
    if (body) {
      req.write(typeof body === 'string' ? body : JSON.stringify(body));
    }
    req.end();
  });
}

async function runTests() {
  console.log('[TEST] Starting server on port', PORT);
  const serverProc = spawn('node', ['legacy/server.js'], {
    env: TEST_ENV,
    stdio: ['ignore', 'pipe', 'pipe'],
  });

  serverProc.stdout.on('data', (d) => process.stdout.write('[SERVER] ' + d));
  serverProc.stderr.on('data', (d) => process.stderr.write('[SERVER-ERR] ' + d));

  let started = false;
  for (let i = 0; i < 40; i++) {
    await sleep(250);
    try {
      const res = await httpRequest('GET', '/healthz');
      if (res.status === 200) {
        started = true;
        break;
      }
    } catch {}
  }

  if (!started) {
    serverProc.kill();
    throw new Error('Server failed to start within timeout');
  }

  console.log('[TEST] Server online. Beginning Security Regression Audits...');
  let passed = 0;
  let total = 0;

  function assert(condition, message) {
    total++;
    if (!condition) {
      console.error(`[-] FAILED: ${message}`);
      throw new Error(`Assertion failed: ${message}`);
    }
    passed++;
    console.log(`[+] PASSED: ${message}`);
  }

  try {
    // 1. Verify GET /api/host/caps does NOT leak the bridge token
    const capsRes = await httpRequest('GET', '/api/host/caps');
    assert(capsRes.status === 200, 'GET /api/host/caps responds with 200');
    assert(capsRes.json && capsRes.json.token === undefined, 'GET /api/host/caps does NOT leak secret token in response');

    // 2. Fetch the legitimate injected token from index.html (as legitimate SPA does)
    const indexRes = await httpRequest('GET', '/');
    assert(indexRes.status === 200, 'GET / serves SPA index.html');
    const tokenMatch = indexRes.body.match(/window\.__LRD_BRIDGE_TOKEN__\s*=\s*"([^"]+)";/);
    assert(tokenMatch && tokenMatch[1].length > 16, 'index.html contains securely injected window.__LRD_BRIDGE_TOKEN__');
    const validToken = tokenMatch ? tokenMatch[1] : '';

    // 3. Test Fail-Closed Mutating Endpoint Auth: POST without token
    const noTokenRes = await httpRequest('POST', '/api/host/exec', { 'content-type': 'application/json' }, { cmd: 'uname' });
    assert(noTokenRes.status === 401, 'POST /api/host/exec without token is rejected with 401 Unauthorized');

    // 4. Test Mutating Endpoint Auth: POST with invalid token
    const badTokenRes = await httpRequest('POST', '/api/host/exec', {
      'content-type': 'application/json',
      'x-lrd-token': 'attacker-fake-token-12345',
    }, { cmd: 'uname' });
    assert(badTokenRes.status === 401, 'POST /api/host/exec with bogus token is rejected with 401 Unauthorized');

    // 5. Test Whitelist Enforcement: Attempts to run arbitrary shell (sh/bash)
    const bashExecRes = await httpRequest('POST', '/api/host/exec', {
      'content-type': 'application/json',
      'x-lrd-token': validToken,
    }, { cmd: 'bash -c whoami' });
    assert(bashExecRes.status === 403, 'POST /api/host/exec with forbidden binary (bash) is rejected with 403 Forbidden');

    // 6. Test Command Injection / Chaining: Attacker attempts "uname; id"
    const chainExecRes = await httpRequest('POST', '/api/host/exec', {
      'content-type': 'application/json',
      'x-lrd-token': validToken,
    }, { cmd: 'uname; whoami' });
    assert(chainExecRes.status === 403, 'POST /api/host/exec with command chaining (;) is rejected with 403 Forbidden');

    // 7. Test Root Escalation: Attacker requests root: true
    const rootExecRes = await httpRequest('POST', '/api/host/exec', {
      'content-type': 'application/json',
      'x-lrd-token': validToken,
    }, { cmd: 'uname', root: true });
    assert(rootExecRes.status === 403, 'POST /api/host/exec with root: true is rejected with 403 Forbidden');

    // 8. Test Safe Execution: Whitelisted single command
    const safeExecRes = await httpRequest('POST', '/api/host/exec', {
      'content-type': 'application/json',
      'x-lrd-token': validToken,
    }, { cmd: 'uname' });
    assert(safeExecRes.status === 200 && safeExecRes.json.ok === true, 'POST /api/host/exec with safe command executes successfully');

    // 9. Test Bare-Metal Installer Protection: Missing confirmation
    const baremetalNoConfirmRes = await httpRequest('POST', '/api/install/baremetal', {
      'content-type': 'application/json',
      'x-lrd-token': validToken,
    }, { disk: '/dev/sda' });
    assert(baremetalNoConfirmRes.status === 400, 'POST /api/install/baremetal without confirm token is rejected with 400 Bad Request');

    // 10. Test Bare-Metal Installer Protection: System is not in live boot mode
    const baremetalNotLiveRes = await httpRequest('POST', '/api/install/baremetal', {
      'content-type': 'application/json',
      'x-lrd-token': validToken,
    }, { disk: '/dev/sda', confirm: 'YES_INSTALL_LIBREDROID' });
    assert(baremetalNotLiveRes.status === 403, 'POST /api/install/baremetal on installed system is rejected with 403 Forbidden');

    // 11. Test Process Killing Protection: PID 1
    const killPid1Res = await httpRequest('POST', '/api/processes/1/kill', {
      'content-type': 'application/json',
      'x-lrd-token': validToken,
    }, { signal: 'SIGTERM' });
    assert(killPid1Res.status === 403, 'POST /api/processes/1/kill is rejected with 403 Forbidden');

    // 12. MedScript Protocol Test: Honeypot Canary Tripwire (/.env access attempt)
    const honeypotRes = await httpRequest('GET', '/.env');
    assert(honeypotRes.status === 403, 'Canary honeypot path (/.env) trips Intrusion Sentinel and returns 403 Forbidden');

    // 13. MedScript Protocol Test: Path Traversal Signature Detection (/..%2f..%2fetc%2fshadow)
    const traversalRes = await httpRequest('GET', '/api/storage/file?path=/etc/shadow');
    assert(traversalRes.status === 403, 'Exploit / traversal signature detection intercepts request with 403 Forbidden');

    // 14. MedScript Protocol Test: High-Assurance HTTP Security Headers
    assert(indexRes.headers['x-frame-options'] === 'DENY', 'High-assurance X-Frame-Options: DENY header present');
    assert(indexRes.headers['x-content-type-options'] === 'nosniff', 'X-Content-Type-Options: nosniff header present');
    assert(indexRes.headers['x-powered-by'] === undefined, 'Tech stack fingerprint X-Powered-By is suppressed');

    // 15. MedScript Protocol Test: API Response Cache Suppression
    assert(capsRes.headers['cache-control']?.includes('no-store'), 'API responses strictly enforce Cache-Control: no-store');

    // 16. Step 59: Per-app bridge token registration requires root shell token
    const unauthRegRes = await httpRequest('POST', '/api/app/register', { 'content-type': 'application/json' }, {
      appId: 'org.evil.app',
      capabilities: ['storage'],
    });
    assert(unauthRegRes.status === 401, 'POST /api/app/register without root token is rejected with 401');

    const regARes = await httpRequest('POST', '/api/app/register', {
      'content-type': 'application/json',
      'x-lrd-token': validToken,
    }, { appId: 'org.test.notes', capabilities: ['storage'] });
    assert(regARes.status === 200 && regARes.json.token?.startsWith('lrdapp.org.test.notes.'), 'Register org.test.notes with storage-only scope');
    const appAToken = regARes.json.token;

    const regBRes = await httpRequest('POST', '/api/app/register', {
      'content-type': 'application/json',
      'x-lrd-token': validToken,
    }, { appId: 'org.test.contacts', capabilities: ['contacts'] });
    assert(regBRes.status === 200 && regBRes.json.token?.startsWith('lrdapp.org.test.contacts.'), 'Register org.test.contacts with contacts-only scope');
    const appBToken = regBRes.json.token;

    // 17. App token cannot escalate to privileged host endpoints
    const appExecRes = await httpRequest('POST', '/api/host/exec', {
      'content-type': 'application/json',
      'x-lrd-app-id': 'org.test.notes',
      'x-lrd-app-token': appAToken,
    }, { cmd: 'uname' });
    assert(appExecRes.status === 403, 'App token cannot access privileged POST /api/host/exec (403)');

    // 18. App A cannot invoke App B capability (/api/contacts/list or /api/contacts/create)
    const appAContactRes = await httpRequest('POST', '/api/contacts/create', {
      'content-type': 'application/json',
      'x-lrd-app-id': 'org.test.notes',
      'x-lrd-app-token': appAToken,
    }, { name: 'Intruder', number: '000' });
    assert(appAContactRes.status === 403, 'Storage-scoped app token cannot call contacts endpoint (403)');

    // 19. App A cannot impersonate App B or cross-access App B storage
    const spoofRes = await httpRequest('GET', '/api/storage/list?path=/storage/emulated/0/Apps/org.test.contacts', {
      'x-lrd-app-id': 'org.test.contacts',
      'x-lrd-app-token': appAToken,
    });
    assert(spoofRes.status === 401, 'Cross-app token impersonation rejected with 401');

    const crossStorageRes = await httpRequest('POST', '/api/storage/create', {
      'content-type': 'application/json',
      'x-lrd-app-id': 'org.test.notes',
      'x-lrd-app-token': appAToken,
    }, { folderPath: '/storage/emulated/0/Apps/org.test.contacts', name: 'pwn.txt', content: 'x' });
    assert(crossStorageRes.status === 403, 'App A cannot write into App B storage namespace (403)');

    // 20. App A CAN access its own scoped storage endpoint without global root token
    const ownStorageRes = await httpRequest('POST', '/api/storage/create', {
      'content-type': 'application/json',
      'x-lrd-app-id': 'org.test.notes',
      'x-lrd-app-token': appAToken,
    }, { folderPath: '/storage/emulated/0/Apps/org.test.notes', name: 'note.txt', content: 'ok' });
    assert(ownStorageRes.status === 200 && ownStorageRes.json.success === true, 'App A can write its own scoped storage path without global root token');

    // 21. Step 98: App registering camera/mic/location fails closed by default (403 PERMISSION_DENIED)
    const regSensRes = await httpRequest('POST', '/api/app/register', {
      'content-type': 'application/json',
      'x-lrd-token': validToken,
    }, { appId: 'org.test.sensorapp', capabilities: ['camera', 'microphone', 'location'] });
    assert(regSensRes.status === 200 && regSensRes.json.token, 'Register org.test.sensorapp with camera/mic/location scope');
    const sensHeaders = {
      'x-lrd-app-id': 'org.test.sensorapp',
      'x-lrd-app-token': regSensRes.json.token,
    };
    const camPromptDenied = await httpRequest('GET', '/api/camera/capture', sensHeaders);
    assert(camPromptDenied.status === 403 && camPromptDenied.json?.deniedPath === 'runtime_permission_denied', 'Camera fails closed before runtime grant (no black frames)');
    const locPromptDenied = await httpRequest('GET', '/api/location/current', sensHeaders);
    assert(locPromptDenied.status === 403 && locPromptDenied.json?.error === 'PERMISSION_DENIED', 'Location fails closed before runtime grant');

    // 22. Step 98: App cannot self-grant runtime permissions via /api/permissions/:appId
    const selfGrantRes = await httpRequest('POST', '/api/permissions/org.test.sensorapp', {
      ...sensHeaders,
      'content-type': 'application/json',
    }, { permission: 'camera', state: 'granted' });
    assert(selfGrantRes.status === 403, 'App token cannot grant itself runtime permissions (403)');

    // 23. Step 98: Revoking storage permission immediately blocks App A
    const revokeStorageRes = await httpRequest('POST', '/api/permissions/org.test.notes', {
      'content-type': 'application/json',
      'x-lrd-token': validToken,
    }, { permission: 'storage', state: 'denied' });
    assert(revokeStorageRes.status === 200, 'Root revokes storage permission on org.test.notes');
    const revokedStorageUse = await httpRequest('GET', '/api/storage/list?path=/storage/emulated/0/Apps/org.test.notes', {
      'x-lrd-app-id': 'org.test.notes',
      'x-lrd-app-token': appAToken,
    });
    assert(revokedStorageUse.status === 403 && revokedStorageUse.json?.error === 'PERMISSION_DENIED', 'Revoked storage permission blocks subsequent access immediately');

    // 24. Step 97: Fresh device contacts/calendar contain zero hardcoded fake names
    const emptyContacts = await httpRequest('GET', '/api/contacts/list');
    assert(emptyContacts.status === 200 && Array.isArray(emptyContacts.json?.contacts) && emptyContacts.json.contacts.length === 0, 'Fresh /api/contacts/list returns empty array');
    const emptyEvents = await httpRequest('GET', '/api/calendar/events');
    assert(emptyEvents.status === 200 && Array.isArray(emptyEvents.json?.events) && emptyEvents.json.events.length === 0, 'Fresh /api/calendar/events returns empty array');

    console.log(`\n========================================`);
    console.log(`ALL AUDIT VERIFICATION TESTS PASSED (${passed}/${total})`);
    console.log(`========================================\n`);
  } finally {
    serverProc.kill();
    fs.rmSync(TEST_LRD_HOME, { recursive: true, force: true });
  }
}

runTests().catch((err) => {
  console.error('[TEST FATAL]', err);
  process.exit(1);
});
