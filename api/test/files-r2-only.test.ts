import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { harness, cast, regrantAppRole, type Harness } from './helpers.ts';
import { migrate } from '../src/migrate-core.ts';
import { R2Client } from '../src/lib/r2.ts';
import { setFileStorageForTests } from '../src/lib/files.ts';
import { clean } from '../src/lib/project-form-html.ts';

/**
 * POLICY (owner, 2026-12-12): Cloudflare R2 is the ONLY place file content lives. PostgreSQL keeps metadata and
 * references only — no bytea / large object / base64 text / data: URL / inline payload, no fallback to the database.
 *
 * This file is the acceptance test of that policy. Tests marked `todo` are the gaps found by the audit of 2026-12-12
 * (docs/db-split/r2-only-audit-2026-12-12.md): they RUN, and the runner reports them as failing todos without failing
 * CI. A gap is closed only when its test passes with `todo` removed — never by editing the assertion.
 * Storage: the same in-memory stand-in behind the real signed client as files-r2-workflows.test.ts.
 */

// ---------------------------------------------------------------- inventory (pinned: a NEW content column fails CI)
/** every bytea column that can hold file content today (sessions / partner_sessions token hashes are not content) */
const BYTEA_CONTENT = [
  'advance_requests.attachment', 'attendance_selfies.image', 'cash_attachments.attachment', 'cash_expenses.attachment',
  'cash_receipts.attachment', 'employee_documents.content', 'employees.photo', 'ex_unit_files.data',
  'lead_attachments.data', 'marketing_company_files.data', 'salary_adjustments.attachment', 'unit_sales.attachment',
  'wallet_attachments.content',
];
const TOKEN_HASHES = ['partner_sessions.token_hash', 'sessions.token_hash'];
/** text columns that hold base64 file content (049, 050, 076-era images, 088 listing photos) */
const BASE64_TEXT = ['brokerage_listing_photos.data', 'company_assets.data', 'developer_images.data', 'project_images.data'];
/** HTML columns whose sanitizer accepts <img src="data:…"> (images embedded in templates / frozen documents) */
const DATA_URL_HTML = ['app_doc_template_versions.html', 'app_doc_templates.draft_html', 'project_form_documents.html',
  'project_form_template_versions.html', 'project_form_templates.draft_html'];

// ---------------------------------------------------------------- storage stand-in
const objects = new Map<string, { data: Uint8Array; type: string; sha: string }>();
const fakeFetch = (async (url: string, init: RequestInit) => {
  const key = new URL(url).pathname; const hd = init.headers as Record<string, string>;
  if (init.method === 'PUT') {
    if (hd['if-none-match'] === '*' && objects.has(key)) return new Response(null, { status: 412 });
    objects.set(key, { data: new Uint8Array(init.body as Uint8Array), type: hd['content-type'], sha: hd['x-amz-meta-sha256'] });
    return new Response(null, { status: 200, headers: { etag: '"e"' } });
  }
  const o = objects.get(key);
  if (!o) return new Response(null, { status: 404 });
  if (init.method === 'HEAD') return new Response(null, { status: 200, headers: { 'content-length': String(o.data.length), 'content-type': o.type, 'x-amz-meta-sha256': o.sha } });
  return new Response(o.data as unknown as BodyInit, { status: 200, headers: { 'content-type': o.type } });
}) as unknown as typeof fetch;
const good = new R2Client({ accountId: 'a'.repeat(32), accessKeyId: 'AKID', secretAccessKey: 'SECRET', bucket: 'valunivo-files', jurisdiction: 'eu' }, fakeFetch);

let h: Harness; let c: Awaited<ReturnType<typeof cast>>;
before(async () => {
  h = await harness('2026-03-10T08:00:00Z'); c = await cast(h);
  await migrate(h.db); await regrantAppRole(h);
  setFileStorageForTests(good);
  await h.call(c.t.owner, 'POST', '/cash/adjustments', { cashbox: 'office', kind: 'opening', amount: 100_000, reason: 'رصيد افتتاحي' });
});
after(async () => { setFileStorageForTests(undefined); await h.close(); });

// synthetic bytes only
const tail = () => Buffer.from(`synthetic-${randomUUID()}`);
const jpg = () => Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), tail(), Buffer.alloc(200, 5), Buffer.from([0xff, 0xd9])]);
const heic = () => Buffer.concat([Buffer.from([0, 0, 0, 0x18]), Buffer.from('ftypheic', 'latin1'), tail(), Buffer.alloc(200, 1)]);
const gif = () => Buffer.concat([Buffer.from('GIF89a', 'latin1'), tail(), Buffer.alloc(200, 2)]);
const b64 = (b: Buffer) => b.toString('base64');

async function byteaColumns(): Promise<string[]> {
  return (await h.db.query<{ c: string }>(`SELECT c.relname || '.' || a.attname AS c FROM pg_attribute a JOIN pg_class c ON c.oid = a.attrelid
     WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p') AND a.attnum > 0 AND NOT a.attisdropped
       AND a.atttypid IN ('bytea'::regtype, 'oid'::regtype) ORDER BY 1`)).rows.map((r) => r.c);
}
const existing = async (cols: string[]) => {
  const out: string[] = [];
  for (const x of cols) {
    const [t, col] = x.split('.');
    if ((await h.db.query(`SELECT 1 FROM pg_attribute WHERE attrelid = to_regclass($1) AND attname = $2 AND NOT attisdropped`, [`public.${t}`, col])).rows.length) out.push(x);
  }
  return out;
};

