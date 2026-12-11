import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

/**
 * ONE path writes the production schema (remediation 2026-12-11): .github/workflows/db-migrate.yml — started by hand,
 * from main, in the GitHub environment «production-db» (required reviewers), with its own owner credential.
 *
 * Before, every Vercel / Netlify production build of main also ran the migrations with the RUNTIME DATABASE_URL — which
 * only works if the credential the live API runs with may change the schema. Builds and start commands now never touch
 * the database, so the runtime role can stay without CREATE (least privilege), and a deploy can never change the schema
 * as a side effect. Concurrent runs are serialised twice: the workflow's concurrency group and the migration runner's
 * transaction-scoped advisory lock (src/migrate-core.ts).
 */
const API = fileURLToPath(new URL('..', import.meta.url));
const ROOT = join(API, '..');
const RUNS_MIGRATIONS = /\bnpm run (-s )?migrate\b|src\/migrate\.ts|\bseed:dev\b|seed-dev|migrate-if-production/;

test('no build or start command migrates or seeds the database', () => {
  const cmds: [string, string][] = [
    ['vercel.json', JSON.parse(readFileSync(join(ROOT, 'vercel.json'), 'utf8')).buildCommand],
    ['vercel.json install', JSON.parse(readFileSync(join(ROOT, 'vercel.json'), 'utf8')).installCommand],
    ['api/vercel.json', JSON.parse(readFileSync(join(API, 'vercel.json'), 'utf8')).buildCommand],
    ['api/vercel.json install', JSON.parse(readFileSync(join(API, 'vercel.json'), 'utf8')).installCommand],
    ['api/netlify.toml', /^\s*command\s*=\s*"([^"]*)"/m.exec(readFileSync(join(API, 'netlify.toml'), 'utf8'))![1]],
  ];
  const scripts = JSON.parse(readFileSync(join(API, 'package.json'), 'utf8')).scripts as Record<string, string>;
  // `migrate` and `seed:dev` are the deliberate manual commands themselves; every other script must not reach them
  for (const [k, v] of Object.entries(scripts)) if (!['migrate', 'seed:dev'].includes(k)) cmds.push([`package.json ${k}`, v]);
  for (const [where, cmd] of cmds) assert.ok(cmd !== undefined && !RUNS_MIGRATIONS.test(cmd), `${where} must not migrate / seed: ${cmd}`);
  assert.match(scripts.migrate, /src\/migrate\.ts/, 'the manual command still exists');
});

test('db-migrate.yml is the one automated path, and it is gated', () => {
  const wf = readFileSync(join(ROOT, '.github/workflows/db-migrate.yml'), 'utf8');
  assert.match(wf, /^on:\s*\n\s+workflow_dispatch:/m, 'started by hand only (no push / schedule trigger)');
  assert.doesNotMatch(wf, /^\s+(push|pull_request|schedule|workflow_run):/m);
  assert.match(wf, /if: github\.ref == 'refs\/heads\/main'/, 'from main only');
  assert.match(wf, /environment: production-db/, 'behind the approval environment');
  assert.match(wf, /concurrency: \{ group: db-migrate, cancel-in-progress: false \}/, 'one run at a time, never cut off mid-way');
  assert.match(wf, /MIGRATION_DATABASE_URL: \$\{\{ secrets\.MIGRATION_DATABASE_URL \}\}/, 'its own credential');
  assert.match(wf, /\[ -n "\$MIGRATION_DATABASE_URL" \] \|\| \{[^}]*exit 1; \}/, 'refuses to fall back to another credential');
  assert.match(wf, /EXPECT_DATABASE: \$\{\{ inputs\.expect_database \}\}/, 'names the database it must find');
  assert.match(wf, /permissions: \{ contents: read \}/);
});

test('no other workflow runs the migrations', () => {
  const dir = join(ROOT, '.github/workflows');
  for (const f of readdirSync(dir).filter((x) => /\.ya?ml$/.test(x) && x !== 'db-migrate.yml')) {
    const wf = readFileSync(join(dir, f), 'utf8');
    assert.ok(!/MIGRATION_DATABASE_URL|\bnpm run (-s )?migrate\b|src\/migrate\.ts/.test(wf), `${f} must not migrate`);
  }
});

test('the migration runner serialises concurrent runs and skips what another run applied', () => {
  const core = readFileSync(join(API, 'src/migrate-core.ts'), 'utf8');
  assert.match(core, /pg_advisory_xact_lock\(hashtextextended\('valunivo:schema_migrations', 0\)\)/);
  assert.match(core, /SELECT 1 FROM schema_migrations WHERE name = \$1/, 're-checked under the lock');
});
