import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { harness, cast, regrantAppRole, type Harness } from './helpers.ts';
import { migrate } from '../src/migrate-core.ts';
import { R2Client } from '../src/lib/r2.ts';
import { setFileStorageForTests, fileHealth } from '../src/lib/files.ts';
import { plan, copy, verify, switchDry, columnsMatchRegistry, decodeInline, INLINE_COLUMNS } from '../src/lib/files-backfill.ts';

/**
 * Proposed 124: the files still in PostgreSQL copied to R2 (in-memory stand-in behind the real signed client), checked
 * by SHA-256 against a fresh download, with the business rows never touched — the originals stay until approval.
 */
const objects = new Map<string, { data: Uint8Array; type: string; sha: string }>();
const fakeFetch = (async (url: string, init: RequestInit) => {
  const key = new URL(url).pathname;
  const h = init.headers as Record<string, string>;
  if (init.method === 'PUT') {
    objects.set(key, { data: new Uint8Array(init.body as Uint8Array), type: h['content-type'], sha: h['x-amz-meta-sha256'] });
    return new Response(null, { status: 200, headers: { etag: '"e"' } });
  }
  const o = objects.get(key);
  if (!o) return new Response(null, { status: 404 });
  if (init.method === 'HEAD') return new Response(null, { status: 200, headers: { 'content-length': String(o.data.length), 'content-type': o.type, 'x-amz-meta-sha256': o.sha } });
  if (init.method === 'GET') return new Response(o.data as unknown as BodyInit, { status: 200, headers: { 'content-type': o.type } });
  return new Response(null, { status: 405 });
}) as unknown as typeof fetch;
const r2 = () => new R2Client({ accountId: 'a'.repeat(32), accessKeyId: 'AKID', secretAccessKey: 'SECRET', bucket: 'valunivo-files', jurisdiction: 'eu' }, fakeFetch);
const sha = (b: Buffer) => createHash('sha256').update(b).digest('hex');
const pdf = (n: number, fill = 7) => Buffer.concat([Buffer.from('%PDF-1.4 '), Buffer.alloc(n, fill)]);
const png = Buffer.concat([Buffer.from('\x89PNG\r\n\x1a\n', 'latin1'), Buffer.alloc(64, 3)]);

let h: Harness; let c: Awaited<ReturnType<typeof cast>>; let pid: string; let channel: string;
before(async () => {
  h = await harness('2026-11-25T08:00:00Z'); c = await cast(h);
  await migrate(h.db); await regrantAppRole(h);
  await h.db.query(readFileSync(join(import.meta.dirname, '..', '..', 'db', 'proposed', '124_file_backfill.sql'), 'utf8'));
  await h.db.query(readFileSync(join(import.meta.dirname, '..', '..', 'db', 'proposed', '124_file_backfill.sql'), 'utf8'));   // re-runnable
  await h.db.query(`UPDATE employees SET position_key = 'admin_officer' WHERE id = $1`, [c.ids.acc]);
  pid = (await h.call(c.t.owner, 'POST', '/exclusive/projects', { name: 'مشروع الملفات', ownerName: 'أ. سامي', ownerPhone: '0100' })).body.project.id;
  channel = (await h.call(c.t.acc, 'GET', '/leads/meta')).body.channels[0].id;
});
after(async () => { setFileStorageForTests(undefined); await h.close(); });

test('the 16 columns are exactly the categories of file_is_referenced; base64 and bytea decode alike', () => {
  assert.equal(INLINE_COLUMNS.length, 16);
  assert.ok(columnsMatchRegistry());
  const b = pdf(20);
  assert.deepEqual(decodeInline(b), b);
  assert.deepEqual(decodeInline(b.toString('base64')), b);
  assert.deepEqual(decodeInline(`data:application/pdf;base64,${b.toString('base64')}`), b);
  assert.equal(decodeInline('not base64 !!'), null);
  assert.equal(decodeInline(null), null);
});

