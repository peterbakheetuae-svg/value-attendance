import { execFile, execFileSync } from 'node:child_process';
import { createCipheriv, createDecipheriv, createHash, randomBytes } from 'node:crypto';
import { promisify } from 'node:util';
import pg from 'pg';
import type { R2Client } from '../lib/r2.ts';

/**
 * The daily full backup of each database to Cloudflare R2, outside Neon (plan «خطة تقسيم فاليو نيفو», «ضمانات عدم المسح»).
 *
 * One database per run (each of the four is backed up on its own: one failing never stops the others):
 *   1. a REPEATABLE READ, READ ONLY transaction exports its snapshot and records, IN THAT SNAPSHOT, every table's exact
 *      row count and a content digest, and every sequence's value (the «facts»);
 *   2. pg_dump --snapshot dumps exactly that snapshot (custom format, compressed, no owners, no grants);
 *   3. AES-256-GCM with BACKUP_ENCRYPTION_KEY (nothing leaves unencrypted), one R2 object written only if its key is free
 *      (never overwritten), read back and checked against its SHA-256; next to it a manifest (sizes, SHA-256, the facts —
 *      counts and digests only, never a row);
 *   4. the restore drill (restoreAndVerify) opens it, restores it into an EMPTY database and recomputes the facts there:
 *      every table and sequence must match the manifest exactly.
 *
 * Keys (retention is the bucket's lifecycle rules on these prefixes — this code never deletes or replaces anything):
 *   backups/daily/<label>/<yyyy>/<mm>/<yyyymmdd>-dump (+ -manifest)    one per day: a second run that day reuses it
 *   backups/monthly/<label>/<yyyy>-<mm>-dump (+ -manifest)             the month's first successful backup
 *
 * The connection string should be a READ-ONLY role (pg_read_all_data, nothing else) on the database's DIRECT host (not the
 * pooler: the exported snapshot is shared with pg_dump's own connection). It is never printed.
 *
 * Encrypted file layout: "VALUNIVO-DB-BACKUP-1\n" | iv (12) | auth tag (16) | ciphertext — opened by tools/split/backup-open.mjs.
 */
export const MAGIC = Buffer.from('VALUNIVO-DB-BACKUP-1\n', 'utf8');
export const LABELS = ['single', 'core', 'crm', 'finance', 'realestate'] as const;
export type Label = typeof LABELS[number];

export function backupKey(raw = process.env.BACKUP_ENCRYPTION_KEY ?? ''): Buffer {
  const k = Buffer.from(raw, 'base64');
  if (k.length !== 32) throw new Error('BACKUP_ENCRYPTION_KEY (32 bytes, base64) is required: a backup never leaves unencrypted');
  return k;
}

export function encrypt(plain: Buffer, key: Buffer): Buffer {
  const iv = randomBytes(12);
  const c = createCipheriv('aes-256-gcm', key, iv);
  const ct = Buffer.concat([c.update(plain), c.final()]);
  return Buffer.concat([MAGIC, iv, c.getAuthTag(), ct]);
}

export function decrypt(sealed: Buffer, key: Buffer): Buffer {
  if (!sealed.subarray(0, MAGIC.length).equals(MAGIC)) throw new Error('not a VALUNIVO database backup');
  const b = sealed.subarray(MAGIC.length);
  const d = createDecipheriv('aes-256-gcm', key, b.subarray(0, 12));
  d.setAuthTag(b.subarray(12, 28));
  return Buffer.concat([d.update(b.subarray(28)), d.final()]);
}

const sha256 = (b: Uint8Array) => createHash('sha256').update(b).digest('hex');
const two = (n: number) => String(n).padStart(2, '0');
const hide = (s: string) => s.replace(/postgres(ql)?:\/\/\S+/g, '<url>');

export function dailyKey(label: Label, now: Date): string {
  const y = now.getUTCFullYear(), m = two(now.getUTCMonth() + 1), d = two(now.getUTCDate());
  return `backups/daily/${label}/${y}/${m}/${y}${m}${d}-dump`;
}
export function monthlyKey(label: Label, now: Date): string {
  return `backups/monthly/${label}/${now.getUTCFullYear()}-${two(now.getUTCMonth() + 1)}-dump`;
}
export const manifestKey = (dumpKey: string) => `${dumpKey.replace(/-dump$/, '')}-manifest`;

// ------------------------------------------------------------------ facts: what the restore must give back, exactly

export interface TableFact { table: string; rows: number; digest: string }
export interface Facts { tables: TableFact[]; sequences: { name: string; value: string | null }[] }

/** the same text form of every value on both sides (a restore into a database with other defaults gives the same digests) */
const CANONICAL = [`SET TimeZone = 'UTC'`, `SET DateStyle = 'ISO, YMD'`, `SET IntervalStyle = 'postgres'`, `SET extra_float_digits = 3`, `SET bytea_output = 'hex'`];

type Q = { query: (sql: string, v?: unknown[]) => Promise<{ rows: any[] }> };
const ident = (s: string) => `"${s.replace(/"/g, '""')}"`;

