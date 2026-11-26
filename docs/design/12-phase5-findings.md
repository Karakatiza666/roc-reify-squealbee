# Phase 5 findings

Date: 2026-11-23. Compiler: `nightly-reify-2026-11-15-ee91030` (`.roc-version`). Platforms: basic-cli 0.28.1 and basic-webserver 0.22.0, each bundling SQLite 3.49.1. Engines: PostgreSQL 15.18 (the private server of `scripts/pg15_local.sh`), SQLite 3.37.2 built from the pinned amalgamation without JSON1 (`scripts/sqlite_3372.sh`), and the system SQLite 3.46.1.

This file records what Phase 5 (05 §15: "writes") built, where 05 was incomplete, and the smallest faithful choice made in each case. It also records R14 to R16 (03). As with 06, 07 and 09 to 11, 05 stays the design, and these entries are inputs to its next revision. Entries marked **Open question** are the user's to decide.

## 1. Exit test

| Part of the exit test | Result |
| --- | --- |
| Differential write tests: the table and the RETURNING rows match plain Roc | **Pass on all three engines.** `tests/writes/main.roc` holds 24 cases. Each case has a plain-Roc model of its write (`inserted`, `upserted`, `ignored`, `updated_from`, ..) and, for each dialect, the package's DDL, a seed, the write's steps with the values they bind, and a translated read of the table afterwards. `tests/writes.py` runs every case on a fresh database. It compares the RETURNING rows (in order when the case says they come in input order) and the table with the model. Results: PostgreSQL 15.18, 24 checks; SQLite 3.37.2, 24; SQLite 3.46.1, 24; 0 failed. A run with three expected values changed by hand failed on exactly those three cases |
| The shapes | Insert of one row, both captured and literal, with absent `?:` fields and with the identity and a default left to the database. `insert_many` with one shape, with several shapes, and with no rows. `insert_from`. Upsert (`on_conflict` with `excluded` as `new`) and `on_conflict_ignore`. `update` with a captured value, a `?:` field set and one left absent (written NULL), a nullable field, a branch inside a field, and a branch around the whole row. `update_from`. `delete` with RETURNING. `delete_using`. `max_params` splitting at a limit, above it, across three statements, and across row shapes with RETURNING |
| Golden SQL per dialect; refactor tests | **Pass.** `tests/writes/main.roc` has 28 golden expects: 14 shapes, each on both dialects. It also has 5 refactor expects: one row against a list of one; a named patch against the same lambda inline; nested record updates and a field set to itself against one update; `a > b` against `b < a`; and a conflict key as a column against a one-field record. Each pair gives the same text and the same values. One more expect checks that no statement of the 7-placeholder dialects has more than 7. `all_tests.sh` diffs the cases against `tests/expected/writes.jsonl` |
| Must-not-compile, with controls | **9 new cases, each with a control** (`tests/must-not-compile/write_*.roc`, `tests/must-compile/write_*.roc`): a patch that changes nothing; an upsert patch that changes nothing (the message points to `on_conflict_ignore`); a conflict target that is not columns; a patch with no SQL form; an insert record that lacks a field; an `insert_from` query whose result is not the insert type; RETURNING on a database type without the capability `returning`; an insert of a `Dec` field on SQLite (03 R5); and a captured row with a `Sql.Date` field (F-5.9; since resolved, so that case is now a must-compile case). There is also 1 new must-compile case: `readable_generic` (R15). Each negative case was checked by `roc check` against its `.expected`, and each control passes. The full harness runs in `all_tests.sh` (§1, last row) |
| The runner: a split write in one transaction | **Pass.** `tests/runner/main.roc` has 5 new cases (17 in all) with a golden transcript. `insert_many` of two row shapes gives `BEGIN IMMEDIATE`, one statement per run, `COMMIT`, and RETURNING in input order. One shape gives one statement and no transaction. No rows sends nothing. A split insert run with `then` before a read gives each its own result. A failure of the second statement gives `ROLLBACK` and its classified error |
| e2e app extended with writes | **Pass on all four SQLite builds.** `examples/e2e/Club.roc` adds 12 write checks (34 in all) on two tables of its own. They cover: `insert` with RETURNING of the identity and the default; `insert_many` of three shapes, with RETURNING in input order; no rows; `update` with a captured value; an upsert; `on_conflict_ignore`; `delete` with RETURNING; the table afterwards; 16,383 pairs (32,766 placeholders, one statement); 16,384 pairs (two statements, one transaction); 16,384 pairs whose last row repeats a key, which fails in the second statement with `Unique({ constraint: "pairs.a" })` and writes nothing; and the count afterwards. All 34 pass on basic-cli and basic-webserver (3.49.1), and in pipe mode on 3.37.2 and 3.46.1 (`scripts/e2e.sh`) |
| R14, R15, R16 | **Done.** R14: 05 §11 now has `Pinned` and `Connection.begin!`. The code had them since Phase 4 (11 F-4.6). R15: `Sql.Readable` (F-5.10). R16: README and 05 §11 |
| `all_tests.sh`, `ci_local.sh`; the budget; Phases 1–4 green | **Pass.** `all_tests.sh` passes: the format check, the package's 113 expects, the write cases against their golden file, the runner, 93 must-not-compile cases and controls (74 before) with 0 failed, and the e2e apps on both platforms. In `ci_local.sh`, all four steps (`test`, `engines: postgres-15`, `engines: sqlite-3.37.2`, `engines: sqlite-system`) are `ok`:<br>• differential suite: 170, 171 and 171 checks;<br>• DDL cases: 29, 27 and 27;<br>• write cases: 24, 24 and 24;<br>• pipe e2e on 3.37.2 and 3.46.1;<br>• 0 failed anywhere.<br>`tests/expected/differential.jsonl` changed in one line: the SQLite grouping of `absent_fields` (F-5.4). Its engine results are unchanged. The budget holds (§3) |

