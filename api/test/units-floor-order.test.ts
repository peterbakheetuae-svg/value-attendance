// 2026-12-25 (owner): a project's units are listed from the ground up whatever way the floor is written; a free unit reads «متاح».
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { harness, cast, type Harness } from './helpers.ts';
import { byFloor, floorOf } from '../src/lib/floors.ts';

let h: Harness; let c: Awaited<ReturnType<typeof cast>>;
before(async () => { h = await harness('2026-12-10T08:00:00Z'); c = await cast(h); });
after(async () => { await h.close(); });

test('every spelling of a floor is one floor, in its place', () => {
  const same: [string, string[]][] = [
    ['الأرضي', ['الأرضي', 'ارضي', 'أرضي', 'الدور الأرضي', '0']], ['الأول', ['الأول', 'اول', 'أول علوي', 'الدور الاول', '1', '١']],
    ['التاني', ['التاني', 'ثاني', 'ثاني علوي', 'الثاني', '2']], ['التالت', ['التالت', 'ثالت', 'ثالث', 'ثالث علوي']],
    ['الرابع', ['الرابع', 'رابع علوي']], ['الخامس', ['الخامس', 'خامس علوي']], ['من غير دور', ['', '  ']]];
  for (const [name, all] of same) for (const x of all) assert.equal(floorOf(x).name, name, `«${x}»`);
  const order = ['بدروم', 'أرضي', 'ميزانين', 'أول علوي', 'ثاني علوي', '12', 'روف', 'جناح خاص', ''];
  assert.deepEqual([...order].reverse().sort((a, b) => byFloor({ floor: a, unit_no: '1' }, { floor: b, unit_no: '1' })), order);
  assert.equal(floorOf('constructor').rank, 900, 'an unknown word keeps itself');
});

test('the project’s units come from the ground up, F-2 before F-10; a free one is «متاح»', async () => {
  const pid = (await h.db.query(`INSERT INTO commission_projects (name, total_pct, sales_pct, manager_pct, company_pct, created_by) VALUES ('مول', 3, 1, 1, 1, $1) RETURNING id`, [c.ids.owner])).rows[0].id;
  for (const [no, floor] of [['S-1', 'ثاني'], ['F-10', 'أول علوي'], ['F-2', 'الأول'], ['X', ''], ['G-3', 'ارضي'], ['G-1', 'الأرضي']])
    assert.equal((await h.call(c.t.owner, 'POST', `/exclusive/projects/${pid}/inventory`, { unitNo: no, floor })).status, 201);
  const u = (await h.call(c.t.e1, 'GET', `/exclusive/projects/${pid}/inventory`)).body.units as any[];
  assert.deepEqual(u.map((x) => x.unitNo), ['G-1', 'G-3', 'F-2', 'F-10', 'S-1', 'X']);
  assert.deepEqual([...new Set(u.map((x) => x.floorName))], ['الأرضي', 'الأول', 'التاني', 'من غير دور']);
  assert.equal(u[4].floor, 'ثاني', 'what was typed stays as it is');
  assert.ok(u.every((x) => x.state === 'free' && x.stateAr === 'متاح'));
});
