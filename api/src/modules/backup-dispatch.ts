/**
 * The nightly database backup's reliable trigger (2026-12-15): GitHub runs this repository's schedules hours late or not
 * at all, so the owner's minute heartbeat (POST /backup/sweep) also starts .github/workflows/db-backup-r2.yml through
 * GitHub's workflow_dispatch API, at 01:17 and again at 01:47 UTC (03:17 / 03:47 Cairo). The second knock is the safety
 * net for a missed minute: the workflow reuses a backup already taken that day, and GitHub queues overlapping runs.
 *
 * Off unless BACKUP_DISPATCH_TOKEN is set on the API host: a fine-grained GitHub token for this repository only, with
 * «Actions: Read and write» and nothing else. It can start workflows; it cannot read secrets, code or anything else.
 * Never logged. BACKUP_DISPATCH_REPO overrides the repository (owner/name).
 */
export const DISPATCH_AT_UTC: ReadonlyArray<readonly [number, number]> = [[1, 17], [1, 47]];
const WORKFLOW = 'db-backup-r2.yml';

export function backupDispatchDue(now: Date): boolean {
  return DISPATCH_AT_UTC.some(([h, m]) => now.getUTCHours() === h && now.getUTCMinutes() === m);
}

export async function maybeDispatchBackup(now: Date, env: Record<string, string | undefined> = process.env, fetchImpl: typeof fetch = fetch):
  Promise<'off' | 'not_due' | 'sent' | 'failed'> {
  const token = env.BACKUP_DISPATCH_TOKEN ?? '';
  if (token.length < 20) return 'off';
  if (!backupDispatchDue(now)) return 'not_due';
  const repo = /^[\w.-]+\/[\w.-]+$/.test(env.BACKUP_DISPATCH_REPO ?? '') ? env.BACKUP_DISPATCH_REPO! : 'peterbakheetuae-svg/value-attendance';
  const ctl = new AbortController(); const t = setTimeout(() => ctl.abort(), 5000);
  try {
    const res = await fetchImpl(`https://api.github.com/repos/${repo}/actions/workflows/${WORKFLOW}/dispatches`, {
      method: 'POST', signal: ctl.signal,
      headers: { authorization: `Bearer ${token}`, accept: 'application/vnd.github+json', 'x-github-api-version': '2022-11-28', 'user-agent': 'valunivo-api', 'content-type': 'application/json' },
      body: JSON.stringify({ ref: 'main' }),
    });
    if (res.status === 204) return 'sent';
    console.error({ backupDispatch: 'failed', status: res.status });
    return 'failed';
  } catch {
    console.error({ backupDispatch: 'failed', status: 'unreachable' });
    return 'failed';
  } finally { clearTimeout(t); }
}
