# Database & Data-Integrity Review: Methodology Reference

This reference expands on `SKILL.md` with the underlying technical detail:
ACID and transaction-isolation semantics, a zero-downtime migration pattern
reference by change type, an N+1/indexing primer, and the source list this
skill is synthesized from.

## 1. ACID Properties and Transaction Isolation Levels

### The ACID properties

- **Atomicity**: a transaction's writes either all happen or none happen;
  there is no partially-applied state visible after a crash or abort.
- **Consistency**: a transaction moves the database from one valid state
  to another, respecting all constraints (referential integrity, unique,
  check) and application-defined invariants that are properly enforced by
  those constraints.
- **Isolation**: concurrent transactions appear (to the degree the chosen
  isolation level guarantees) as if they ran one at a time, not
  interleaved in a way that produces inconsistent reads or lost writes.
- **Durability**: once a transaction commits, its effects survive a
  subsequent crash (written to durable storage / WAL before acknowledging
  commit).

Isolation is the property with the most practical nuance for review,
because the ANSI SQL standard defines isolation levels not by what they
guarantee positively but by which **anomalies** they permit. Weaker
isolation levels are faster/more concurrent but permit more anomalies.

### The three classic anomalies (ANSI SQL definitions)

- **Dirty read**: a transaction reads a row that another, still-uncommitted
  transaction has modified. If that other transaction rolls back, the
  first transaction has read data that never really existed.
- **Non-repeatable read**: a transaction reads the same row twice and gets
  different values, because another transaction committed a modification
  to that row in between the two reads within the first transaction.
- **Phantom read**: a transaction re-runs the same range query twice and
  sees a different *set* of rows (rows appeared or disappeared), because
  another transaction inserted or deleted rows matching the query's
  predicate in between.

A fourth, related anomaly not part of the original ANSI three but central
to Berenson et al.'s critique and highly relevant in practice:

