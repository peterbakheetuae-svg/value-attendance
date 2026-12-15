import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { randomBytes } from 'node:crypto';
import { harness, cast, type Harness } from './helpers.ts';
import { createDb } from '../src/db.ts';
import { R2Client } from '../src/lib/r2.ts';
import { backupDatabase, decrypt, backupKey, restoreAndVerify, collectFacts, compareFacts, dailyKey, monthlyKey, manifestKey } from '../src/split/backup.ts';
import { tables, tableInfo, digest } from '../src/split/tool.ts';

/**
 * The daily backup to R2, outside Neon: one database per run, a consistent snapshot (pg_dump --snapshot) with every
 * table's exact count and content digest recorded in that same snapshot, AES-256-GCM, written once (never overwritten),
 * read back; the restore drill restores it into an EMPTY database and every table and sequence must equal the manifest.
 * R2 is an in-memory stand-in behind the real client (signed requests, real status codes).
 */
const ADMIN = process.env.TEST_PG_URL ?? 'postgres://postgres:dev@127.0.0.1:5433/postgres';
const urlOf = (n: string, user?: string, pass?: string) => {
  const u = new URL(ADMIN); u.pathname = '/' + n;
  if (user) { u.username = user; u.password = pass ?? ''; }
  return u.toString();
};
const BUCKET = 'valunivo-db-backups';
const objects = new Map<string, Uint8Array>();
const fakeFetch = (async (url: string, init: RequestInit) => {
  const key = decodeURIComponent(new URL(url).pathname);
  const h = init.headers as Record<string, string>;
  assert.match(h.authorization, /^AWS4-HMAC-SHA256 /);
  if (init.method === 'DELETE') assert.fail('a backup never deletes');
  if (init.method === 'PUT') {
    if (h['if-none-match'] === '*' && objects.has(key)) return new Response('<Error><Code>PreconditionFailed</Code></Error>', { status: 412 });
    objects.set(key, new Uint8Array(init.body as Uint8Array));
    return new Response(null, { status: 200 });
  }
  const o = objects.get(key);
  if (!o) return new Response(null, { status: 404 });
  if (init.method === 'HEAD') {
    const { createHash } = await import('node:crypto');
    return new Response(null, { status: 200, headers: { 'content-length': String(o.byteLength), 'x-amz-meta-sha256': createHash('sha256').update(o).digest('hex') } });
  }
  return new Response(o as unknown as BodyInit, { status: 200 });
}) as unknown as typeof fetch;
const r2 = new R2Client({ accountId: 'a'.repeat(32), accessKeyId: 'AKID', secretAccessKey: 'SECRET', bucket: BUCKET, jurisdiction: 'eu' }, fakeFetch);
const KEY_B64 = randomBytes(32).toString('base64');
const at = (k: string) => `/${BUCKET}/${k}`;

let h: Harness;
const created: string[] = [];
const RO_ROLE = 'bk_ro_' + randomBytes(3).toString('hex'); const RO_PASS = randomBytes(12).toString('hex');
const freshDb = async () => {
  const n = 'bk_restore_' + randomBytes(4).toString('hex');
  const a = createDb(ADMIN, 1); await a.query(`CREATE DATABASE ${n}`); await a.end();
  created.push(n); return n;
};
before(async () => {
  h = await harness('2026-03-10T08:00:00Z', { migrationsExcept: [] }); await cast(h);
  // the backup's own login: read-only (pg_read_all_data), no admin attribute — what the owner creates in each database
  const a = createDb(ADMIN, 1);
  await a.query(`CREATE ROLE ${RO_ROLE} LOGIN PASSWORD '${RO_PASS}' NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS NOREPLICATION`);
  await a.query(`GRANT pg_read_all_data TO ${RO_ROLE}`);
  await a.end();
});
after(async () => {
  const a = createDb(ADMIN, 1);
  for (const n of created) await a.query(`DROP DATABASE IF EXISTS ${n} WITH (FORCE)`);
  await a.query(`DROP ROLE IF EXISTS ${RO_ROLE}`);
  await a.end();
  await h.close();
});

test('no key, no backup: it never leaves unencrypted', () => {
  assert.throws(() => backupKey(''), /never leaves unencrypted/);
});

test('the read-only backup login can read everything and change nothing', async () => {
  const ro = createDb(urlOf(h.dbName, RO_ROLE, RO_PASS), 1);
  try {
    assert.ok((await ro.query(`SELECT count(*)::int n FROM employees`)).rows[0].n > 0);
    await assert.rejects(ro.query(`UPDATE employees SET id = id`), /permission denied/);
    await assert.rejects(ro.query(`CREATE TABLE public.x_ro(i int)`), /permission denied/);
  } finally { await ro.end(); }
});

