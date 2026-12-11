import { test } from 'node:test';
import assert from 'node:assert/strict';
import { connect } from 'node:net';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { harness, cast } from './helpers.ts';
import { buildRouter } from '../src/app.ts';
import { splitTarget } from '../src/http/router.ts';

/**
 * Remediation P1 (2026-12-11): no request, however malformed, may make the API answer 500 or stop the process.
 *  - `GET //x:99999/` used to throw from `new URL()` OUTSIDE the handler's try: an unhandled rejection that ends a Node
 *    process (the Vercel function uses the same Node handler);
 *  - a broken %-escape in a path parameter answered 500 (decodeURIComponent threw);
 *  - `/leads?sort=constructor` put Object's source text into ORDER BY (500).
 */

/** a request written byte for byte on a socket (fetch would normalise the target) — the status line, or what happened */
function raw(port: number, target: string, method = 'GET'): Promise<string> {
  return new Promise((resolve) => {
    const s = connect(port, '127.0.0.1', () => s.write(`${method} ${target} HTTP/1.1\r\nHost: t\r\nConnection: close\r\n\r\n`));
    let d = '';
    const timer = setTimeout(() => { s.destroy(); resolve('(timeout)'); }, 5000);
    s.on('data', (c) => { d += c; });
    s.on('close', () => { clearTimeout(timer); resolve(d.split('\r\n')[0] || '(no response)'); });
    s.on('error', (e: any) => { clearTimeout(timer); resolve(`ERR ${e.code}`); });
  });
}

test('splitTarget: origin-form only, path and query split without URL resolution', () => {
  assert.deepEqual(splitTarget('/leads?sort=x&tab=all').pathname, '/leads');
  assert.equal(splitTarget('/leads?sort=x&tab=all').searchParams.get('tab'), 'all');
  assert.equal(splitTarget('//x:99999/').pathname, '//x:99999/', 'an authority-looking path stays a path');
  assert.equal(splitTarget('/a?b=1#frag').searchParams.get('b'), '1');
  assert.equal(splitTarget('/a#frag?b=1').pathname, '/a');
  for (const bad of ['', '*', 'http://x/healthz', 'healthz']) assert.throws(() => splitTarget(bad), /Malformed URL/, bad);
});

test('malformed request targets are 4xx and the server keeps serving', async () => {
  const h = await harness();
  try {
    const port = Number(new URL(h.base).port);
    const targets: [string, RegExp][] = [
      ['//x:99999/', / 404 /],                 // was: process exit (unhandled rejection)
      ['//[', / 404 /],                         // was: process exit
      ['/employees/%E0%A4%A', / 400 /],         // was: 500 (URIError)
      ['/employees/%', / 400 /],
      ['/employees/%zz/devices', / 400 /],
      ['http://evil.example/healthz', / 400 /], // absolute-form is not served
    ];
    for (const [t, want] of targets) {
      assert.match(await raw(port, t), want, t);
      assert.match(await raw(port, '/healthz'), / 200 /, `still serving after ${t}`);
    }
  } finally { await h.close(); }
});

test('a known path with the wrong method stays 404 (the API contract), never 500', async () => {
  const h = await harness();
  try {
    const r = await h.call(null, 'DELETE', '/healthz');
    assert.equal(r.status, 404);
    assert.equal(r.body.error.code, 'not_found');
    assert.equal((await h.call(null, 'GET', '/no/such/route')).status, 404);
  } finally { await h.close(); }
});

test('leads list: a sort / tab named after an Object.prototype member falls back to the default', async () => {
  const h = await harness();
  try {
    const { t } = await cast(h);
    for (const v of ['constructor', '__proto__', 'toString', 'hasOwnProperty', 'valueOf']) {
      const s = await h.call(t.owner, 'GET', `/leads?sort=${v}`);
      assert.equal(s.status, 200, `sort=${v}: ${JSON.stringify(s.body)}`);
      const tb = await h.call(t.owner, 'GET', `/leads?tab=${v}`);
      assert.equal(tb.status, 200, `tab=${v}`);
    }
    // the whitelisted sorts still apply
    for (const v of ['created', 'next', 'action', 'name']) assert.equal((await h.call(t.owner, 'GET', `/leads?sort=${v}`)).status, 200, v);
  } finally { await h.close(); }
});

