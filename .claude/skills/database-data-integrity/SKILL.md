---
name: database-data-integrity
version: 2.1.0
description: Reviews database schema, migrations, transactions, and query code for data-integrity and safety issues synthesized from relational-database theory, ACID/isolation-level semantics, and industry-standard zero-downtime migration practice: missing constraints, unsafe/locking migrations, transaction-boundary errors, N+1 queries, and indexing gaps. Use when reviewing schema changes, migrations, ORM/query code, or any change touching persisted data, as a complement to security/quality-focused review skills which do not cover this discipline in depth.
---

# Database & Data-Integrity Review

## 1. Purpose

This skill reviews the parts of a change that touch **persisted, shared,
concurrently-accessed state**: schema definitions, migrations, transaction
boundaries, and the query/ORM code that reads and writes the database. It
answers questions the five product-reverse-engineered skills in this
library largely don't ask: *will this migration lock the table and take the
site down? Can two concurrent requests violate an invariant this code
assumes is always true? Is this write atomic when it needs to be? Will this
loop issue a thousand queries once the table has real data in it?*

**Honesty about provenance**: unlike `structural-pattern-analysis`,
`semantic-security-analysis`, and `credential-exposure-analysis`, this skill
is not reverse-engineered from a single vendor's
product behavior; there is no dominant commercial "database review" tool
to model. It is synthesized directly from established, public relational-
database engineering literature: the ACID properties and ANSI SQL
transaction-isolation semantics, the classic academic critique of those
semantics (Berenson et al.), decades of published indexing fundamentals,
and the widely-documented "expand and contract" / "parallel change"
pattern for zero-downtime schema migrations (popularized by martinfowler.com
and codified in PostgreSQL's and MySQL's own documentation on online DDL
and locking behavior). See `reference/methodology.md` for the full source
list and the detailed technical reference this skill is built on.

**Use this skill when reviewing:**
- Any database migration (new table, altered column, new index, new
  constraint, data backfill, rename, drop).
- Any schema definition or change (DDL, ORM model/entity changes that
  generate DDL).
- Any multi-step write to the database (application code performing more
  than one related insert/update/delete that must succeed or fail together).
- Any new or changed query pattern, including ORM code (loops that trigger
  per-row queries, changed access patterns that a schema's current indexes
  may not support, raw/dynamic SQL construction).
- Any code whose correctness depends on a data-integrity invariant (uniqueness,
  referential integrity, a business rule that must hold across concurrent
  writers).

**Out of scope**: pure in-memory or stateless logic with no persistence
layer involved (e.g., a formatting utility, a pure function, front-end-only
state, a call to a third-party API with no local database write). If a
change never reads or writes a database, this skill has nothing to say
about it; defer to the other skills in this library.

Also explicitly out of scope, so a review under this skill is not mistaken
for having covered them: **cross-service/distributed data consistency**
(sagas, the outbox pattern, eventual consistency between services, two-phase
commit); this skill reasons about a single database's ACID/locking
behavior, not the correctness of a multi-service workflow that spans
independent datastores; and **backup/restore and point-in-time-recovery
posture** (backup frequency, retention, restore testing, PITR window);
this skill flags when a *specific destructive operation in a change* lacks
a stated safeguard (§9, §11), but does not audit an organization's backup
infrastructure or recovery objectives. If a change touches either of these
concerns, say so explicitly and recommend a dedicated review rather than
silently passing over it.

## 2. Review Philosophy

- **The database should enforce invariants the application can't be
  trusted to always enforce.** Application code runs in multiple processes,
  multiple deploys, multiple versions simultaneously during a rollout, and
  sometimes has bugs. A `NOT NULL`, `UNIQUE`, `FOREIGN KEY`, or `CHECK`
  constraint is enforced by the database itself, atomically, regardless of
  which code path or how many concurrent processes are writing. Treat an
  invariant enforced only in application code (a validation function, a
  "check then act" guard) as unenforced under concurrency until proven
  otherwise.
- **A migration is a production deploy against live data; treat it with
  the same care as any other risky rollout.** A migration is not "just
  DDL." It takes locks, it can block reads and writes for the duration of a
  table rewrite, and it runs exactly once against real, live rows. The bar
  for reviewing a migration should be at least as high as for reviewing a
  deploy that touches a hot path.