test('plan → copy → verify → switch-dry: rows untouched, SHA-256 matched by a fresh download, changes and losses caught', async () => {
  // files written while R2 was off: their bytes are in PostgreSQL (the situation of production today)
  setFileStorageForTests(null);
  const l = (await h.call(c.t.acc, 'POST', '/leads', { fullName: 'عميل قديم', phone: '01030000901', projectId: pid, channelId: channel, assignees: [c.ids.e2] })).body.lead;
  const files = [pdf(300, 1), pdf(400, 2), pdf(500, 3)];
  const ids: string[] = [];
  for (const [i, f] of files.entries()) {
    const up = await h.call(c.t.e2, 'POST', `/leads/${l.id}/attachments`, { fileName: `f${i}.pdf`, data: f.toString('base64') });
    assert.equal(up.status, 201, JSON.stringify(up.body));
    ids.push(up.body.attachment.id);
  }
  // a legacy format R2 does not accept: stays in PostgreSQL, reported
  const odd = (await h.call(c.t.e2, 'POST', `/leads/${l.id}/attachments`, { fileName: 'odd.txt', data: Buffer.from('plain text file').toString('base64') }));
  const oddId = odd.status === 201 ? odd.body.attachment.id as string : null;
  // a text (base64) column: the company logo
  await h.db.query(`INSERT INTO company_assets (key, mime, data) VALUES ('logo', 'image/png', $1)
                    ON CONFLICT (key) DO UPDATE SET data = EXCLUDED.data, data_file_id = NULL`, [png.toString('base64')]);
  const before = (await h.db.query(`SELECT id, md5(data) AS m FROM lead_attachments WHERE id = ANY($1::uuid[]) ORDER BY id`, [ids])).rows;

  setFileStorageForTests(r2());
  const p0 = Object.fromEntries((await plan(h.db)).map((r) => [r.table, r]));
  assert.equal(p0.lead_attachments.inline, oddId ? 4 : 3);
  assert.equal(p0.lead_attachments.copied, 0);
  assert.equal(p0.company_assets.inline, 1);

  const r = await copy(h.db);
  assert.equal(r.failed.length, 0, JSON.stringify(r.failed));
  assert.equal(r.copied, 4, 'three PDFs and the PNG logo');
  if (oddId) assert.deepEqual(r.skipped.map((s) => s.reason), ['unsupported_format']);
  assert.equal((await copy(h.db)).copied, 0, 'a second copy does nothing');

  // nothing in the business rows changed: bytes still there, no link
  const after1 = (await h.db.query(`SELECT id, md5(data) AS m, data_file_id FROM lead_attachments WHERE id = ANY($1::uuid[]) ORDER BY id`, [ids])).rows;
  assert.deepEqual(after1.map((x) => ({ id: x.id, m: x.m })), before);
  assert.ok(after1.every((x) => x.data_file_id === null));
  const fb = (await h.db.query(`SELECT b.*, f.status, f.ref_count, f.sha256 AS fsha FROM file_backfill b JOIN file_objects f ON f.id = b.file_id ORDER BY b.copied_at`)).rows;
  assert.equal(fb.length, 4);
  assert.ok(fb.every((x) => x.status === 'verified' && x.ref_count === 0 && x.sha256 === x.fsha));
  assert.ok(fb.some((x) => x.table_name === 'company_assets' && x.sha256 === sha(png)));
  assert.equal(objects.size >= 4, true);

  // copies waiting for approval are not "never linked" problems
  // (test only: ageing a record past the 1-hour mark — 091 forbids changing verified_at, so its guard is lifted here)
  await h.db.tx(async (q) => {
    await q.query(`ALTER TABLE file_objects DISABLE TRIGGER USER`);
    await q.query(`UPDATE file_objects SET verified_at = now() - interval '2 hours' WHERE id = ANY($1::uuid[])`, [fb.map((x) => x.file_id)]);
    await q.query(`ALTER TABLE file_objects ENABLE TRIGGER USER`);
  });
  const health = await fileHealth(h.db) as any;
  assert.equal(health.counts.neverLinked, 0, JSON.stringify(health));

  let v = await verify(h.db);
  assert.equal(v.tally.match, 4, JSON.stringify(v));
  assert.equal(v.problems.length, 0);

  // bytes changed after the copy (an attachment, the logo) → row_changed; the object lost in R2 → r2_missing; a row
  // gone → row_gone
  await h.db.query(`UPDATE lead_attachments SET data = $2 WHERE id = $1`, [ids[1], pdf(301, 9)]);
  const png2 = Buffer.concat([Buffer.from('\x89PNG\r\n\x1a\n', 'latin1'), Buffer.alloc(80, 4)]);
  await h.db.query(`UPDATE company_assets SET data = $1 WHERE key = 'logo'`, [png2.toString('base64')]);
  const lost = fb.find((x) => x.table_name === 'lead_attachments' && x.row_key.id === ids[0])!;
  const key = (await h.db.query(`SELECT object_key FROM file_objects WHERE id = $1`, [lost.file_id])).rows[0].object_key;
  for (const k of [...objects.keys()]) if (k.endsWith(key)) objects.delete(k);
  await h.db.query(`DELETE FROM lead_attachments WHERE id = $1`, [ids[2]]).catch(() => undefined);   // may be refused (kept)
  const gone = !(await h.db.query(`SELECT 1 FROM lead_attachments WHERE id = $1`, [ids[2]])).rowCount;
  v = await verify(h.db);
  const by = Object.fromEntries(v.problems.map((p) => [(p.key as any).id ?? (p.key as any).key, p.verdict]));
  assert.equal(by.logo, 'row_changed');
  assert.equal(by[ids[0]], 'r2_missing');
  assert.equal(by[ids[1]], 'row_changed');
  if (gone) assert.equal(by[ids[2]], 'row_gone');
  assert.equal(v.tally.match, gone ? 0 : 1, JSON.stringify(v));

  const d = Object.fromEntries((await switchDry(h.db)).map((x) => [x.table, x]));
  assert.equal(d.company_assets.ready, 0);
  assert.deepEqual(d.company_assets.blocked, { row_changed: 1 });
  assert.equal(d.lead_attachments.ready, gone ? 0 : 1);
  assert.equal(d.lead_attachments.blocked.r2_missing, 1);
  assert.equal(d.lead_attachments.blocked.row_changed, 1);
  // switch-dry changed nothing
  assert.equal((await h.db.query(`SELECT count(*)::int AS n FROM lead_attachments WHERE data_file_id IS NOT NULL AND id = ANY($1::uuid[])`, [ids])).rows[0].n, 0);
  assert.equal((await h.db.query(`SELECT count(*)::int AS n FROM company_assets WHERE data IS NOT NULL`)).rows[0].n, 1);
});