// ================================================================== inventory
test('inventory: every column that can hold file content is known (a new one fails here)', async () => {
  assert.deepEqual(await byteaColumns(), [...BYTEA_CONTENT, ...TOKEN_HASHES].sort());
  assert.deepEqual(await existing(BASE64_TEXT), BASE64_TEXT, 'the base64 text columns');
  assert.deepEqual(await existing(DATA_URL_HTML), DATA_URL_HTML, 'the HTML columns');
  assert.equal(Number((await h.db.query(`SELECT count(*) FROM pg_largeobject_metadata`)).rows[0].count), 0, 'no large objects');
});

test('control: with R2 on, a JPEG receipt photo keeps no byte in Postgres and downloads intact', async () => {
  const p = jpg();
  const r = await h.call(c.t.owner, 'POST', '/cash/expenses', { cashbox: 'office', amount: 50, category: 'ضيافة', reason: 'بوفيه', beneficiary: 'محل', clientRef: randomUUID(), attachment: b64(p) });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  const x = (await h.db.query(`SELECT attachment, attachment_file_id FROM cash_expenses WHERE id = $1`, [r.body.expense.id])).rows[0];
  assert.equal(x.attachment, null);
  assert.ok(x.attachment_file_id);
  assert.deepEqual(Buffer.from((await h.call(c.t.owner, 'GET', `/cash/attachment/expense/${r.body.expense.id}`)).body.attachment, 'base64'), p);
});

// ================================================================== the gaps (todo until closed)
test('POLICY: no column can hold file content (only metadata / references; token hashes are not content)', { todo: 'R2-only: drop the legacy content columns (see the audit)' }, async () => {
  assert.deepEqual(await byteaColumns(), [...TOKEN_HASHES].sort(), 'only token hashes may be bytea');
  assert.deepEqual(await existing(BASE64_TEXT), [], 'no base64 text column');
});

for (const [name, bytes] of [['HEIC (iPhone)', heic], ['GIF', gif]] as const) {
  test(`a ${name} receipt photo goes to R2, never into cash_expenses.attachment`, { todo: 'storeAttachment sends only JPEG/PNG/WebP/PDF to R2; other accepted photos fall back to Postgres' }, async () => {
    const r = await h.call(c.t.owner, 'POST', '/cash/expenses', { cashbox: 'office', amount: 50, category: 'ضيافة', reason: 'بوفيه', beneficiary: 'محل', clientRef: randomUUID(), attachment: b64(bytes()) });
    assert.ok([201, 400].includes(r.status), JSON.stringify(r.body));
    if (r.status === 400) return;   // refusing the type is also within the policy
    const x = (await h.db.query(`SELECT attachment, attachment_file_id FROM cash_expenses WHERE id = $1`, [r.body.expense.id])).rows[0];
    assert.equal(x.attachment, null, 'no bytes in Postgres');
    assert.ok(x.attachment_file_id, 'an R2 reference');
  });
}

test('a wallet receipt goes to R2, never into wallet_attachments.content', { todo: 'wallet (102) always writes content bytea NOT NULL; no R2 path' }, async () => {
  const r = await h.call(c.t.e1, 'POST', '/wallet/transactions', { kind: 'debt_record', counterpartyId: c.ids.e2, amount: 100, category: 'food', description: 'غدا',
    attachment: { data: b64(jpg()), name: 'receipt.jpg' } });
  assert.ok([200, 201].includes(r.status), JSON.stringify(r.body));
  assert.equal(Number((await h.db.query(`SELECT count(*) FROM wallet_attachments WHERE content IS NOT NULL`)).rows[0].count), 0, 'no bytes in Postgres');
});

test('a custody-receipt form keeps no inline payload in employee_documents.content', { todo: 'forms.ts stores the form as an application/json document in content bytea' }, async () => {
  const data = { employeeName: 'موظف ١', employeeCode: 'E1', jobTitle: 'مستشار', department: '', directManager: 'مدير', receiptDate: '2026-03-10',
    phoneBrand: 'Samsung', imei: '356789012345678', lineNumber: '01001234567', condition: 'new', conditionOther: '', accessories: ['charger'],
    accessoriesOther: '', signEmployeeName: '', signDate: '2026-03-10', custodianName: 'IT', hrName: 'HR' };
  const r = await h.call(c.t.hr, 'POST', '/forms/custody-receipts', { employeeId: c.ids.e1, data });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  assert.equal(Number((await h.db.query(`SELECT count(*) FROM employee_documents WHERE content IS NOT NULL`)).rows[0].count), 0, 'no inline payload');
});

test('template / document HTML cannot carry an embedded image (data: URL)', { todo: 'project-form-html sanitizer allows only data: images; they must be R2 references' }, async () => {
  const png = Buffer.concat([Buffer.from('\x89PNG\r\n\x1a\n', 'latin1'), Buffer.alloc(32, 1)]).toString('base64');
  const out = clean(`<p>شعار</p><img src="data:image/png;base64,${png}" alt="logo">`);
  assert.doesNotMatch(out, /data:image\//, 'no data: image survives the sanitizer');
});

test('R2 not configured: an upload is refused (503) and nothing is written to Postgres', { todo: 'storeFile returns null without R2 and every route then writes the bytes to its bytea / text column' }, async () => {
  setFileStorageForTests(null);
  try {
    const before = (await h.db.query(`SELECT data, data_file_id FROM company_assets WHERE key = 'logo'`)).rows[0] ?? null;
    const r = await h.call(c.t.owner, 'PUT', '/company/logo', { mime: 'image/jpeg', image: b64(jpg()) });
    assert.equal(r.status, 503, JSON.stringify(r.body));
    assert.deepEqual((await h.db.query(`SELECT data, data_file_id FROM company_assets WHERE key = 'logo'`)).rows[0] ?? null, before, 'unchanged');
  } finally { setFileStorageForTests(good); }
});