## 2. Findings

### F-5.1 The builders (05 §3.7)

`Sql` gains:

- `insert(table, Code(new))`
- `insert_many(table, Code(List(new)))`
- `insert_from(table, Selected(db, new))`
- `update(table, Code(row -> Bool), Code(row -> row))`
- `update_from(table, other, Code((row, o -> Bool)), Code((row, o -> row)))`
- `delete(table, Code(row -> Bool))`
- `delete_using(table, other, Code((row, o -> Bool)))`

Their states are the nominal types `Sql.Insert(db, row)`, `Sql.Update(db, row)`, `Sql.Delete(db, row)` and `Sql.Returning(db, out)`, all over one internal record, `Sql.Write`. An insert takes:

- `on_conflict(|r| key, |old, new| patch)`, where `new` is `excluded`;
- `on_conflict_ignore(|r| key)`, which gives `DO NOTHING` (05 names only `on_conflict`; F-5.12).

Every write state takes `returning(|r| out)` only when the database type has `{ returning : {}, .. }`. Without it, the result is a type error that names the capability record (must-not-compile `write_returning_capability`). `ready()` gives `Prepared(db, Sql.Written)`, or `Prepared(db, List(out))` after `returning`.

The key of a conflict target is a column, or a tuple or record of columns. Anything else is refused at the key lambda.

### F-5.2 Rows known only at run time: data-only templates (`Batch`)

A captured row arrives at the `Code(new)` position whole, as one input (`Value([Input(k)])`). The translator never sees its fields one by one. A constant literal is translated as usual, and the statement is static (`insert_literal`). For a captured row or list, the statement cannot be finished at compile time: which fields are absent, and how many rows there are, are known only at run time. Rendering at run time would put the renderer in the binary (08 §7).

The choice: `Render.template` renders the statement at compile time with a **marker cell** in each column. It then cuts the text into a `Batch.Template`, which is plain data:

- the head and the tail (`ON CONFLICT ..`, `RETURNING ..`);
- for each column, its cell's text parts, holding `Cell` and `Param` marks;
- the dialect's placeholder style;
- `default_in_values`;
- `max_params`.

At run time, `Batch.expand` (internal; `src/Batch.roc`, 336 lines, tested through `tests/writes` and the runner) walks the bound row value (`Code.Value`: Record, Absent, List). It writes one statement per run of rows of one shape, numbering the placeholders and appending the row values to `pre`. It holds no AST and no renderer: the static budget binary still has 0 renderer markers (§3). `Sql.Payload` gained `batches : List({ step, template })`. `to_sql()`, `params()` and `run!` expand them. `then` and `all` rebase their input and `pre` indexes.

The cell's own text is kept, so a plugin's transform or a dialect's cast still applies to each cell. On PostgreSQL that gives `$1::BIGINT`.

### F-5.3 Absent fields, defaults and identity