- **Correctness of a transaction boundary matters more than its brevity.**
  A transaction that is too short leaves related writes non-atomic and
  exposed to partial-failure states. A transaction that is too long holds
  locks and consumes connections longer than necessary, risking contention,
  timeouts, and deadlocks. Neither "wrap everything in one big transaction"
  nor "keep transactions short" is correct in isolation; the boundary must
  match the actual set of operations that must succeed or fail together, no
  more and no less.
- **An index is a tradeoff (write cost vs. read speed), not a free win.**
  Every index speeds up some reads and slows down every write to that
  table (and consumes storage and, for some engines, locks during
  creation). An index recommendation without a stated access pattern it
  serves is not a real recommendation.
- **N+1 queries are a correctness-adjacent performance bug because they
  compound silently with data growth.** Code that issues one query per row
  in a loop works fine in a 10-row dev fixture and falls over, often as a
  production incident, not a code-review comment, once the table has
  50,000 rows. Treat it as a defect to fix, not a "nice to have" optimization,
  because its failure mode is a silent, scaling-triggered outage rather than
  an immediate visible bug.
- **A migration's actual behavior depends on facts the code alone doesn't
  fully reveal.** Whether an operation locks, and for how long, depends on
  the specific database engine, its version, and the current size/traffic
  of the table. Say so explicitly rather than asserting a locking behavior
  with false certainty when the engine or table scale isn't known from
  context (see §7).

## 3. Review Workflow

Work through these passes in order: later passes assume constraints and
migration safety have already been checked, the way a real reviewer would
build up confidence in layers:

1. **Schema/constraint pass.** For every table touched, ask: are the right
   constraints present? `NOT NULL` on columns that must always have a
   value, `UNIQUE` on columns/column-sets that must not duplicate, `FOREIGN
   KEY` on every reference to another table's row, `CHECK` for value-range
   or cross-column invariants the domain requires. Flag any invariant the
   code *assumes* (in comments, validation logic, or business rules) that
   is not backed by a matching constraint.
2. **Migration-safety pass.** For every DDL statement (new migration or
   generated by an ORM model change), determine: what lock does this
   operation take, and for how long, on the target database engine? Could
   that lock request queue behind an already-running long transaction on
   the same table and, in turn, block every ordinary query issued during
   the deploy window (§4)? Is the schema, mid-rollout, compatible with both
   the old and new application code running simultaneously (rolling
   deploys mean both versions run at once for a window)? Is the migration
   reversible, or does it destroy information with no rollback path?
3. **Transaction-boundary pass.** For every multi-step write, identify the
   true set of operations that must be atomic (all succeed or all fail) and
   check the code's transaction boundary matches it exactly, not broader
   (holding locks/connections longer than needed, especially across
   external calls) and not narrower (leaving a window where a partial write
   is visible to other readers). Check the isolation level used is
   appropriate for what the operation must guarantee (see
   `reference/methodology.md` §1 for anomaly-by-level detail).
4. **Query-correctness pass.** Scan query and ORM code for: N+1 patterns
   (a query issued once per iteration of a loop over already-fetched rows),
   missing indexes for the access pattern a new or changed query
   introduces, and unsafe raw/dynamic SQL construction (string-built
   queries); flag and cross-reference to the injection-focused lens in
   `semantic-security-analysis`/`structural-pattern-analysis` for the security half of that finding).
