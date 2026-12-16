#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 97 (CardDAV/CalDAV PIM sync, zero hardcoded contacts/events).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/97"
mkdir -p "$EVIDENCE_DIR"
TMP="$(mktemp -d /tmp/lrd-step97-XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

cp -f "${REPO_ROOT}/legacy/server.js" "${REPO_ROOT}/os/build/config/includes.chroot/opt/libredroid/bridge/server.js"

{
    printf '# Step 97 check — CardDAV/CalDAV PIM sync (no hardcoded PIM defaults)\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    echo "--- Check 1: Assert zero hardcoded fake contacts/events remain ---"
    if grep -n -E "Alice Moreau|Alice \(GrapheneOS Dev\)|Bob Nguyen|Dentist Appointment|Team Standup|INITIAL_CONTACTS|INITIAL_EVENTS" \
        "${REPO_ROOT}/legacy/server.js" \
        "${REPO_ROOT}/src/components/apps/ContactsApp.tsx" \
        "${REPO_ROOT}/src/components/apps/CalendarApp.tsx"; then
        echo "FAIL: hardcoded contact/calendar stub found"
        exit 1
    fi
    echo "PASS: zero hardcoded contact or calendar defaults remain"

    echo "--- Check 2: Build UI and test bidirectional CardDAV & CalDAV sync ---"
    (cd "$REPO_ROOT" && npm run build)
    LRD_HOME="$TMP/lrd_home" \
    LRD_DEV_INSTALL=0 \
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
      res.on('end', () => {
        let json = null;
        try { json = JSON.parse(d); } catch {}
        resolve({ status: res.statusCode, text: d, json });
      });
    });
    r.on('error', reject);
    if (body) r.write(typeof body === 'string' ? body : JSON.stringify(body));
    r.end();
  });
}

