// One database's daily backup to R2 (.github/workflows/db-backup-r2.yml, one job per database). Run from api/:
//   BACKUP_LABEL=core BACKUP_DB_URL=<read-only, direct host> npx tsx ../tools/split/backup.mts
// R2: R2_BACKUP_ACCOUNT_ID, R2_BACKUP_ACCESS_KEY_ID, R2_BACKUP_SECRET_ACCESS_KEY, R2_BACKUP_BUCKET, R2_JURISDICTION (default eu).
// Encryption: BACKUP_ENCRYPTION_KEY (the same key as the Drive backup and the API host).
// Prints object keys, sizes, checksums and counts only — never a connection string, a credential or a row.
// With GITHUB_OUTPUT set, writes key=<the dump's object key> for the restore drill that follows.
import { appendFileSync } from 'node:fs';
import { R2Client, r2ConfigFromEnv } from '../../api/src/lib/r2.ts';
import { backupDatabase, backupKey, LABELS, type Label } from '../../api/src/split/backup.ts';

const label = (process.env.BACKUP_LABEL ?? '') as Label;
if (!LABELS.includes(label)) { console.error(`BACKUP_LABEL must be one of ${LABELS.join(', ')}`); process.exit(2); }
const url = process.env.BACKUP_DB_URL ?? '';
if (!url) { console.error(`::error title=Backup not configured::${label}: no read-only connection string (secret BACKUP_DB_URL_${label.toUpperCase()})`); process.exit(2); }
const cfg = r2ConfigFromEnv({
  R2_ACCOUNT_ID: process.env.R2_BACKUP_ACCOUNT_ID, R2_ACCESS_KEY_ID: process.env.R2_BACKUP_ACCESS_KEY_ID,
  R2_SECRET_ACCESS_KEY: process.env.R2_BACKUP_SECRET_ACCESS_KEY, R2_BUCKET: process.env.R2_BACKUP_BUCKET || 'valunivo-db-backups',
  R2_JURISDICTION: process.env.R2_JURISDICTION ?? 'eu',
} as NodeJS.ProcessEnv);
if (!cfg) { console.error('::error title=Backup not configured::R2_BACKUP_* credentials are not set'); process.exit(2); }
try {
  const r = await backupDatabase({ label, url, r2: new R2Client(cfg), key: backupKey() });
  console.log(`${label}: ${r.key} — ${r.bytes} bytes, sha256 ${r.sha256}, ${r.tables} tables, ${r.rows} rows${r.reused ? ' (today\'s backup already existed: reused)' : ''}${r.monthly ? `, monthly copy ${r.monthly}` : ''}`);
  if (process.env.GITHUB_OUTPUT) appendFileSync(process.env.GITHUB_OUTPUT, `key=${r.key}\n`);
  if (process.env.GITHUB_STEP_SUMMARY) appendFileSync(process.env.GITHUB_STEP_SUMMARY,
    `### Backup ${label}\n- object \`${r.key}\` (${r.reused ? 'reused' : 'new'})\n- ${r.bytes} bytes, sha256 \`${r.sha256}\`\n- ${r.tables} tables, ${r.rows} rows${r.monthly ? `\n- monthly copy \`${r.monthly}\`` : ''}\n`);
} catch (e: any) {
  console.error(`::error title=Backup failed::${label}: ${String(e?.message ?? e).replace(/postgres(ql)?:\/\/\S+/g, '<url>')}`);
  process.exit(1);
}