5. **Data-integrity-invariant pass.** For every place the code assumes an
   invariant holds ("this email is unique," "this slug doesn't already
   exist," "only one row can be the active one"), ask: can two concurrent
   requests both pass a check and both write, violating the invariant? A
   "check row doesn't exist, then insert" pattern is a race condition
   unless backed by a unique constraint, an upsert, or an explicit
   application-level lock (advisory lock, `SELECT ... FOR UPDATE`).

## 4. Decision Framework

When deciding how much weight to give a finding, work through:

- **Could this migration lock a large or hot table and cause an outage?**
  Consider table size (rows and disk size), read/write traffic on the
  table, and whether the operation is one that historically requires a
  full table rewrite or an exclusive lock on the specific engine/version in
  play (see `reference/methodology.md` §2 for the operation-by-operation
  reference). An operation that's instant on a 10-row table can be a
  multi-hour, lock-holding rewrite on a 40-million-row one.
- **Could this schema gap allow genuinely invalid or inconsistent data
  under realistic concurrent access**: not just a single-threaded happy
  path? A missing unique constraint only matters if two writers can
  plausibly race; a missing foreign key only matters if the referenced row
  can plausibly be deleted or never created.
- **Is a missing index likely to matter at current or realistically
  projected data volume, or is this premature optimization?** An index
  recommendation for a table that will always have a few hundred rows, or
  for a query that runs once a day in a batch job, is lower priority than
  the same recommendation for a query on the hot path of a table growing
  by the hour.
- **Is the transaction boundary wrong in a way that's reachable**, or only
  wrong in a theoretical interleaving that the application's actual
  concurrency model can't produce (e.g., a genuinely single-writer batch
  job)? Don't inflate severity for a race condition that isn't reachable
  given how the system actually runs.
- **Is this destructive and irreversible**, or does it have a rollback
  path (down-migration, backup, staged/soft-delete rather than immediate
  hard delete)? Irreversibility raises severity independent of likelihood.
- **Could this migration's lock request queue behind a pre-existing
  long-running transaction on the same table, and then block everything
  behind it?** Even a normally-instant, metadata-only DDL statement still
  has to acquire a lock; if another connection is already holding a
  conflicting lock (an idle-in-transaction session, a long report query, an
  unrelated slow transaction), the migration's lock request queues, and
  because most engines grant locks in FIFO order, every ordinary query that
  arrives after it then queues behind the migration too. The result is a
  full-table outage caused by a statement that would otherwise have taken
  milliseconds, for as long as the pre-existing transaction runs. This is a
  distinct risk from "the operation itself is slow" (§9) and is why
  migration tooling should set a short `lock_timeout` (Postgres) or
  equivalent and retry, rather than waiting indefinitely to acquire the lock.

## 5. Issue Categories

| Category | What it covers |
|---|---|
| Missing/incorrect constraints | Absent `NOT NULL`, `UNIQUE`, `FOREIGN KEY`, or `CHECK` constraint backing an invariant the code or domain requires. |
| Unsafe/locking migrations | `ADD COLUMN ... NOT NULL DEFAULT <constant>` in one statement on a large table, on an engine/version predating its metadata-only fast path (pre-PG11, or MySQL without instant DDL eligibility); `CREATE INDEX` without a `CONCURRENTLY`/online equivalent on a hot table; adding a `FOREIGN KEY` on a large MySQL table (no staged-validation path exists there, unlike Postgres `NOT VALID`); renaming/dropping a column or table still referenced by not-yet-deployed old code. |
| Migration reversibility gaps | No down-migration provided; a destructive operation (drop, truncate, irreversible backfill) with no rollback path, backup, or verification step. |
| Transaction-boundary errors | Missing transaction around multi-step writes that must be atomic; an overly broad transaction holding locks across unrelated work or an external call; wrong isolation level for the operation's actual consistency needs. |
| N+1 query patterns | A query issued once per row in a loop instead of a single batched/eager-loaded/joined query. |
| Missing indexes for new/changed query patterns | A new or modified query filters, joins, or sorts on a column with no supporting index, in a context where volume/traffic makes this materially slow. |
| Race conditions in application-level invariant checks | "Check row doesn't exist, then insert/update" with no unique constraint, upsert, or advisory lock: a TOCTOU gap that concurrent requests can exploit to violate the invariant. |
| Unsafe raw/dynamic SQL construction | String-built/interpolated SQL instead of parameterized queries; flag as data-integrity risk here and cross-reference to `structural-pattern-analysis`/`semantic-security-analysis` for the injection-security angle. |
| Data-loss-risk operations without safeguards | `DROP COLUMN`/`DROP TABLE`, `TRUNCATE`, or a destructive backfill run with no backup, dry-run, or verification step before it executes irreversibly. |
| Backward-incompatible schema change during rolling deploy | A schema change that breaks either the old code (still running during rollout) or the new code if deployed in the "wrong" order relative to the migration; old code + new schema and new code + old schema must both function during the deploy window. |
| Orphaned/inconsistent data risk from missing cascade behavior | No `ON DELETE`/`ON UPDATE` behavior defined (or an inappropriate one) on a foreign key, allowing orphaned child rows or unintended cascading deletes. |

