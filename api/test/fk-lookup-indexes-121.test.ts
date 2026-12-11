import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { harness } from './helpers.ts';
import { MIGRATIONS_DIR } from '../src/migrate-core.ts';

/**
 * 121 (remediation 2026-12-11): the foreign keys the API looks up by are indexed, and the planner uses those indexes for
 * the API's own query shapes. Plans are read with sequential scans disabled: on a tiny test table a seq scan is
 * cheapest, so «can the planner use the index at all» is the property a test can prove (the measured speed-ups on
 * 200k leads are in docs/audit/DATABASE-CHANGES.md).
 */
const EXPECTED: [string, string, string][] = [
  // index, table, its definition (as pg_indexes prints it, without the leading «CREATE INDEX name ON public.table»)
  ['request_actions_request', 'request_actions', 'USING btree (request_id)'],
  ['tasks_lead', 'tasks', 'USING btree (lead_id) WHERE (lead_id IS NOT NULL)'],
  ['leads_duplicate_of', 'leads', 'USING btree (duplicate_of) WHERE (duplicate_of IS NOT NULL)'],
  ['leads_campaign', 'leads', 'USING btree (campaign_id) WHERE (campaign_id IS NOT NULL)'],
];

test('121: each index exists with its definition', async () => {
  const h = await harness();
  try {
    for (const [name, table, def] of EXPECTED) {
      const r = await h.db.query(`SELECT indexdef FROM pg_indexes WHERE schemaname = 'public' AND indexname = $1`, [name]);
      assert.equal(r.rows.length, 1, `${name} exists`);
      assert.equal(r.rows[0].indexdef, `CREATE INDEX ${name} ON public.${table} ${def}`);
    }
  } finally { await h.close(); }
});

async function plan(h: { db: { tx: <T>(fn: (q: any) => Promise<T>) => Promise<T> } }, sql: string, values: unknown[]) {
  return h.db.tx(async (q) => {
    await q.query(`SET LOCAL enable_seqscan = off`);
    const r = await q.query(`EXPLAIN (FORMAT JSON) ${sql}`, values);
    return JSON.stringify(r.rows[0]['QUERY PLAN']);
  });
}

test('121: the API query shapes can use the new indexes', async () => {
  const h = await harness();
  try {
    const id = '00000000-0000-0000-0000-000000000001';
    // requests.ts — the «approved by» subquery of the list, and loadActions()
    assert.match(await plan(h, `SELECT string_agg(ra.id::text, ',') FROM request_actions ra WHERE ra.request_id = $1 AND ra.action = 'approve'`, [id]), /request_actions_request/);
    assert.match(await plan(h, `SELECT a.stage FROM request_actions a WHERE a.request_id = $1 ORDER BY a.id`, [id]), /request_actions_request/);
    // leads.ts — merging a repeated lead
    assert.match(await plan(h, `UPDATE tasks SET lead_id = NULL WHERE lead_id = $1`, [id]), /tasks_lead/);
    // the FK check PostgreSQL runs on every lead delete (self reference)
    assert.match(await plan(h, `SELECT 1 FROM leads WHERE duplicate_of = $1`, [id]), /leads_duplicate_of/);
    // meta_sync.ts — the duplicate check of one campaign, and a campaign's leads
    assert.match(await plan(h, `SELECT 1 FROM leads WHERE campaign_id = $1`, [id]), /leads_campaign/);
  } finally { await h.close(); }
});

test('121: additive and re-runnable — only CREATE INDEX IF NOT EXISTS, with a rollback line', () => {
  const sql = readFileSync(join(MIGRATIONS_DIR, '121_fk_lookup_indexes.sql'), 'utf8');
  const statements = sql.split('\n').filter((l) => l.trim() && !l.trim().startsWith('--'));
  assert.equal(statements.length, EXPECTED.length);
  for (const s of statements) assert.match(s, /^CREATE INDEX IF NOT EXISTS \w+ ON \w+ \(/);
  assert.match(sql, /-- Rollback[^\n]*\n--\s+DROP INDEX IF EXISTS request_actions_request, tasks_lead, leads_duplicate_of, leads_campaign;/);
});