- **PostgreSQL** writes every column, with `DEFAULT` for an absent `?:` field and for an identity column that the insert type lacks. A list of rows of any shapes is therefore one statement.
- **SQLite** has no `DEFAULT` in `VALUES`. It leaves those columns out, so each run of rows with the same absent fields is its own statement.
- A row with no column written becomes `DEFAULT VALUES`, one row per statement.

SQLite refuses `ON CONFLICT` after `DEFAULT VALUES` (the upsert grammar needs `VALUES` or `SELECT`). Such a write fails at the engine. It is not refused at the build: whether every field is absent is known only at run time. **Recorded, not handled.**

PostgreSQL takes an identity value from its sequence for a row that then conflicts, so ids after an upsert are not those of SQLite or of the model. The upsert cases compare names and scores, not ids.

### F-5.4 RETURNING order: input order, by contiguous runs — choice

05 left open the order of RETURNING rows for a multi-shape SQLite insert. Phase 1 grouped rows by shape (all rows of shape A, then all of shape B). This phase groups **runs of consecutive rows** of one shape instead. Each statement returns its rows in its `VALUES` order on both engines, as tested. The merged reply (F-5.5) is therefore in input order. That holds on both dialects, for literal rows and for captured rows.

The cost is more statements when shapes alternate (A B A gives 3 statements, not 2). The Phase 1 golden for `absent_fields` on SQLite changed in this way: 3 statements became 4. Its engine result is unchanged.

Input order is not a promise of SQL. PostgreSQL documents no order for `INSERT .. RETURNING` of a multi-row `VALUES`. Both engines give it today, and `tests/writes.py` checks it (`ordered`). For `update` and `delete`, RETURNING order is the engine's and is compared unordered.

### F-5.5 `max_params` splitting is atomic

Each statement holds as many rows as fit in `max_params` placeholders. The count is a row's own field values, so on PostgreSQL the rows of one statement can differ. A row that alone needs more placeholders than the limit is an error that names both numbers. Literal cells and `DEFAULT` take no placeholder.

When any step of a `Prepared` becomes more than one statement, the runner runs **the whole payload** in one transaction, as if `atomic()` had been called. The sub-statements' replies are merged back into one reply per original step: rows concatenated and `affected` summed. Decoding and `then` see one step.

Tested:

- On SQLite 3.37.2, 3.46.1 and 3.49.1 (e2e): 16,383 two-column rows are exactly 32,766 placeholders in one statement; 16,384 rows are two statements.
- A duplicate key in the second statement rolls back the first.
- PostgreSQL's limit (65,535) is not reached in tests. `tests/writes` uses two test dialects with `max_params: 7` to show the splitting on all engines with small goldens.

A payload that was already `atomic()` is not wrapped twice.

### F-5.6 Patches: only changed fields, refused when nothing changes

`Translate.changes` compares the patch's result record with the row:

- a field whose value is the row's own column is not written;
- a field that is absent in the result (`?:`) is written `NULL`;
- every other field becomes `SET column = value`.

A record update on a row with `?:` fields arrives from the compiler as a `Switch` on the optional field, with a record in each arm. The translator merges two record arms field by field into `CASE WHEN`. The same happens for a branch around the whole row (`if c then { ..r, f: 1 } else r` gives `SET f = CASE WHEN c THEN 1 ELSE f END`).

A patch that changes nothing is refused at the build: "this patch changes no field, so it would write nothing; return the row with at least one field changed (`{ ..row, field: value }`)". In an upsert, the message adds "to keep the row there, use `on_conflict_ignore`". When the patch lambda has a node, the refusal points at it, through `Translate.refuse`, which calls `Code.refuse_at` on the lambda's first node. An identity lambda such as `|p| p` has none, so its refusal is the compile-time crash at the `ready()` expression. That still reports the right line.

### F-5.7 `UPDATE .. FROM` names its target unaliased

- PostgreSQL refuses an unqualified RETURNING column that is also in the `FROM` table ("column reference \"id\" is ambiguous").
- SQLite 3.37.2 and 3.46.1 refuse the target's alias in RETURNING when there is a `FROM` ("no such column: t1.id"), but accept the table's name.

So `update_from` writes `UPDATE "members" SET .. FROM "teams" AS "t2" WHERE .. RETURNING "members"."id"`, which both accept. Other updates keep `AS "t1"`.

When several rows of `other` match one target row, the value written is the engine's choice on both engines. This is documented, not refused.