let dayKey = '';
test('backup with the read-only login → R2: encrypted, consistent facts in the manifest, written once, monthly copy', async () => {
  const now = new Date('2026-12-01T01:17:00Z');
  const r = await backupDatabase({ label: 'finance', url: urlOf(h.dbName, RO_ROLE, RO_PASS), r2, key: backupKey(KEY_B64), now });
  dayKey = r.key;
  assert.equal(r.key, 'backups/daily/finance/2026/12/20261201-dump');
  assert.equal(r.key, dailyKey('finance', now));
  assert.equal(r.monthly, monthlyKey('finance', now));
  assert.equal(r.reused, false);
  for (const k of [r.key, manifestKey(r.key), r.monthly!, manifestKey(r.monthly!)]) assert.ok(objects.has(at(k)), k);
  const sealed = Buffer.from(objects.get(at(r.key))!);
  assert.ok(!sealed.includes(Buffer.from('employees')), 'nothing readable in the stored object');
  assert.throws(() => decrypt(sealed, randomBytes(32)), 'a wrong key opens nothing');
  const manifest = JSON.parse(Buffer.from(objects.get(at(manifestKey(r.key)))!).toString('utf8'));
  assert.equal(manifest.sha256, r.sha256);
  assert.ok(!JSON.stringify(manifest).includes('@'), 'the manifest holds counts and digests, never a row or an e-mail');
  // the facts in the manifest are the database's own, table by table (same session)
  const d = createDb(urlOf(h.dbName), 1); let live; try { live = await collectFacts(d); } finally { await d.end(); }
  assert.deepEqual(compareFacts(manifest.facts, live), []);
  assert.ok(r.tables > 10 && r.rows > 0);
});

test('a second run the same day reuses that day\'s object (no second dump, nothing overwritten); the next day is a new object, the monthly copy stays the first', async () => {
  const before = objects.size;
  const again = await backupDatabase({ label: 'finance', url: urlOf(h.dbName, RO_ROLE, RO_PASS), r2, key: backupKey(KEY_B64), now: new Date('2026-12-01T09:00:00Z') });
  assert.equal(again.reused, true);
  assert.equal(again.key, dayKey);
  assert.equal(objects.size, before);
  const next = await backupDatabase({ label: 'finance', url: urlOf(h.dbName, RO_ROLE, RO_PASS), r2, key: backupKey(KEY_B64), now: new Date('2026-12-02T01:17:00Z') });
  assert.equal(next.key, 'backups/daily/finance/2026/12/20261202-dump');
  assert.equal(next.monthly, null, 'December already has its monthly copy');
});

test('restore drill: the backup restored into an EMPTY database gives back every table and sequence exactly', async () => {
  const target = await freshDb();
  const r = await restoreAndVerify({ r2, key: backupKey(KEY_B64), dumpKey: dayKey, targetUrl: urlOf(target) });
  assert.deepEqual(r.diffs, []);
  assert.ok(r.tables > 10 && r.rows > 0 && r.sequences >= 0);
  // independent check, the existing split tool's own per-table digest: same tables, same content
  const src = createDb(urlOf(h.dbName), 1); const dst = createDb(urlOf(target), 1);
  try {
    const names = await tables(src);
    assert.deepEqual(await tables(dst), names);
    for (const t of names) assert.deepEqual(await digest(dst, await tableInfo(dst, t)), await digest(src, await tableInfo(src, t)), t);
  } finally { await src.end(); await dst.end(); }
});

test('restore drill refuses a database that is not empty, and a backup changed by one byte', async () => {
  const target = await freshDb();
  const t = createDb(urlOf(target), 1); await t.query(`CREATE TABLE public.something(i int)`); await t.end();
  await assert.rejects(restoreAndVerify({ r2, key: backupKey(KEY_B64), dumpKey: dayKey, targetUrl: urlOf(target) }), /not empty/);
  // a changed byte: the SHA-256 check refuses it before anything is restored
  const k = at(dayKey); const orig = objects.get(k)!; const bad = new Uint8Array(orig); bad[bad.length - 1] ^= 1; objects.set(k, bad);
  try {
    const empty = await freshDb();
    await assert.rejects(restoreAndVerify({ r2, key: backupKey(KEY_B64), dumpKey: dayKey, targetUrl: urlOf(empty) }), /integrity/);
  } finally { objects.set(k, orig); }
});

test('the owner\'s tool still opens a backup by hand (backup-open.mjs → pg_restore --list)', () => {
  const dir = mkdtempSync(join(tmpdir(), 'bk-'));
  try {
    writeFileSync(join(dir, 'x-dump'), objects.get(at(dayKey))!);
    execFileSync(process.execPath, [new URL('../../tools/split/backup-open.mjs', import.meta.url).pathname, join(dir, 'x-dump'), join(dir, 'x.dump')],
      { env: { ...process.env, BACKUP_ENCRYPTION_KEY: KEY_B64 }, stdio: 'pipe' });
    const list = execFileSync(process.env.PG_RESTORE ?? 'pg_restore', ['--list', join(dir, 'x.dump')]).toString('utf8');
    assert.match(list, /TABLE DATA public employees/);
  } finally { rmSync(dir, { recursive: true, force: true }); }
});