/** every query parameter name the handlers read (kept in sync with the source, not a hand-written list) */
function queryKeys(): string[] {
  const src = fileURLToPath(new URL('../src', import.meta.url));
  const keys = new Set<string>();
  const walk = (d: string) => {
    for (const e of readdirSync(d, { withFileTypes: true })) {
      if (e.isDirectory()) walk(join(d, e.name));
      else if (e.name.endsWith('.ts')) {
        for (const m of readFileSync(join(d, e.name), 'utf8').matchAll(/\b(?:qs|q|query|req\.query)\.(?:get|getAll|has)\('([a-zA-Z_]+)'\)/g)) keys.add(m[1]);
      }
    }
  };
  walk(src);
  return [...keys];
}

const HOSTILE = ['constructor', '__proto__', 'toString', '%', '%E0%A4%A', "'", '-1', '1e309', 'NaN', 'x'.repeat(300), '\u0000'];

test('fuzz: no GET route answers 500 to hostile path parameters or query values (as the owner)', async () => {
  const h = await harness();
  try {
    const { t } = await cast(h);
    const routes = buildRouter({ db: h.db, clock: () => h.now.value }).list().filter((r) => r.startsWith('GET '));
    const keys = queryKeys();
    assert.ok(routes.length > 150, `routes found: ${routes.length}`);
    assert.ok(keys.length > 40, `query keys found: ${keys.length}`);
    const failures: string[] = [];
    for (const r of routes) {
      const pattern = r.slice(4);
      for (const v of HOSTILE) {
        // a %-sequence goes on the wire as-is (that is the point); everything else is encoded as a client would
        const enc = v.startsWith('%') ? v : encodeURIComponent(v);
        const path = pattern.replace(/:[a-zA-Z_]+/g, enc);
        const qs = keys.map((k) => `${k}=${enc}`).join('&');
        for (const target of [path, `${path}?${qs}`]) {
          const res = await h.call(t.owner, 'GET', target);
          if (res.status >= 500) failures.push(`${res.status} GET ${target.slice(0, 160)} → ${JSON.stringify(res.body)?.slice(0, 200)}`);
        }
      }
    }
    assert.deepEqual(failures, [], `${failures.length} server errors:\n${failures.slice(0, 40).join('\n')}`);
  } finally { await h.close(); }
});

test('fuzz: no write route answers 500 to a body of the wrong shape (as the owner)', async () => {
  const h = await harness();
  try {
    const { t } = await cast(h);
    // routes that end the session or wipe / restore data are covered by their own suites (they would end the run early)
    const routes = buildRouter({ db: h.db, clock: () => h.now.value }).list()
      .filter((r) => !r.startsWith('GET ') && !/data-reset|logout|password|sessions|year-closing|backup/.test(r));
    assert.ok(routes.length > 250, `write routes found: ${routes.length}`);
    const bodies: unknown[] = [[], null, 'x', 0, { constructor: 'x', toString: 1, __proto__: { a: 1 } },
      { id: '%', amount: '1e309', date: 'x', items: 'x', rows: {}, employeeId: 'not-a-uuid' }];
    const failures: string[] = [];
    for (const r of routes) {
      const [method, pattern] = r.split(' ');
      const path = pattern.replace(/:[a-zA-Z_]+/g, '00000000-0000-0000-0000-000000000000');
      for (const b of bodies) {
        const res = await h.call(t.owner, method, path, b);
        if (res.status >= 500) failures.push(`${res.status} ${method} ${path} ${JSON.stringify(b)} → ${JSON.stringify(res.body)}`);
      }
    }
    assert.deepEqual(failures, [], `${failures.length} server errors:\n${failures.slice(0, 40).join('\n')}`);
  } finally { await h.close(); }
});