### F-5.8 Joined delete is `WHERE EXISTS` (F-1.6)

SQLite has no `DELETE .. USING`, so `delete_using(t, other, cond)` renders `DELETE FROM t AS t1 WHERE EXISTS (SELECT 1 FROM other AS t2 WHERE cond)` on both dialects. It is the same SQL everywhere, and the differential case passes on all three engines.

### F-5.9 Captured values of this package's column types — **resolved** (after Phase 5)

Phase 5 found that a captured value of `Sql.Date`, `Sql.Time`, `Sql.Timestamp`, `Sql.Uuid` or `Sql.JsonOf` (or a captured row holding one) was refused by the compiler: "cannot bind this value ... a value whose type holds an opaque type, at a `Code` position that names no format (`Code.Binds`)". These types are opaque, and a plain `Code` position binds only values whose shape it can see. This entry first said the fix was a fork change. **That was wrong:** `Code.Binds` already exists in the pinned fork (reifying.md, "Captured Values"), and roc-reify-surrealdb uses it (`Encode.Bind`, `filter_with`; 03, note after R20). The fix is package work, now done:

- **A bind format**, `Bind.Format` (internal, `src/Bind.roc`). The compiler runs a captured value's own `encoder_for` against it while the program runs, and hands the statement the bytes (`Code.Value` `Encoded`). The format writes every builtin (integers, floats, `Dec`, `Str`, `Bool`, records, lists, tuples, tags, and `Try(a, [Null])` as the value or `Err(Null)`), so a capture whose type a call fixes later (an unannotated generic helper) still binds. `Bind.decoded` reads the bytes back as the `Code.Value` of the type: a record by the field names of its `Code.Ty`, with `Absent` for a `?:` field the row leaves out. The run-time paths read it there: `Bind.param` for one placeholder, and `Sql`'s `expanded` for an insert's rows (`Batch.Template.fields` names the row's fields).
- **Encoders.** `Sql.Date`, `Sql.Time`, `Sql.Timestamp` and `Sql.Uuid` write their text form, the one their decoders read and SQLite stores (`YYYY-MM-DD`, `HH:MM:SS.ffffff`, `YYYY-MM-DDTHH:MM:SS.ffffffZ`, the canonical UUID). `Sql.JsonOf(a)` writes its JSON text (`Encoding.Json`, so `a` must be JSON-encodable). A document that JSON cannot write (a NaN float) is a `Bind` error when it is bound. Each binds as `Text` with the column's SQL type: on PostgreSQL the placeholder carries it (`$1::DATE`, `$1::JSONB`), and on SQLite the text is the stored value.
- **The SQL type of a captured value** comes from the column types the database knows (`Translate.Env.types`, `Sql.types_of`): the package's, the dialect's and the plugins'. A captured value of an opaque type that none of them maps is refused with "the type `Cents` has no column form: neither the package, the dialect nor a plugin of this database maps it" (must-not-compile `capture_unmapped_opaque`). One with no encoder in the format is the compiler's "cannot bind captured value" (`capture_opaque_no_encoder`).
- **Comparisons.** `Sql.Date`, `Sql.Time` and `Sql.Timestamp` now have `is_lt`, `is_lte`, `is_gt` and `is_gte`, and the four types a hand-written `is_eq` (a derived `is_eq` has no identity for `Code.prim`). All of them have SQL forms (`Sql.column_type_prims`), so `|p| p.joined > since` translates. The engines order the values as Roc does: PostgreSQL by value, SQLite by the fixed-width text that the package writes. A value written in another text form, for example by SQLite's `CURRENT_TIMESTAMP`, does not compare correctly on SQLite.
- **Builders.** These parameters are now `Code.Binds(Code(..), Bind.Format)`: `filter` and `filter_with` (of a query and of a `Selected`), `select` and `select_with`, `join`, `left_join`, `right_join`, `full_join`, `where_in`, `insert`, `insert_many`, `update` (test and patch), `update_from` (test and patch), `delete`, `delete_using`, and the patch of `on_conflict`. `Code.Binds(code, fmt)` is an alias of `code`, so every call site compiles unchanged. All existing tests and golden files were unchanged by the switch. Positions that still take plain `Code` are `order_by`, `group_by`, `aggregate`, `totals`, `limit`, `offset`, `returning`, the conflict keys, the window `select_w`, and the definitions (`check`, `default`, ..). The definitions keep plain `Code` because their lambdas are stored in the database, where nothing can be captured.
- **Tests.** Must-not-compile `write_opaque_capture` is now must-compile `write_opaque_capture`. It covers an insert of a captured row with every column type, a filter on a captured date and an update that sets a captured UUID, and its expects pin the SQL and the bound values. There are two new must-not-compile cases, each with a control (above). The differential suite has 7 new `column_types` cases on a fixture table `dated`: a date after a captured date, a date range, a time, a timestamp, a UUID, a nullable date, and comparisons in an output. The write cases have 6 new `column_types` cases: `insert_many` and `insert` with RETURNING of rows with every column type, an update that sets a captured UUID, a delete before a captured date, an upsert whose patch sets a captured date, and `Sql.JsonOf` documents. The documents run on PostgreSQL and on a new `sqlite+json1` target. On SQLite 3.37.2 without JSON1, that target must fail in its setup on `json_valid`, the same check the DDL cases make. The e2e app (`examples/e2e/Club.roc`) has 5 new checks that write and read these types through both platforms and in pipe mode.