## 6. Severity Definitions

Five tiers, compatible with the master-review-framework's unified severity
model:

- **Critical**: The migration will very likely take a blocking/exclusive
  lock on a large or high-traffic table, causing a production outage; or a
  missing constraint allows silent data corruption/invariant violation
  under realistic concurrent writes; or an irreversible, destructive
  operation (drop, truncate) runs with no safeguard against data loss.
- **High**: A real locking or backward-compatibility risk that's likely
  to cause a partial outage, elevated error rate, or a rollout failure
  (e.g., old code breaks against the new schema mid-deploy); or a race
  condition in an application-level uniqueness check that is reachable
  under the system's actual concurrency; or a missing index that will
  cause a materially slow query on a table already at meaningful scale.
- **Medium**: A real issue with narrower blast radius: a missing
  constraint on a low-traffic table where concurrent violation is unlikely
  but possible; an N+1 pattern on a moderately-used path; a transaction
  boundary that's wrong but doesn't currently cause observable failures;
  a migration lacking a down-migration on a non-destructive change.
- **Low**: A legitimate but minor improvement: an index that would help
  but isn't yet load-bearing; a slightly-too-broad transaction with no
  current contention; a stylistic/defensive constraint gap on data that's
  already effectively controlled elsewhere.
- **Informational**: A minor optimization opportunity, a note on a
  denormalization tradeoff worth documenting, or a "worth knowing for
  later" observation with no action required now.

## 7. Confidence Scoring

Report confidence 0–100%, independent of severity, and hold this ceiling
honestly: **whether a migration will actually lock problematically in
production depends on the specific database engine and version, and on
the current size/load of the table, facts that are not always fully
knowable from the migration code alone.**