- **Lost update**: two transactions both read the same row, both compute a
  new value based on that read, and both write it back; the second write
  overwrites the first without incorporating it, silently losing the first
  transaction's update. Classic case: two concurrent `balance = balance -
  10` operations implemented as read-then-write instead of an atomic
  `UPDATE ... SET balance = balance - 10`.

### The four ANSI SQL isolation levels

| Level | Dirty read | Non-repeatable read | Phantom read | Lost update |
|---|---|---|---|---|
| **Read Uncommitted** | Possible | Possible | Possible | Possible |
| **Read Committed** | Prevented | Possible | Possible | Possible |
| **Repeatable Read** | Prevented | Prevented | Possible (permitted by spec; many engines prevent it in practice) | Possible under naive read-then-write |
| **Serializable** | Prevented | Prevented | Prevented | Prevented (transactions behave as if fully serial) |

Notes on real-engine behavior versus the spec (important for review: the
spec sets a *ceiling* on permitted anomalies, not a guarantee every engine
uses that ceiling):

- **PostgreSQL**: `Read Committed` is the default. Postgres's `Repeatable
  Read` (its implementation, built on snapshot isolation / MVCC) in
  practice already prevents phantom reads for that transaction's view, and
  its `Serializable` level uses Serializable Snapshot Isolation (SSI),
  detecting and aborting transactions whose interleaving would be
  non-serializable rather than blocking with heavy locking.
- **MySQL/InnoDB**: `Repeatable Read` is the default (a deliberate
  divergence from the SQL-standard-common default of Read Committed).
  InnoDB's Repeatable Read uses next-key locking / gap locks, which in
  practice also prevents most phantom reads for locking reads, unlike the
  ANSI-standard baseline.
- Because actual anomaly prevention at a given level varies by engine,
  **name the engine when asserting what a given isolation level does or
  doesn't prevent**: the ANSI table above is the theoretical baseline, not
  a guarantee for any specific database.

### Choosing a level

- **Read Committed**: the right default for most OLTP operations: simple
  reads, single-row updates, and workloads where each statement's
  consistency (not the whole transaction's) is what matters. Cheapest in
  terms of locking/contention.
- **Repeatable Read**: needed when a transaction must see a *consistent
  snapshot* across multiple statements, e.g., generating a report or
  performing a calculation that reads several related rows/tables and must
  not see a value change between those reads within the same transaction.
- **Serializable**: needed when the operation's correctness depends on
  preventing every anomaly, most commonly when a transaction reads data to
  decide whether to write (read-then-conditionally-write) and that decision
  must be safe under true concurrent execution, e.g., enforcing an
  invariant across rows that a single-row unique constraint can't express
  (a `CHECK` that spans multiple rows, like "the sum of allocations for
  this budget must not exceed the budget total"). Serializable is the most
  expensive: expect more transaction aborts/retries under contention (in
  Postgres's SSI) or more blocking (in traditional locking implementations),
  and design the caller to retry on serialization failure.
- Prefer an explicit database constraint (unique index, exclusion
  constraint, `CHECK`) over raising the isolation level whenever the
  invariant can be expressed that way: a constraint is enforced
  unconditionally and is cheaper than serializable isolation used purely
  as a substitute for one.

## 2. Zero-Downtime Migration Pattern: Expand / Contract (Parallel Change)

The core pattern, applicable to nearly every non-trivial schema change: split
one migration into multiple, independently-deployable steps so that at every
point in time, both the currently-running old code and the about-to-deploy
new code work correctly against the schema as it exists at that moment.

**Generic sequence:**
1. **Expand**: add the new schema element (column, table, index) without
   removing or repurposing anything the old code depends on. The schema now
   supports both old and new code simultaneously.
2. **Backfill**: populate the new element for existing rows, out of band,
   in small batches (not one long transaction), so it doesn't hold locks or
   bloat the transaction log.
3. **Add constraints**: once backfill is confirmed complete, add the
   constraint that depends on full data (`NOT NULL`, `FOREIGN KEY`,
   `UNIQUE`), ideally using the engine's non-blocking validation path
   (e.g., Postgres `CHECK ... NOT VALID` followed by a separate `VALIDATE
   CONSTRAINT`, which takes only a brief lock to validate rather than
   blocking for the full scan).
4. **Deploy code that uses the new shape**: ship the application change
   that reads/writes the new element, now that the schema fully supports
   it.
5. **Contract**: in a later, separate deploy once the old code path is
   confirmed no longer running anywhere, remove the old element (drop the
   old column, table, or index) that's no longer referenced.

This is commonly called **expand and contract** or **parallel change**
(the latter term as used in Fowler's evolutionary-database-design
writing). The essential discipline is: **never combine an "add" that new
code needs with a "remove" that old code still needs in the same
deployable migration**: the two must be separated by at least one full
deploy cycle so there is always a schema state that satisfies both code
versions.

### Applied to common change types

**Add a required (`NOT NULL`) column**
1. Add the column nullable, with no `NOT NULL` yet.
2. Backfill existing rows in batches.
3. Deploy application code that always writes the column going forward.
4. Add the `NOT NULL` constraint (via non-blocking validation where the
   engine supports it) once backfill is verified complete for all rows.
5. (Optional contract step) If a default was used as an interim measure,
   remove it once no longer needed.

**Rename a column**
1. Add the new column (nullable) alongside the old one.
2. Backfill the new column from the old column's values.
3. Deploy application code that writes to *both* columns (dual write) and
   reads from the new column, falling back to the old if needed.
4. Once all instances of old code are confirmed retired, deploy code that
   writes/reads only the new column.
5. Drop the old column in a later, separate migration (contract).
A single-step `RENAME COLUMN` is safe only when it is certain no other
running process (old app version, a report, another service) references
the old name; rarely a safe assumption during a rolling deploy.

**Change a column's type**
1. Add a new column with the target type.
2. Backfill it by casting/converting values from the old column.
3. Dual-write both columns from application code during the transition.
4. Switch reads to the new column once backfill and dual-write are
   verified consistent.
5. Drop the old column later (contract).
A direct `ALTER COLUMN ... TYPE` is sometimes safe and fast if the engine
can prove the conversion doesn't require rewriting every row (e.g.,
widening `varchar(50)` to `varchar(100)` in Postgres is metadata-only), but
any conversion that can fail or truncate data (`text` → `integer`,
narrowing a `varchar`, changing numeric precision) should go through the
expand/contract path instead of an in-place `ALTER`.

**Drop a column**
1. Confirm no running code (including not-yet-fully-rolled-back old
   versions, background jobs, and reporting/analytics queries) reads or
   writes the column.
2. Deploy application code that stops referencing the column first, as its
   own deploy.
3. Only once that deploy is fully rolled out and confirmed, drop the column
   in a subsequent migration.
Dropping a column in the same deploy that removes the last application
reference to it (rather than a deploy *after* that reference is confirmed
gone from every running instance) is the most common "worked in staging,
broke production during rollout" migration mistake.

### Locking behavior notes for common operations (name the engine!)

- **`ADD COLUMN` with no default, nullable**: metadata-only on modern
  Postgres (fast, no rewrite) and on MySQL/InnoDB with `ALGORITHM=INSTANT`
  (available MySQL 8.0.12+, but restricted to adding at the end of the
  table before 8.0.29, unsupported with certain table options such as
  `ROW_FORMAT=COMPRESSED` or a full-text index, and capped at 64 instant
  changes per table before a rebuild is forced). Treat as safe on current
  versions of both; verify version and table options if targeting an older
  release or a restricted table.
- **`ADD COLUMN ... NOT NULL` with genuinely no default, on a non-empty
  table**: **this does not lock or rewrite the table on either engine: it
  fails immediately with an error** (Postgres: `column "x" contains null
  values`; MySQL in the default strict SQL mode: `Field 'x' doesn't have a
  default value`), because there is no value to backfill into existing
  rows. Do not flag this as a locking risk; flag it as a migration that
  will simply fail to apply, and point the author to the expand/contract
  sequence below (add nullable → backfill → add the `NOT NULL` constraint
  in a later step) instead. The two claims to keep distinct:
  - `ADD COLUMN ... NOT NULL DEFAULT <constant>` in one statement *does*
    succeed on a non-empty table (the default backfills every row); see
    below for its cost, which is the operation people actually mean when
    they say "unsafe NOT NULL column add."
  - The final `ALTER COLUMN ... SET NOT NULL` step of an expand/contract
    sequence (after nullable-add + backfill) *does* require a full-table
    scan under an `ACCESS EXCLUSIVE` lock on Postgres to verify no `NULL`
    remains; shorter than a rewrite (no data pages are rewritten, only
    read) but still locking on a large table. Avoid it with: add
    `CHECK (col IS NOT NULL) NOT VALID`, run `VALIDATE CONSTRAINT`
    (brief lock, no long scan block on writes), then `SET NOT NULL`; PostgreSQL
    12+ detects the already-validated constraint and skips re-scanning.
- **`ADD COLUMN ... NOT NULL DEFAULT <constant>`** in one statement, on a
  non-empty table: succeeds (unlike the no-default case above), but the
  cost differs sharply by engine and version:
  - **Postgres 11+**: metadata-only fast path: the default is recorded in
    the catalog and applied lazily on read; existing rows are not rewritten.
    Safe at any table size.
  - **Postgres < 11**: rewrites the entire table under an `ACCESS
    EXCLUSIVE` lock, writing the default into every existing row; blocks
    all reads and writes for the duration, which scales with table size
    (minutes to hours on a multi-million-row table).
  - **MySQL/InnoDB 8.0.12+**: eligible for `ALGORITHM=INSTANT` (subject to
    the same trailing-column/table-option/64-change limits noted above);
    metadata-only and fast when eligible.
  - **MySQL/InnoDB, older versions or when INSTANT is ineligible**: uses
    `ALGORITHM=INPLACE` (or `COPY` on very old versions); rebuilds the
    table. `INPLACE` permits concurrent DML during the rebuild but the
    rebuild itself can still take a long time on a large table, and it
    takes brief exclusive metadata locks at the start and end.
  - **Always verify the actual engine and version** before asserting this
    is safe: do not generalize "modern engine" across both Postgres and
    MySQL without checking each independently, since their fast-path
    version cutoffs and eligibility rules are unrelated to each other.
- **`CREATE INDEX`**: takes a lock that blocks writes to the table for the
  duration of the build unless created with the engine's online/concurrent
  option: `CREATE INDEX CONCURRENTLY` on Postgres (takes longer, doesn't
  block writes, but cannot run inside a transaction block and can fail
  leaving an invalid index needing cleanup), or MySQL's default online DDL
  for most index types (`ALGORITHM=INPLACE`, non-blocking for regular
  secondary indexes on InnoDB in modern MySQL).
- **`DROP COLUMN`**: **behavior differs sharply by engine; do not describe
  this as uniformly fast:**
  - **Postgres**: metadata-only: the column is marked dropped in the
    catalog and its storage reclaimed later (by `VACUUM`/autovacuum, or
    immediately on the next `VACUUM FULL`/table rewrite). Fast regardless
    of table size.
  - **MySQL/InnoDB 8.0.29+**: eligible for `ALGORITHM=INSTANT` (subject to
    the row-version-limit and table-option restrictions noted above);
    fast when eligible.
  - **MySQL/InnoDB < 8.0.29, or when INSTANT is ineligible**: requires a
    full table rebuild (`ALGORITHM=INPLACE`, or `COPY` on old versions);
    concurrent DML is permitted under `INPLACE` but the rebuild duration
    scales with table size, and it is not the "instant, metadata-only"
    operation the Postgres case is. Verify version before assuming this is
    cheap on MySQL.
  - On both engines the data is destroyed immediately and irreversibly
    once the statement commits; the primary review risk here is
    irreversible data loss and code-compatibility (is anything still
    reading this column?), not lock duration, but do not tell a reviewer
    "this is always fast" without naming the engine and version.
- **`DROP TABLE`**: metadata-only and fast on both Postgres and MySQL
  regardless of table size; the risk is exclusively data loss and
  code-compatibility, not lock duration.
- **`ALTER COLUMN TYPE`**: safety and cost vary enormously by the
  specific from/to type pair and engine; never assume it's safe without
  checking whether the specific conversion requires a table rewrite on the
  target engine/version.
- **Adding a `FOREIGN KEY`**: requires scanning the referencing table to
  validate existing rows. **Postgres** can add the constraint as `NOT
  VALID` first (instant, only a brief lock to add the constraint
  definition) followed by a separate, non-blocking `VALIDATE CONSTRAINT`
  that scans without holding a long-lived exclusive lock on the table.
  **MySQL/InnoDB has no `NOT VALID`-equivalent staged-validation path**: adding a foreign key validates the full referencing table as part of the
  single `ALTER TABLE` statement; treat FK addition on a large, live MySQL
  table as a real locking/duration risk with no lower-risk native
  alternative (consider a maintenance window, an external online-schema-
  change tool such as `gh-ost`/`pt-online-schema-change`, or deferring
  enforcement to the application layer with a documented risk acceptance).
- **`TRUNCATE`**: fast on both engines, but **not equivalent in
  reversibility**: on Postgres, `TRUNCATE` is transactional: if issued
  inside a transaction that hasn't committed, it can still be rolled back.
  On MySQL, `TRUNCATE TABLE` causes an implicit commit and **cannot be
  rolled back** at all, even inside an explicit transaction, and resets
  `AUTO_INCREMENT`. Neither engine supports scoping `TRUNCATE` with a
  `WHERE` clause; treat as equivalent in blast radius to `DROP` + recreate
  for review purposes, and treat the MySQL case as strictly less
  recoverable than the Postgres case.

## 3. N+1 Queries and Indexing Fundamentals

### N+1 detection

The pattern: one query fetches a list of N parent rows, then the code loops
over those rows and issues one additional query per row to fetch related
data: N+1 total queries where 1 (or a small constant number) would
suffice. Detection signals:
- A loop (`for`, `.map`, `.forEach`, list comprehension) over a
  previously-queried collection, where the loop body accesses a
  relationship/associated-object property that the ORM lazily loads on
  first access.
- ORM-specific lazy-loading tells: accessing a `belongsTo`/`hasMany`/
  navigation property without a prior explicit eager-load call
  (`.includes`, `.preload`, `.with`, `JOIN FETCH`, `select_related`/
  `prefetch_related` in Django, `.Include()` in EF Core, `joinedload`/
  `selectinload` in SQLAlchemy).
- The fix is always one of: an eager load (join or a single `WHERE ... IN
  (...)` batched query) issued before the loop, or restructuring the query
  to fetch everything needed in one round trip in the first place.
- N+1 is easy to miss in review because it is invisible at small data
  volumes: a 5-row test fixture produces 6 queries, unremarkable; the same
  code against 50,000 rows produces 50,001 queries, a production incident.
  Judge severity by projected/realistic row counts, not the count visible
  in tests or fixtures.

### Indexing fundamentals

- **Single-column index**: supports equality and range lookups/sorts on
  that one column efficiently. Sufficient when queries filter/sort on that
  column alone.
- **Composite (multi-column) index**: supports queries that filter/sort on
  a *combination* of columns, but only efficiently in a left-to-right
  prefix of the index's column order (an index on `(a, b, c)` serves
  queries filtering on `a`, on `a+b`, or on `a+b+c`, but not efficiently on
  `b` alone or `c` alone). Column order matters: put the column(s) used in
  equality filters before the column(s) used for range filters or sorting,
  and put the highest-selectivity (most distinct values) equality column
  first where multiple equality columns are combined, all else equal.
- **When composite beats multiple single-column indexes**: when a query
  filters on more than one column together and the engine would otherwise
  have to intersect two separate index scans (more expensive) or fall back
  to scanning one index and filtering the rest in memory. A composite
  index matching the actual filter combination lets the engine satisfy the
  whole predicate from one index lookup.
- **Covering index**: a composite index that includes every column a
  query needs (in its key columns or, on engines that support it, as
  non-key "included"/`INCLUDE` columns), letting the query be answered
  entirely from the index without a lookup back into the main table
  ("index-only scan"). Valuable for hot, narrow, frequently-run queries;
  not worth the extra write cost and storage for infrequent or wide
  queries.
- **Write-cost tradeoff**: every index is maintained on every insert,
  update (of an indexed column), and delete. A table with many indexes
  optimized for read patterns that don't actually occur imposes real,
  ongoing write overhead for no benefit; treat "add an index" as a
  proposal that must name the query it serves and the volume that makes it
  worth the tradeoff, not a default response to any unindexed column.
- **When an index won't help**: very low-cardinality columns used alone
  (e.g., a boolean flag with a 90/10 split may not benefit from a
  standalone index, since the query planner may reasonably choose a full
  scan over an index scan touching most of the table anyway), or tables
  small enough that a full scan is already fast in absolute terms.

## 4. Sources

This methodology is synthesized from established, public relational-
database and transaction-processing literature and official engine
documentation, not reverse-engineered from any single vendor's product:

- ANSI SQL standard definitions of transaction isolation levels and the
  dirty-read / non-repeatable-read / phantom-read anomalies (ANSI/ISO SQL
  standard, transaction isolation clauses).
- Berenson, H., Bernstein, P., Gray, J., Melton, J., O'Neil, E., O'Neil, P.:
  *"A Critique of ANSI SQL Isolation Levels"* (ACM SIGMOD, 1995), the
  standard academic reference critiquing and clarifying the ANSI isolation
  definitions, including the lost-update anomaly and snapshot isolation's
  relationship to the ANSI levels.
- PostgreSQL official documentation: Transaction Isolation
  (postgresql.org/docs, "Transaction Isolation" chapter) and DDL/locking
  documentation for `ALTER TABLE`, `CREATE INDEX CONCURRENTLY`, and
  constraint validation (`NOT VALID` / `VALIDATE CONSTRAINT`) behavior.
- MySQL/InnoDB official documentation: InnoDB transaction isolation
  levels, locking reads, and Online DDL (`ALGORITHM=INSTANT`/`INPLACE`/
  `COPY`) operation support tables.
- Martin Fowler and the ThoughtWorks/martinfowler.com body of writing on
  evolutionary database design, commonly cited under the terms "expand and
  contract" and "parallel change," describing the multi-deploy pattern for
  backward-and-forward-compatible schema migrations during continuous
  delivery.
- General relational-database normalization theory (Codd's normal forms)
  and the standard, widely-taught tradeoff between normalization
  (integrity, no update anomalies) and denormalization (read performance at
  the cost of duplicated/derived data requiring explicit consistency
  management).
- Standard, widely-taught B-tree/B+-tree indexing fundamentals as
  implemented by mainstream relational engines (single-column vs.
  composite index column-order/prefix rules, covering indexes), as
  documented in the official indexing documentation of PostgreSQL and
  MySQL.

## 5. Versioning

This reference is versioned together with `SKILL.md` (see its §14
Changelog) and shares the same `version` value. Any change to the
locking-behavior tables in §2 or the isolation-anomaly table in §1 is at
minimum a **minor** bump; a correction to a previously-wrong claim (as in
2.0.0) is a **major** bump, since it can flip a verdict a prior review
rendered under this skill.