**JSON1.** The package's DDL of a `Sql.JsonOf` column still needs the capability `json1` on SQLite (its CHECK calls `json_valid`; must-not-compile `schema_json_no_json1`). Binding a document does not: it is text, so `Sqlite.Db({})` can write and read a `Sql.JsonOf` field of a table made elsewhere (the e2e app's documents table, on 3.37.2). **Open question:** should a write of a `Sql.JsonOf` value also require `json1`, so that the rule is "JSON columns need JSON1" everywhere? **Recommendation:** no. Reads of such a column do not require it either, and nothing in the write calls a JSON function.

`Postgres.Timestamptz` is not bindable yet: it has no constructors or decoder (11), so no program can hold a value of it. A capture of one would be the compiler's "cannot bind captured value".

### F-5.10 `Sql.Readable` (03 R15)

`Sql` now has `row.Readable : where [row.Decode.Readable]`, and every `ready` that decodes rows requires `row.Sql.Readable`. An application can write a helper that is generic over the row type (`tests/must-compile/readable_generic.roc`: `everything : Sql.Table(Sql.Db(d, c), row, new) -> Sql.Prepared(Sql.Db(d, c), List(row)) where [d.Sql.Dialect, row.Sql.Readable]`), used at two row types and two dialects. `Decode` stays internal.

### F-5.11 Smaller additions

- **`Prepared.params()`** gives the bound values of each step, as `to_sql()` gives their text. The write tests need it, and so does any application that logs statements.
- **`Dialect.Pieces.parts`**, a read-only accessor of the text and placeholder parts, so that `Render.template` can cut the rendered text at the marker cells.
- **Tags in writes.** A payload-less tag union column binds as its tag name (`Bind`: `Tag(name, [])` gives `Text(name)`), and a tag in a `select` output (`insert_from`) renders as a text literal.
- **Tag equality in a filter** (`m.kind == Admin`) is still refused, as in Phase 2. The tests use other conditions.

### F-5.12 Identity columns in patches are not refused — **Open question**

The brief asks to refuse writing an identity column. In an insert, the insert type decides: a `NewRow` without `id` leaves it to the database, and a `NewRow` with `id ?: I64` may set it, which both engines allow. In an update, the translator does not know which column is the identity. `Sql.table("t")` carries no definition, and the definition (`define().identity(..)`) is a separate value that the builders never see (10 F-3.10). So `|r| { ..r, id: 5 }` is written, and the engine accepts it: PostgreSQL's `GENERATED BY DEFAULT` and SQLite's `INTEGER PRIMARY KEY` both do.

**Recommendation:** accept for now, and refuse it when tables carry their definition (the F-3.10 plumbing), with the message "`id` is the table's identity; an update cannot write it".

### F-5.13 Roc details met

- `Try.try` and `List.range` do not exist. Use `match`, and `U64.to(a, b)` with `Iter.fold`.
- A parameter named like an item of the module (`from`) clashes with it.
- A record update cannot add a field, and a record literal that lacks `?:` fields unifies with the type only under an annotation (`from_team : Team -> NewMember`).
- `==` on a type with no `is_eq` (`Translate.Ev`) is a compile error. A small `same_value` compares them.
- A must-not-compile case whose table type is left as `_` gets a second error ("polymorphic value") when the call it tests fails to type. The cases with a type error annotate the table with the database type instead.

## 3. Budget