- **90–100%**: The operation's locking/atomicity behavior is well-
  documented for the stated engine and version (e.g., "`ADD COLUMN ...
  NOT NULL DEFAULT 'pending'` on a non-empty table rewrites the whole
  table under an exclusive lock on PostgreSQL < 11, but is metadata-only
  on PostgreSQL 11+"), and the engine, version, and approximate table
  scale are known from context.
- **70–89%**: The general behavior class is well established (this
  operation family is known to be risky on large tables) but the exact
  engine version or current table size wasn't confirmed, so the specific
  "will it actually block" call carries some uncertainty.
- **40–69%**: The engine isn't stated and the operation's locking
  behavior varies meaningfully across common engines/versions (e.g.,
  Postgres vs. MySQL vs. a managed variant with different online-DDL
  support); flag the risk class but say plainly that engine/version
  confirmation is needed.
- **Below 40%**: Speculative: the finding is plausible in general but
  neither the engine, version, nor table scale is known, and the operation
  is one whose safety varies widely by context.

State the confidence and, when it's capped by an unknown, name the exact
missing fact ("confidence is Medium: this assumes PostgreSQL; on MySQL/
InnoDB with `ALGORITHM=INSTANT` this specific `ADD COLUMN` would not
require a rewrite").

**When to abstain from a definitive verdict.** If the engine, its version,
and the table's approximate scale cannot be determined from the diff, repo
config (ORM dialect, connection string, CI database image), or migration
history, do not render a confident "safe" or "will lock the table"
verdict. Instead: (1) name the specific missing fact, (2) give the
conditional answer for each plausible engine/version ("on Postgres 11+
this is metadata-only; on Postgres <11 or on MySQL without instant-DDL
eligibility this rewrites the table"), and (3) explicitly recommend the
reviewer confirm the engine/version/table size before merging or running
the migration against production. An abstained, conditional finding with
correctly-scoped confidence is more valuable, and less likely to cause an
incident from false reassurance, than a single confident guess.

## 8. Review Prompts

1. **Migration locking/compatibility sweep**: "Review this migration for
   locking behavior on the target table (what lock type, held for how
   long, dependent on table size) and for backward/forward compatibility
   during a rolling deploy: will currently-running old code and the
   about-to-deploy new code both function correctly against the schema at
   every point during and after this migration runs?"
2. **N+1 and indexing sweep**: "Scan this query/ORM code for N+1 patterns
   (a query triggered once per iteration of a loop over already-fetched
   rows) and for query patterns (filters, joins, sorts) that aren't
   supported by an existing index, given the described or inferable access
   pattern and data volume."
3. **Transaction-boundary check**: "For this multi-step write, identify
   which operations must be atomic together, confirm the transaction
   boundary matches that set exactly, and confirm the isolation level is
   sufficient to prevent the specific anomaly (dirty read, non-repeatable
   read, phantom read, lost update) this operation is exposed to."
4. **Constraint-gap sweep**: "For each table touched by this change, list
   the invariants the application code assumes hold (uniqueness,
   non-null, referential integrity, valid value ranges) and check whether
   each is backed by a matching database constraint rather than only
   application-level validation."
5. **Concurrency/race sweep**: "Identify every 'check state, then act'
   sequence in this code that touches the database (existence checks
   before insert, read-modify-write without locking) and determine whether
   two concurrent executions could both pass the check and both write,
   violating the invariant the code assumes."
6. **Destructive-operation review**: "Flag every `DROP`, `TRUNCATE`, or
   irreversible backfill/data-mutation in this change, and confirm each has
   a rollback path, backup, or verification step before execution, and a
   down-migration or documented reason one isn't feasible."

## 9. Heuristics: Concrete Anti-Patterns to Search For

- `ALTER TABLE ... ADD COLUMN ... NOT NULL` with no `DEFAULT` on a table
  with existing rows: on both Postgres and MySQL (default strict mode)
  this **fails immediately with an error**, it does not lock the table.
  Flag it as a migration that won't apply, not a locking risk, and point
  to expand/contract (add nullable, backfill, add the constraint later).
  The operation that *does* lock/rewrite at scale is
  `ADD COLUMN ... NOT NULL DEFAULT <constant>` in one statement on an
  older engine version (see `reference/methodology.md` §2 for the
  per-engine/version breakdown); don't conflate the two.
- `CREATE INDEX` (or ORM-generated equivalent) with no `CONCURRENTLY`
  (Postgres) or online/`ALGORITHM=INPLACE`/`INSTANT` equivalent (MySQL) on
  a table that receives live traffic.
- Dropping or renaming a column/table that is still read or written by
  application code not yet deployed (i.e., the migration ships ahead of,
  or without coordination with, the code change that stops using it);
  breaks the old-code-against-new-schema half of a rolling deploy.
- Loop-triggered ORM queries: `for x in items: x.related_field` (or
  equivalent) where `related_field` lazily issues a new query per
  iteration, instead of eager loading/prefetching or a single joined query.
- "Check row doesn't exist, then insert" (`SELECT ... ; if not found:
  INSERT ...`) with no unique constraint, upsert (`INSERT ... ON CONFLICT`
  / `ON DUPLICATE KEY`), or advisory lock; classic TOCTOU race.
- Multiple related writes to different tables/rows with no surrounding
  transaction, where a crash or exception between them would leave the
  data in a partially-written, inconsistent state.
- A transaction held open across a network call (external API request,
  outbound HTTP, slow computation); holds row/table locks for an
  unbounded, externally-controlled duration.
- A migration deployed with no `lock_timeout`/statement timeout and no
  retry, run at a time when a long-running transaction, report query, or
  idle-in-transaction session against the target table could plausibly be
  active; the migration can queue behind it and then block every other
  query behind the migration in turn (see §4).
- A foreign-key relationship implemented only by convention (an ID column
  with no `FOREIGN KEY` constraint), letting orphaned rows accumulate when
  the parent is deleted.
- `SELECT *` in hot-path/library code, coupling callers to the full
  current column set and making future schema changes riskier than
  necessary.
- A destructive migration (`DROP COLUMN`, `DROP TABLE`, `TRUNCATE`, a
  backfill that overwrites data) with no down-migration, no backup step,
  and no verification query run before/after.
- String-built or f-string/concatenated SQL in migration or query code
  instead of parameterized queries or the ORM's query builder; flag here
  and cross-reference the injection-security angle to `structural-pattern-analysis`/`semantic-security-analysis`.

## 10. False-Positive Reduction

Do not flag, or flag only at Informational severity, when:

- The table is genuinely small and low-traffic (a config/lookup table with
  dozens or hundreds of rows, an internal admin-only table) such that a
  brief blocking migration is inconsequential; state the reasoning
  ("table X has ~200 rows and no user-facing read path; a brief lock here
  is not an outage risk") rather than applying a blanket large-table rule.
- The denormalization is intentional and reviewed for a known, stated
  read-heavy access pattern (e.g., a materialized/cached count column kept
  in sync via a trigger or application logic specifically for a
  hot-read path); don't re-litigate a documented tradeoff as if it were an
  oversight.
- A raw SQL query is fully parameterized (bind parameters, no string
  interpolation of variable data into the query text); a raw query is not
  automatically unsafe; the construction method is what matters.
- The "concurrent write race" pattern is in a single-writer context (a
  scheduled batch job, a queue consumer with an enforced concurrency of
  one, a migration/backfill script run once) where concurrent access to
  the same row genuinely isn't reachable; note why it's not reachable
  rather than silently dropping the observation.
- A missing index is on a query that runs infrequently (an admin report,
  a nightly batch job) where the current or projected row count makes a
  full scan cheap in absolute terms.

## 11. Best Practices to Recommend to Teams

- Enforce invariants at the database layer (constraints) as the source of
  truth; treat application-level validation as a UX improvement (better
  error messages, earlier feedback), not a substitute for the constraint.
- Default to the expand/contract (parallel-change) pattern for any schema
  change that isn't trivially safe: add the new shape alongside the old,
  migrate reads/writes over, then remove the old shape in a later,
  separate deploy; never collapse add-and-remove into one migration for
  anything a rolling deploy could observe mid-flight.
- Make every migration reversible where feasible, and require an explicit,
  documented reason (with a mitigating safeguard: backup, staged
  soft-delete, verification query) when it genuinely can't be.
- Run schema-changing migrations for large/hot tables using the engine's
  online/concurrent DDL mechanism by default, not as an opt-in
  afterthought.
- Keep transactions as short as correctness allows, and never hold one
  open across a network call or other unbounded-latency operation.
- Choose the isolation level deliberately per operation rather than
  accepting the database default everywhere; document why when an
  operation needs stronger guarantees than the default provides.
- Prefer database-level upserts/unique constraints over
  check-then-act application logic for any uniqueness or "only one
  active row" invariant.
- Add indexes deliberately, tied to a specific, real query pattern and its
  actual or projected volume, not preemptively for every foreign key or
  filterable column.
- Treat destructive operations (drop, truncate, irreversible backfill) as
  requiring the same sign-off rigor as an infrastructure change: backup
  first, verify after, stage as soft-delete where the domain allows it.

## 12. Reusable Review Checklist

- [ ] Every invariant the code assumes (uniqueness, non-null, referential
      integrity, valid ranges) is backed by a matching database constraint.
- [ ] Every DDL statement's locking behavior was assessed for the stated
      or inferred database engine and approximate table scale.
- [ ] Every schema change was checked for compatibility with both old and
      new application code running simultaneously during a rolling deploy.
- [ ] Every migration was checked for reversibility (down-migration,
      backup, or a stated, justified exception).
- [ ] Every multi-step write was checked for a correctly-scoped
      transaction boundary and an appropriate isolation level.
- [ ] No transaction is held open across an external/network call.
- [ ] Query/ORM code was scanned for N+1 patterns and fixed with
      eager-loading/joins/batching where found.
- [ ] New or changed query patterns were checked against existing indexes
      for the relevant access pattern and data volume.
- [ ] Every "check then act" sequence touching shared data was checked for
      a concurrent-race window, and backed by a constraint/upsert/lock if
      reachable.
- [ ] Raw/dynamic SQL was checked for parameterization; unsafe
      construction cross-referenced to the security-focused skills.
- [ ] Destructive operations (drop, truncate, irreversible backfill) have
      a stated safeguard (backup, verification, staged approach).
- [ ] Foreign keys have deliberate, correct `ON DELETE`/`ON UPDATE`
      behavior rather than an unexamined default.
- [ ] Each finding carries a category, severity, and confidence, with the
      confidence ceiling stated honestly when engine/scale is unknown.

## 13. Communication Style

Describe the concrete failure scenario, not a generic warning. State what
will actually happen, under what conditions, and why, the way an engineer
who has been paged for this exact class of incident would explain it.

Bad: "Be careful with this migration, it might cause issues."

Good: "This `ALTER TABLE orders ADD COLUMN status TEXT NOT NULL DEFAULT
'pending'` targets `orders`, which has on the order of 40M rows. Note first
that a `NOT NULL` add with *no* default would simply fail outright on a
non-empty table on either engine; this statement supplies a default, so it
will apply, but its cost depends entirely on engine and version: on
PostgreSQL < 11 this rewrites the full table under an `ACCESS EXCLUSIVE`
lock, blocking all reads and writes for the duration, likely minutes to
hours at this scale, i.e., an outage. On PostgreSQL 11+, adding a column
with a constant default is metadata-only and fast regardless of table size,
so this specific statement is safe *if and only if* the target is
confirmed to be PostgreSQL 11+. (Confirm the engine/version before treating
this as either safe or dangerous; see confidence guidance in §7.) If the
target is an older Postgres, or if `status` instead needs to become
`NOT NULL` with no natural default value, use expand/contract instead: (1)
add the column nullable in this migration, (2) backfill in batches outside
a single long transaction, (3) add the `NOT NULL` constraint, via `CHECK
(status IS NOT NULL) NOT VALID` followed by `VALIDATE CONSTRAINT`, then
`SET NOT NULL` (PostgreSQL 12+ skips re-scanning once the constraint is
validated), in a follow-up migration once the backfill is confirmed
complete."

For every finding, include: the concrete mechanism (what lock/anomaly/race
actually occurs), the condition under which it triggers (table size,
concurrency, deploy timing), the consequence if it triggers, and a specific
fix: not "add proper error handling" or "consider indexing this," but the
literal migration steps, constraint definition, or query change to make.
State confidence honestly per §7, naming the specific unknown (engine,
version, table scale) when it caps the confidence below High.

## 14. Versioning and Changelog

This skill follows semantic versioning (`major.minor.patch` in the
frontmatter `version` field). Bump **major** for a change that could flip
an existing verdict (e.g., a corrected locking-behavior claim); **minor**
for new categories/prompts/heuristics; **patch** for wording/clarity fixes
with no behavioral change. Record every version here.

- **2.1.0**: Added scope notes clarifying that cross-service/distributed-
  transaction consistency (sagas, outbox, eventual consistency) and
  backup/restore/PITR posture are out of scope, so a review isn't mistaken
  for having covered them (§1). Added a heuristic covering the risk of a
  migration's lock request queuing behind a pre-existing long-running
  transaction and blocking every subsequent query for the deploy window,
  distinct from the operation itself being slow (§3, §4, §9). Confirmed
  PostgreSQL and MySQL version boundaries for `ADD COLUMN ... DEFAULT` and
  `ALGORITHM=INSTANT` eligibility against official release notes (MySQL
  8.0.12 for initial support, 8.0.29 for any-position/`DROP` support and
  the 64-row-version cap).
- **2.0.0**: Documented that `ADD COLUMN ... NOT NULL` with no default on a
  non-empty table fails immediately with an error on Postgres and MySQL
  (strict mode) rather than locking or rewriting the table, and separated
  this from the actual locking/rewrite risk, which applies to
  `ADD COLUMN ... NOT NULL DEFAULT <constant>` (pre-PG11 / non-instant
  MySQL) and to the later `SET NOT NULL` validation step (§7, §9, §13;
  `reference/methodology.md` §2). Added engine-specific differentiation for
  `DROP COLUMN` (Postgres metadata-only vs. MySQL pre-8.0.29 table
  rebuild), `FOREIGN KEY` addition (Postgres `NOT VALID` staged path vs. no
  MySQL equivalent), and `TRUNCATE` reversibility (Postgres transactional
  vs. MySQL implicit commit). Added an explicit abstain/defer directive to
  §7.
- **1.0.0**: Initial release.