/**
 * Exact row count and an order-independent content digest of every table in public, and every sequence's value.
 * A digest is md5 over the sorted md5s of the rows' text form: equal digests = the same rows, whatever their physical order.
 */
export async function collectFacts(q: Q): Promise<Facts> {
  for (const s of CANONICAL) await q.query(s);
  const names = (await q.query(`SELECT c.relname AS t FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
      WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p') ORDER BY 1`)).rows.map((r) => String(r.t));
  const tables: TableFact[] = [];
  for (const t of names) {
    const r = (await q.query(`SELECT count(*)::bigint AS n, md5(coalesce(string_agg(h, ',' ORDER BY h), '')) AS d
        FROM (SELECT md5(x::text) AS h FROM public.${ident(t)} x) s`)).rows[0];
    tables.push({ table: t, rows: Number(r.n), digest: String(r.d) });
  }
  const sequences = (await q.query(`SELECT schemaname || '.' || sequencename AS name, last_value::text AS value
      FROM pg_sequences WHERE schemaname = 'public' ORDER BY 1`)).rows.map((r) => ({ name: String(r.name), value: r.value ?? null }));
  return { tables, sequences };
}

export interface FactDiff { kind: 'table' | 'sequence'; name: string; expected: string; actual: string }
export function compareFacts(expected: Facts, actual: Facts): FactDiff[] {
  const out: FactDiff[] = [];
  const at = new Map(actual.tables.map((t) => [t.table, t]));
  for (const e of expected.tables) {
    const a = at.get(e.table);
    if (!a) out.push({ kind: 'table', name: e.table, expected: `${e.rows} rows`, actual: 'missing' });
    else if (a.rows !== e.rows || a.digest !== e.digest) out.push({ kind: 'table', name: e.table, expected: `${e.rows} rows ${e.digest}`, actual: `${a.rows} rows ${a.digest}` });
    at.delete(e.table);
  }
  for (const extra of at.keys()) out.push({ kind: 'table', name: extra, expected: 'absent', actual: 'present' });
  const as = new Map(actual.sequences.map((s) => [s.name, s.value]));
  for (const s of expected.sequences) {
    if (!as.has(s.name)) out.push({ kind: 'sequence', name: s.name, expected: String(s.value), actual: 'missing' });
    else if (as.get(s.name) !== s.value) out.push({ kind: 'sequence', name: s.name, expected: String(s.value), actual: String(as.get(s.name)) });
  }
  return out;
}

// ------------------------------------------------------------------ backup

export interface Manifest {
  version: 2; label: Label; object: string; createdAt: string; bytes: number; sha256: string; dumpBytes: number;
  serverVersion: string; format: string; facts: Facts;
}
export interface BackupResult { label: Label; key: string; bytes: number; sha256: string; tables: number; rows: number; reused: boolean; monthly: string | null }

const run = promisify(execFile);

/** dumps one database, encrypts, uploads, reads back and checks; a second run the same day reuses that day's object */
export async function backupDatabase(p: { label: Label; url: string; r2: R2Client; key: Buffer; now?: Date; pgDump?: string; timeoutMs?: number }): Promise<BackupResult> {
  const now = p.now ?? new Date();
  const key = dailyKey(p.label, now);
  const timeout = p.timeoutMs ?? 300_000;
  const existing = await p.r2.head(key);
  if (existing) {
    const m = await readManifest(p.r2, key);
    if (m.sha256 !== existing.sha256) throw new Error(`backup ${p.label}: today's object and its manifest disagree`);
    return { label: p.label, key, bytes: m.bytes, sha256: m.sha256, tables: m.facts.tables.length, rows: m.facts.tables.reduce((a, t) => a + t.rows, 0), reused: true, monthly: null };
  }
  // 1-2. one snapshot for the facts and for pg_dump
  const c = new pg.Client({ connectionString: p.url });
  let dump: Buffer; let facts: Facts; let serverVersion: string;
  try {
    await c.connect();
    serverVersion = String((await c.query(`SHOW server_version`)).rows[0].server_version);
    await c.query(`BEGIN ISOLATION LEVEL REPEATABLE READ, READ ONLY`);
    const snapshot = String((await c.query(`SELECT pg_export_snapshot() AS s`)).rows[0].s);
    facts = await collectFacts(c);
    try {
      const out = await run(p.pgDump ?? process.env.PG_DUMP ?? 'pg_dump',
        ['--format=custom', '--compress=6', '--no-owner', '--no-privileges', `--snapshot=${snapshot}`, '--dbname', p.url],
        { encoding: 'buffer', maxBuffer: 4 * 1024 * 1024 * 1024 });
      dump = out.stdout as Buffer;
    } catch (e: any) {
      const msg = String(e?.stderr ?? e?.message ?? '').split('\n').find((l) => /error/i.test(l)) ?? 'pg_dump failed';
      throw new Error(`backup ${p.label}: ${hide(msg)}`);
    }
    await c.query('COMMIT');
  } catch (e: any) {
    throw new Error(hide(String(e?.message ?? e)));
  } finally { await c.end().catch(() => undefined); }
  // 3. encrypt, write once, read back
  const sealed = encrypt(dump, p.key);
  const sum = sha256(sealed);
  await p.r2.put(key, sealed, 'application/octet-stream', sum, timeout);
  const back = await p.r2.get(key, sum, timeout);   // throws on a SHA-256 mismatch
  if (!back || back.data.byteLength !== sealed.byteLength) throw new Error(`backup ${p.label}: the stored copy does not match`);
  const manifest: Manifest = {
    version: 2, label: p.label, object: key, createdAt: now.toISOString(), bytes: sealed.byteLength, sha256: sum, dumpBytes: dump.byteLength,
    serverVersion, format: 'pg_dump custom (--snapshot), AES-256-GCM (tools/split/backup-open.mjs)', facts,
  };
  await putJson(p.r2, manifestKey(key), manifest);
  // the month's first backup is also kept as the monthly copy (longer retention)
  let monthly: string | null = null;
  const mk = monthlyKey(p.label, now);
  if (!(await p.r2.head(mk))) {
    await p.r2.put(mk, sealed, 'application/octet-stream', sum, timeout);
    await putJson(p.r2, manifestKey(mk), { ...manifest, object: mk });
    monthly = mk;
  }
  return { label: p.label, key, bytes: sealed.byteLength, sha256: sum, tables: facts.tables.length, rows: facts.tables.reduce((a, t) => a + t.rows, 0), reused: false, monthly };
}