`scripts/build_budget.sh`: "within the limits of 05 §14.3". The static program now cycles eight shapes: the six of Phase 4, an `update` with RETURNING, and an upsert of a captured row, which is a `Batch` template filled at run time. 100 of its 400 statements are writes. The script's check that every statement rendered now also counts `INSERT`, `UPDATE` and `DELETE`.

| Build | Phase 4 | Phase 5 (load 6 to 9) | Limit |
| --- | --- | --- | --- |
| `static_speed` (400 statements, `--opt=speed`) | 11.6 s, 1.01 GB, binary 987,872 B | 25.4 s, 1.01 GB, binary 1,233,056 B, **0 of 4 renderer markers** | 30 s, 4 GB |
| `dynamic_speed` | 82.6 s, 1.65 GB | 148.0 s, 1.65 GB | 150 s, 4 GB |
| `dynamic_dev` | 5.8 s, 1.00 GB | 12.1 s, 0.98 GB | 15 s, 8 GB |
| `runtime_one` | 7.4 s, 0.52 GB, binary 918,064 B | 19.5 s, 0.51 GB, binary 1,006,472 B, 1 of 4 markers | 30 s, 4 GB |

**The times of this run are not comparable with Phase 4's.** Other sessions were running heavy compiler builds and test suites on the machine during the run, with a load average of 6 to 9. `dynamic_speed` builds the design prototype, whose code did not change in this phase, and it still took 1.8 times as long as in Phase 4. `static_speed` took 2.2 times as long. So most of its increase is the load, and some may be the 100 write statements. Memory is unchanged. The binary grew by 245 KB: `Batch.expand` and the decoders of the RETURNING rows. **The renderer is still absent from the static binary.** `dynamic_speed` passed with 2 s to spare.

**Recommendation:** rerun `scripts/build_budget.sh` on an idle machine before Phase 5 is accepted. This run passed, but its margins are too thin to trust as a measurement.

## 4. What remains for later phases

- A plugin type's `to_param` in captured rows, and binding a captured `Postgres.Timestamptz` (F-5.9: captured values of the package's own column types now bind).
- Refusing an identity column in a patch (F-5.12).
- `DEFAULT VALUES` with an upsert on SQLite (F-5.3).
- PostgreSQL's 65,535-placeholder limit on a real server, with the PostgreSQL driver (Phase 9).
- Tag equality in filters (Phase 2's limit).

## 5. Open questions (summary)

1. **New public names**: `Sql.insert`, `Sql.insert_many`, `Sql.insert_from`, `Sql.update`, `Sql.update_from`, `Sql.delete`, `Sql.delete_using`, `on_conflict_ignore`, the state types `Sql.Insert`, `Sql.Update`, `Sql.Delete`, `Sql.Returning` (and the record `Sql.Write` they share), `Sql.Readable`, `Prepared.params`, `Dialect.Pieces.parts`. **Recommendation:** accept. `delete_using` is named after PostgreSQL's `USING`, although it renders `WHERE EXISTS`. `delete_where_exists` is the alternative.
2. **A split write makes the whole payload atomic** (F-5.5). **Recommendation:** accept. A partial batch is worse than a longer transaction, and `then` gives no other way to keep the parts apart.
3. **RETURNING in input order through contiguous runs** (F-5.4). **Recommendation:** accept. The cost is extra statements only when shapes alternate.
4. **Identity columns in patches** (F-5.12). **Recommendation:** refuse them once tables carry their definition.
5. **Captured opaque values** (F-5.9). Resolved with the fork's existing `Code.Binds`; no fork change is needed. What is left open is whether a write of a `Sql.JsonOf` value should require `json1` on SQLite. **Recommendation:** no (F-5.9).

## Budget rerun on a quieter machine (2026-11-24, after the `Code.Binds` change)

Load 3.6–5.9 (Phase 5's run had load 6–9 from other sessions' builds).

| Build | Time | Peak memory | Limit | Renderer markers |
| --- | --- | --- | --- | --- |
| `static_speed` | 12.7 s | 1.0 GB | 30 s | 0 of 4 |
| `dynamic_speed` | 71.7 s | 1.7 GB | 150 s | 0 of 4 |
| `dynamic_dev` | 5.8 s | 1.0 GB | 15 s | 0 of 4 |
| `runtime_one` | 8.6 s | 0.6 GB | 30 s | 1 of 4 |

The 148 s `dynamic_speed` of §3 was load, not a regression.
