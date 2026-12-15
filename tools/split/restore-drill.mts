// The restore drill: one backup → an EMPTY isolated database (a fresh branch of the restore-drill Neon project, never
// production) → every table and sequence compared with the backup's manifest. Run from api/:
//   BACKUP_OBJECT_KEY=backups/daily/core/2026/12/20261215-dump RESTORE_TARGET_URL=<empty database> npx tsx ../tools/split/restore-drill.mts
// Needs the same R2_BACKUP_* and BACKUP_ENCRYPTION_KEY as the backup. Prints names, counts and digests only.
import { appendFileSync } from 'node:fs';
import { R2Client, r2ConfigFromEnv } from '../../api/src/lib/r2.ts';
import { backupKey, restoreAndVerify } from '../../api/src/split/backup.ts';

const dumpKey = process.env.BACKUP_OBJECT_KEY ?? '';
const targetUrl = process.env.RESTORE_TARGET_URL ?? '';
if (!/^backups\/(daily|monthly)\/[a-z]+\/[0-9/-]+-dump$/.test(dumpKey)) { console.error('BACKUP_OBJECT_KEY is not a backup object key'); process.exit(2); }
if (!targetUrl) { console.error('RESTORE_TARGET_URL is not set'); process.exit(2); }
const cfg = r2ConfigFromEnv({
  R2_ACCOUNT_ID: process.env.R2_BACKUP_ACCOUNT_ID, R2_ACCESS_KEY_ID: process.env.R2_BACKUP_ACCESS_KEY_ID,
  R2_SECRET_ACCESS_KEY: process.env.R2_BACKUP_SECRET_ACCESS_KEY, R2_BUCKET: process.env.R2_BACKUP_BUCKET || 'valunivo-db-backups',
  R2_JURISDICTION: process.env.R2_JURISDICTION ?? 'eu',
} as NodeJS.ProcessEnv);
if (!cfg) { console.error('R2_BACKUP_* credentials are not set'); process.exit(2); }
try {
  const r = await restoreAndVerify({ r2: new R2Client(cfg), key: backupKey(), dumpKey, targetUrl });
  const ok = r.diffs.length === 0;
  console.log(`${dumpKey}: restored ${r.tables} tables, ${r.rows} rows, ${r.sequences} sequences — ${ok ? 'EVERY table and sequence equal to the manifest' : `${r.diffs.length} DIFFERENCE(S)`}`);
  for (const d of r.diffs.slice(0, 20)) console.log(`  ${d.kind} ${d.name}: expected ${d.expected}, got ${d.actual}`);
  if (process.env.GITHUB_STEP_SUMMARY) appendFileSync(process.env.GITHUB_STEP_SUMMARY,
    `### Restore drill\n- \`${dumpKey}\` → isolated Neon branch\n- ${r.tables} tables, ${r.rows} rows, ${r.sequences} sequences\n- ${ok ? '✅ every table and sequence equal to the manifest' : `❌ ${r.diffs.length} difference(s)`}\n`);
  process.exit(ok ? 0 : 1);
} catch (e: any) {
  console.error(`::error title=Restore drill failed::${String(e?.message ?? e).replace(/postgres(ql)?:\/\/\S+/g, '<url>')}`);
  process.exit(1);
}
