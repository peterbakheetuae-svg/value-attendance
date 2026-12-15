import { test } from 'node:test';
import assert from 'node:assert/strict';
import { backupDispatchDue, maybeDispatchBackup } from '../src/modules/backup-dispatch.ts';

/** the heartbeat starts the nightly backup workflow (GitHub's schedule alone is unreliable) — 2026-12-15 */
const TOKEN = 'github_pat_' + 'x'.repeat(40);
const calls: { url: string; init: RequestInit }[] = [];
const ok204 = (async (url: string, init: RequestInit) => { calls.push({ url, init }); return new Response(null, { status: 204 }); }) as unknown as typeof fetch;

test('due only at 01:17 and 01:47 UTC', () => {
  assert.equal(backupDispatchDue(new Date('2026-12-15T01:17:30Z')), true);
  assert.equal(backupDispatchDue(new Date('2026-12-15T01:47:00Z')), true);
  for (const t of ['2026-12-15T01:16:59Z', '2026-12-15T01:18:00Z', '2026-12-15T13:17:00Z', '2026-12-15T00:47:00Z']) assert.equal(backupDispatchDue(new Date(t)), false, t);
});

test('off without a token; not due outside the two minutes; never calls GitHub then', async () => {
  calls.length = 0;
  assert.equal(await maybeDispatchBackup(new Date('2026-12-15T01:17:00Z'), {}, ok204), 'off');
  assert.equal(await maybeDispatchBackup(new Date('2026-12-15T09:00:00Z'), { BACKUP_DISPATCH_TOKEN: TOKEN }, ok204), 'not_due');
  assert.equal(calls.length, 0);
});

test('due: one workflow_dispatch of db-backup-r2.yml on main, with the token only in the Authorization header', async () => {
  calls.length = 0;
  assert.equal(await maybeDispatchBackup(new Date('2026-12-15T01:17:05Z'), { BACKUP_DISPATCH_TOKEN: TOKEN }, ok204), 'sent');
  assert.equal(calls.length, 1);
  assert.equal(calls[0].url, 'https://api.github.com/repos/peterbakheetuae-svg/value-attendance/actions/workflows/db-backup-r2.yml/dispatches');
  assert.equal(calls[0].init.method, 'POST');
  assert.deepEqual(JSON.parse(String(calls[0].init.body)), { ref: 'main' });
  assert.equal((calls[0].init.headers as Record<string, string>).authorization, `Bearer ${TOKEN}`);
});

test('GitHub refusing or unreachable: «failed», never throws (the heartbeat goes on)', async () => {
  const refused = (async () => new Response('{}', { status: 403 })) as unknown as typeof fetch;
  const down = (async () => { throw new TypeError('fetch failed'); }) as unknown as typeof fetch;
  const at = new Date('2026-12-15T01:47:00Z');
  assert.equal(await maybeDispatchBackup(at, { BACKUP_DISPATCH_TOKEN: TOKEN }, refused), 'failed');
  assert.equal(await maybeDispatchBackup(at, { BACKUP_DISPATCH_TOKEN: TOKEN }, down), 'failed');
});