(async () => {
  const davContacts = new Map();
  const davEvents = new Map();

  davContacts.set('srv-contact-1.vcf', [
    'BEGIN:VCARD',
    'VERSION:3.0',
    'UID:srv-contact-1',
    'FN:Linus Sovereign',
    'TEL;TYPE=CELL:+1-555-0199',
    'EMAIL:linus@selfhosted.invalid',
    'CATEGORIES:Work',
    'END:VCARD',
  ].join('\r\n'));

  davEvents.set('srv-evt-1.ics', [
    'BEGIN:VCALENDAR',
    'VERSION:2.0',
    'BEGIN:VEVENT',
    'UID:srv-evt-1',
    'DTSTART:20261220T140000Z',
    'SUMMARY:Kernel Release Review',
    'DESCRIPTION:Verify signed OTA builds',
    'RRULE:FREQ=WEEKLY',
    'END:VEVENT',
    'END:VCALENDAR',
  ].join('\r\n'));

  const davServer = http.createServer((r, res) => {
    let body = '';
    r.on('data', (c) => body += c);
    r.on('end', () => {
      if (r.url.startsWith('/dav/contacts') && r.method === 'PROPFIND') {
        const responses = Array.from(davContacts.entries()).map(([k, v]) =>
          `<d:response><d:href>/dav/contacts/${k}</d:href><d:propstat><d:prop><card:address-data>${v.replace(/&/g, '&amp;').replace(/</g, '&lt;')}</card:address-data></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>`
        ).join('');
        res.writeHead(207, { 'content-type': 'application/xml' });
        return res.end(`<?xml version="1.0"?><d:multistatus xmlns:d="DAV:" xmlns:card="urn:ietf:params:xml:ns:carddav">${responses}</d:multistatus>`);
      }
      if (r.url.startsWith('/dav/contacts/') && r.method === 'PUT') {
        davContacts.set(r.url.split('/').pop(), body);
        res.writeHead(201);
        return res.end();
      }
      if (r.url.startsWith('/dav/calendar') && r.method === 'PROPFIND') {
        const responses = Array.from(davEvents.entries()).map(([k, v]) =>
          `<d:response><d:href>/dav/calendar/${k}</d:href><d:propstat><d:prop><c:calendar-data>${v.replace(/&/g, '&amp;').replace(/</g, '&lt;')}</c:calendar-data></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>`
        ).join('');
        res.writeHead(207, { 'content-type': 'application/xml' });
        return res.end(`<?xml version="1.0"?><d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">${responses}</d:multistatus>`);
      }
      if (r.url.startsWith('/dav/calendar/') && r.method === 'PUT') {
        davEvents.set(r.url.split('/').pop(), body);
        res.writeHead(201);
        return res.end();
      }
      res.writeHead(404);
      res.end();
    });
  });

  await new Promise((r) => davServer.listen(3971, '127.0.0.1', r));
  const proc = spawn('node', ['legacy/server.js'], {
    env: { ...process.env, PORT: '3970' },
    stdio: 'ignore',
  });

  try {
    for (let i = 0; i < 100; i++) {
      await new Promise((r) => setTimeout(r, 150));
      try { const h = await req(3970, 'GET', '/healthz'); if (h.status === 200) break; } catch {}
    }
    const indexRes = await req(3970, 'GET', '/', { accept: 'text/html' });
    const m = indexRes.text.match(/window\.__LRD_BRIDGE_TOKEN__\s*=\s*"([^"]+)";/);
    assert.ok(m && m[1], 'bridge token extracted from SPA index.html');
    const token = m[1];
    const authHdr = { 'content-type': 'application/json', 'x-lrd-token': token };

    // 1. Fresh device starts empty (zero hardcoded fake contacts or events)
    const emptyContacts = await req(3970, 'GET', '/api/contacts/list');
    assert.strictEqual(emptyContacts.status, 200);
    assert.strictEqual(emptyContacts.json.contacts.length, 0, 'contacts must start empty');
    const emptyEvents = await req(3970, 'GET', '/api/calendar/events');
    assert.strictEqual(emptyEvents.status, 200);
    assert.strictEqual(emptyEvents.json.events.length, 0, 'calendar events must start empty');
    console.log('PASS: fresh /api/contacts/list & /api/calendar/events both return []');

    // 2. Sync requires PIM URL configured
    const uncfg = await req(3970, 'POST', '/api/pim/carddav/sync', authHdr, {});
    assert.strictEqual(uncfg.status, 400);
    assert.strictEqual(uncfg.json.error, 'PIM_NOT_CONFIGURED');

    // 3. Configure CardDAV + CalDAV URLs
    const cfgRes = await req(3970, 'POST', '/api/pim/config', authHdr, {
      carddavUrl: 'http://127.0.0.1:3971/dav/contacts/',
      caldavUrl: 'http://127.0.0.1:3971/dav/calendar/',
      username: 'pilot',
      password: 'app-password',
    });
    assert.strictEqual(cfgRes.status, 200);
    assert.strictEqual(cfgRes.json.hasPassword, true);

    // 4. Sync from server -> appears on device
    const syncC = await req(3970, 'POST', '/api/pim/carddav/sync', authHdr, {});
    assert.strictEqual(syncC.status, 200);
    assert.strictEqual(syncC.json.contacts.length, 1);
    assert.strictEqual(syncC.json.contacts[0].name, 'Linus Sovereign');
    console.log('PASS: CardDAV pull synced server contact ->', syncC.json.contacts[0].name);

    const syncE = await req(3970, 'POST', '/api/pim/caldav/sync', authHdr, {});
    assert.strictEqual(syncE.status, 200);
    assert.strictEqual(syncE.json.events.length, 1);
    assert.strictEqual(syncE.json.events[0].title, 'Kernel Release Review');
    console.log('PASS: CalDAV pull synced server event ->', syncE.json.events[0].title);

    // 5. Create local contact & event -> pushed back to self-hosted DAV server on sync
    const localC = await req(3970, 'POST', '/api/contacts/create', authHdr, {
      name: 'Ada Local',
      phone: '+1-555-0101',
      email: 'ada@local.invalid',
      group: 'Friends',
    });
    assert.strictEqual(localC.status, 200);
    const pushSyncC = await req(3970, 'POST', '/api/pim/carddav/sync', authHdr, {});
    assert.strictEqual(pushSyncC.json.pushedCount, 1);
    assert.ok(Array.from(davContacts.values()).some((v) => v.includes('Ada Local')));
    console.log('PASS: Bidirectional CardDAV PUT pushed Ada Local back to DAV server');
  } finally {
    proc.kill();
    davServer.close();
  }
})();
NODE

    echo "STEP97_PASS"
} 2>&1 | tee "$EVIDENCE_DIR/check.txt"
