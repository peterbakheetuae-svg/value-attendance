# External database backup to Cloudflare R2 (2026-12-15)

The four production databases are backed up every night outside Neon. Each backup is restored into an isolated Neon branch to prove it can be restored. A backup counts only when both steps pass.

## What runs

`.github/workflows/db-backup-r2.yml` has one job per database (`core`, `crm`, `finance`, `realestate`), with `fail-fast: false`. Each job:

1. **Backup** (`tools/split/backup.mts` → `api/src/split/backup.ts`)
   - Logs in as `valunivo_backup_ro`. This role is read-only: it holds `pg_read_all_data` and nothing else, has `default_transaction_read_only=on` and a connection limit of 3.
   - Opens a `REPEATABLE READ, READ ONLY` transaction, exports its snapshot, and records inside that snapshot:
     - the exact row count of every table;
     - an order-independent content digest of every table;
     - every sequence value.
   - Runs `pg_dump --snapshot` on that exact snapshot (custom format, no owners, no grants).
   - Encrypts the dump with AES-256-GCM using `BACKUP_ENCRYPTION_KEY`, so nothing leaves unencrypted.
   - Writes `backups/daily/<db>/<yyyy>/<mm>/<yyyymmdd>-dump` with `If-None-Match: *`, so an existing object is never overwritten.
   - Reads the object back and checks its SHA-256.
   - Writes a `-manifest` next to the dump: sizes, SHA-256, counts and digests, never a row.
   - Keeps the month's first backup under `backups/monthly/<db>/<yyyy>-<mm>-dump` as well.
   - A second run on the same day reuses that day's object.
2. **Restore drill** (`tools/split/restore-drill.mts`)
   - Creates a new branch of the separate Neon project `valunivo-restore-drill` (`quiet-fog-09197150`). It is never production, and its default branch holds an empty database.
   - Downloads the backup and checks its SHA-256. The AES-GCM authentication also fails on a changed byte or a wrong key.
   - Restores it in one transaction, recomputes every table's count and digest and every sequence, and compares them with the manifest. Any difference fails the job.
   - Deletes the drill branch in all cases.

**Triggers:**
- the GitHub schedule `17 1 * * *`;
- a manual run;
- the API's minute heartbeat (`POST /backup/sweep`). It calls `workflow_dispatch` at 01:17 and 01:47 UTC when `BACKUP_DISPATCH_TOKEN` is set on Vercel (`api/src/modules/backup-dispatch.ts`). It exists because GitHub runs this repository's schedules hours late or not at all.

**Retention** is enforced by the bucket, never by the job. The backup token cannot delete:

| Prefix | Lifecycle (delete after) | Bucket lock (cannot be deleted before) |
|---|---|---|
| `backups/daily/` | 35 days | 30 days |
| `backups/monthly/` | 400 days | 30 days |

## Owner setup (values never pass through Claude or the repository)

1. **Neon, once per project.** In the SQL Editor of the production branch:
   - Run `ALTER ROLE valunivo_backup_ro LOGIN PASSWORD '<a new long random password>';` in each of `valunivo_core`, `valunivo_crm`, `valunivo_finance` and `valunivo_realestate`. The role and its grants already exist. Use a different password per database.
   - The connection string is `postgresql://valunivo_backup_ro:<password>@<the project's DIRECT host, without -pooler>/<database>?sslmode=require`.
2. **Cloudflare R2:**
   - Create a bucket `valunivo-db-backups` with EU jurisdiction.
   - Add lifecycle rules: `backups/daily/` delete after 35 days, and `backups/monthly/` delete after 400 days.
   - Add a bucket lock rule on `backups/` for 30 days.
   - Create an API token with **Object Read & Write**, limited to this bucket only.
3. **Neon API key for the drill:** create an API key scoped to the project `valunivo-restore-drill` only.
4. **GitHub → Settings → Secrets and variables → Actions → Repository secrets:**
   - `BACKUP_DB_URL_CORE`, `BACKUP_DB_URL_CRM`, `BACKUP_DB_URL_FINANCE`, `BACKUP_DB_URL_REALESTATE` (from step 1);
   - `R2_BACKUP_ACCOUNT_ID`, `R2_BACKUP_ACCESS_KEY_ID`, `R2_BACKUP_SECRET_ACCESS_KEY` (from step 2);
   - `BACKUP_ENCRYPTION_KEY`: the same value as on Vercel. Also keep a copy offline: without it no backup can be opened.
   - `NEON_DRILL_API_KEY` (from step 3).
5. **Vercel (`value-attendance`, Production)**, optional but recommended:
   - Set `BACKUP_DISPATCH_TOKEN`: a fine-grained GitHub token for this repository only, with **Actions: Read and write** and nothing else.
   - Redeploy.
6. **First run:** Actions → «Database backup to R2 (daily)» → Run workflow. All four jobs must be green, and each must print «every table and sequence equal to the manifest».

## Opening a backup by hand

```
BACKUP_ENCRYPTION_KEY=<key> node tools/split/backup-open.mjs <downloaded>-dump out.dump
pg_restore --no-owner --dbname <an EMPTY database> out.dump
```

## Rollback

- Turn the workflow off in Actions.
- Disable the role: `ALTER ROLE valunivo_backup_ro NOLOGIN`, or remove it with `DROP ROLE valunivo_backup_ro`.
- Nothing in production depends on this backup.