async function putJson(r2: R2Client, key: string, v: unknown) {
  const b = Buffer.from(JSON.stringify(v, null, 2));
  await r2.put(key, b, 'application/json', sha256(b));
}

export async function readManifest(r2: R2Client, dumpKey: string): Promise<Manifest> {
  const got = await r2.get(manifestKey(dumpKey));
  if (!got) throw new Error(`no manifest for ${dumpKey}`);
  const m = JSON.parse(Buffer.from(got.data).toString('utf8')) as Manifest;
  if (m.version !== 2 || !m.facts?.tables) throw new Error(`unexpected manifest for ${dumpKey}`);
  return m;
}

// ------------------------------------------------------------------ restore drill

/**
 * A pg_restore script for an EMPTY database on a managed server: session settings an older server does not know and
 * statements only an extension's owner may run (COMMENT ON EXTENSION) are left out — they change no table or row.
 */
export function restoreScript(sql: string): string {
  return sql.replace(/^SET transaction_timeout = 0;\r?\n/m, '').replace(/^COMMENT ON EXTENSION .*;\r?\n/gm, '');
}

export interface RestoreResult { key: string; tables: number; rows: number; sequences: number; diffs: FactDiff[] }

/**
 * Downloads a backup (SHA-256 checked), opens it (AES-GCM: a changed byte or a wrong key fails), restores it into the
 * EMPTY database at targetUrl in one transaction, and compares every table and sequence with the manifest.
 */
export async function restoreAndVerify(p: { r2: R2Client; key: Buffer; dumpKey: string; targetUrl: string; timeoutMs?: number }): Promise<RestoreResult> {
  const m = await readManifest(p.r2, p.dumpKey);
  const got = await p.r2.get(p.dumpKey, m.sha256, p.timeoutMs ?? 300_000);
  if (!got) throw new Error(`backup ${p.dumpKey} not found`);
  const dump = decrypt(Buffer.from(got.data), p.key);
  const t = new pg.Client({ connectionString: p.targetUrl });
  await t.connect();
  try {
    const used = Number((await t.query(`SELECT count(*) AS n FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'public' AND c.relkind IN ('r','p')`)).rows[0].n);
    if (used) throw new Error(`restore target is not empty (${used} tables): a drill only restores into an empty database`);
  } finally { await t.end(); }
  const sql = execFileSync(process.env.PG_RESTORE ?? 'pg_restore', ['--no-owner', '--no-privileges', '-f', '-'], { input: dump, maxBuffer: 2 * 1024 * 1024 * 1024 }).toString('utf8');
  try {
    execFileSync(process.env.PSQL ?? 'psql', ['--no-psqlrc', '-v', 'ON_ERROR_STOP=1', '--single-transaction', '--quiet', '--dbname', p.targetUrl],
      { input: restoreScript(sql), stdio: ['pipe', 'pipe', 'pipe'], maxBuffer: 2 * 1024 * 1024 * 1024 });
  } catch (e: any) {
    const msg = String(e?.stderr ?? e?.message ?? '').split('\n').filter((l) => /ERROR/.test(l)).slice(0, 3).join(' | ') || 'psql failed';
    throw new Error(`restore ${p.dumpKey}: ${hide(msg)}`);
  }
  const v = new pg.Client({ connectionString: p.targetUrl });
  await v.connect();
  let actual: Facts;
  try { actual = await collectFacts(v); } finally { await v.end(); }
  return {
    key: p.dumpKey, tables: actual.tables.length, rows: actual.tables.reduce((a, x) => a + x.rows, 0), sequences: actual.sequences.length,
    diffs: compareFacts(m.facts, actual),
  };
}
