# Design: three new dialects (MySQL, SQL Server, DuckDB)

Status: design, written by the design agent on 2026-11-25. Decisions R108 to R127 are in [`03-decisions.md`](03-decisions.md). Updated on 2026-11-25 after Phase 12.0 ([`20-phase12-findings.md`](20-phase12-findings.md)): the probe answers replace the [probe Pn] labels as [20 Pn], and decisions R131 to R139 change the rows that name them. Updated again on 2026-11-25 after Phase 12.1 (20 §8 to §13): decisions R140 to R146 change §2.6, §2.7, §3, §6 and §8. Updated again on 2026-11-25 after Phase 12.2 (20 §14 to §19): decisions R147 to R154 change §2.4, §2.5, §2.7, §3.2, §5.3, §8 and §10. Updated again on 2026-11-25 after Phase 12.3 (20 §20 to §25): decisions R155 to R165 change §2.1 (G13), §2.5 (G54), §2.7, §3.2, §3.4, §3.6, §6, §8 and §8.1. Updated again on 2026-11-25 after the follow-up 12.2b (20 §26 to §31): decisions R166 to R172 change §2.4, §3.2, §3.6, §6, §8 and §8.1. This document does not change code.
Binding input: the user's decision to add MySQL, T-SQL (SQL Server) and DuckDB before the release of version 0.0.1.
Read with: [`05-design.md`](05-design.md) §4, §5, §6, §7, §8, §9, §10, §11, §13, §14, §15.

## How to read this document

| Label | Meaning |
| --- | --- |
| [image] | Read from the local engine image or binary on 2026-11-25 (version string, file list). Nothing else was run |
| [docs] | From the engine's documentation, from memory. Not run |
| [probe Pn] | Not known. Phase 12.0 runs probe Pn (§9.1) on the engine. Where a decision depends on a probe, the decision names its fallback |
| [20 Pn], [20 F-x] | Run in Phase 12.0: probe Pn or finding F-x of [`20-phase12-findings.md`](20-phase12-findings.md) |
| [source: file:line] | Read in this repository at `cd7b294` |

Words used in the tables:

| Word | Meaning |
| --- | --- |
| Refuse (type) | The capability is absent from the dialect's `Caps` record. The builder method does not type-check. One must-not-compile case per gap |
| Refuse (render) | The dialect's compiler returns `NoForm` or `NeedsCapability`. In a static chain, `ready()` runs at compile time, so this is a compile-time crash with the message (05 §4.8). In a `Dynamic`, it is `Err(Unsupported)` at run time. One must-not-compile case per gap (static form) |
| Refuse (define) | `define()..done()` crashes when the schema list is evaluated (05 §4.1). One must-not-compile case per gap |
| Lower | The dialect's compiler writes an equivalent form. One golden case and one differential case per lowering |
| Document | No exact form exists, and a refusal would remove a common feature. The docs say what differs. The user must accept each such row (§10) |

---

## 1. Engine versions

| Engine | Version to support and test | Where it comes from | Floor | Why this version |
| --- | --- | --- | --- | --- |
| MySQL | 8.4 LTS. The image has MySQL 8.4.13 and MySQL Shell 8.4.10 [image] | Docker image `mysql:8.4` | 8.4.0 | The LTS line. 8.0 reached its end of life in 2026-04. 8.4 has `INTERSECT` and `EXCEPT` (8.0.31), `CHECK` constraints that it enforces (8.0.16), expression defaults (8.0.13), window functions, `JSON_TABLE`, `FOR SHARE`, `SKIP LOCKED`, `NOWAIT` [docs] |
| SQL Server | 2022 (16.x), Developer edition, image built 2026-11-05 [image] | Docker image `mcr.microsoft.com/mssql/server:2022-latest`, `ACCEPT_EULA=Y`, local tests only | 2022 | 2022 adds `IS [NOT] DISTINCT FROM`, the `WINDOW` clause, `GREATEST` and `LEAST`, `DATETRUNC` [docs]. Without `IS DISTINCT FROM`, the null-safe forms of 05 §5.4 need a longer lowering. The image has `sqlcmd` 18.7 and `bcp` in `/opt/mssql-tools18/bin` [image] |
| DuckDB | 2.0.1, pinned (the coordinator's instruction) [image: `select version()` gives `v2.0.1`] | CLI binary in `.tmp/duckdb/v2.0.1/duckdb`, tarball sha256 `b676268b...` (both full hashes are in 20 §1; they go into `scripts/env.sh` in 12.2, with the `libduckdb` hash of R138) | 2.0.1 | One pinned release. DuckDB changes behaviour between minor releases, so the floor moves only with a new pin and a full differential run |

Each engine is a test target. A program states the engine through its database type, as today (05 §4.1). Text is fixed at build time, so the floor is a contract: a feature newer than the floor is a capability (05 §2.2).

### 1.1 What each engine lacks against the current feature set

The tables of §2 list every feature group. This is the summary.

| Feature | PostgreSQL 15 | SQLite 3.37 | MySQL 8.4 | SQL Server 2022 | DuckDB 2.0.1 |
| --- | --- | --- | --- | --- | --- |
| `RETURNING` | Yes | Yes | No | `OUTPUT` | Yes |
| Upsert with a conflict target | `ON CONFLICT` | `ON CONFLICT` | No. `ON DUPLICATE KEY UPDATE` fires on any unique key | `MERGE` | `ON CONFLICT` |
| `RIGHT` and `FULL JOIN` | Yes | Capability | `RIGHT` only | Yes | Yes |
| Row locks | Yes | No | Yes (no `NO KEY`, no `KEY SHARE`) | Table hints only | No |
| `IS DISTINCT FROM` | Yes | `IS` | `<=>` | Yes (2022) | Yes |
| `FILTER (WHERE ..)` | Yes | Yes | No | No | Yes |
| Boolean values in expressions | Yes | Integers | Integers | No (predicates are not values) | Yes |
| `LIMIT` / `OFFSET` | Yes | Yes | Yes | `OFFSET .. FETCH`, needs `ORDER BY` | Yes |
| `NULLS FIRST` / `LAST` | Yes | Yes | No | No | Yes |
| `GROUPS` frames, `EXCLUDE` | Yes | Yes | No | No | Yes |
| Transactional DDL | Yes | Yes | No | Yes (most DDL) | Yes |
| Savepoints | Yes | Yes | Yes | `SAVE TRANSACTION` | No |
| Read-only transaction | Yes | `query_only` | `READ ONLY` | No | `READ ONLY` [20 P15] |
| Session advisory lock | `pg_try_advisory_lock` | None | `GET_LOCK` | `sp_getapplock` | None (one writer process) |
| `TIMESTAMPTZ` | Yes | No | No (`TIMESTAMP` converts and ends in 2038) | `DATETIMEOFFSET` (keeps the offset) | Yes |
| Arrays | Yes | No | No | No | `LIST` |
| Identity column | Yes | `INTEGER PRIMARY KEY` | `AUTO_INCREMENT` | `IDENTITY` (refuses explicit values) | No; sequences [20 P10] |
| Text compares exactly | Yes (`C` collation in tests) | Yes | Only with a binary `NO PAD` collation | No: trailing spaces never count | Yes |

---

## 2. Gaps, feature group by feature group, and the decision for each

Each row names the decision: refuse (type, render or define), lower, or document. The "Test" column names the test that Phase 12 adds. G-numbers are referred to in §8.

### 2.1 Reads: joins, aggregates, windows, CTEs, set operations

| # | Gap | MySQL 8.4 | SQL Server 2022 | DuckDB 2.0.1 | Test |
| --- | --- | --- | --- | --- | --- |
| G1 | `RIGHT JOIN`, `FULL JOIN` (capability `right_join`, which gates both, 05 §3.2) | Refuse (type): no `right_join` in `Mysql.Caps`. MySQL has no `FULL JOIN`, and one capability gates both. A user flips a right join to a left join | Has it | Has it | Must-not-compile `mysql/full_join.roc` |
| G2 | `FILTER (WHERE f)` on an aggregate | Lower: `agg(CASE WHEN f THEN x END)`; `COUNT(*)` becomes `COUNT(CASE WHEN f THEN 1 END)` | Lower, same form | Has it | Golden and differential (`keep_if` inside an aggregate) |
| G3 | `SUM` and `AVG` result types | `SUM` of `BIGINT` gives `DECIMAL`: the existing `CAST(.. AS ..)` holds. Lower the cast target: `CAST(x AS SIGNED)` for `BIGINT`, `DOUBLE` for `DOUBLE PRECISION`, `CHAR` for text (MySQL `CAST` has no `BIGINT` or `TEXT` target) | Lower: `SUM(CAST(x AS BIGINT))` (an `INT` sum overflows at 2^31), `AVG(CAST(x AS FLOAT))` (an integer `AVG` truncates), `COUNT_BIG` for `count` | Has it | Differential: sums above 2^31, averages of integers |
| G4 | `NULLS FIRST` / `NULLS LAST` (03 R3) | Lower: both engines put `NULL` first in ascending order. `First` with `Asc` and `Last` with `Desc` render nothing; the other two add the key `(x IS NULL)` before `x` | Lower: same, with `CASE WHEN x IS NULL THEN 1 ELSE 0 END` | Has it | Differential: nullable keys, both directions, both explicit placements |
| G5 | Window frames: `GROUPS`, `EXCLUDE` | Refuse (render) | Refuse (render). Also `RANGE` with an offset (only `UNBOUNDED` and `CURRENT ROW` are allowed) | Has it | Must-not-compile `mysql/groups_frame.roc`, `mssql/groups_frame.roc` |
| G6 | Window functions the package maps | Each one needs differential cases, or the dialect's compiler refuses it (render) | Same; `nth_value` has no form | Same | Differential per mapped function |
| G7 | `WITH RECURSIVE` | Lower: add the hint `/*+ SET_VAR(cte_max_recursion_depth = 4294967295) */`; the default stops at 1,000 levels | Lower: no `RECURSIVE` keyword; add `OPTION (MAXRECURSION 0)` at the end of the statement; the default stops at 100 | Has it | Differential: a recursion 2,000 levels deep |
| G8 | `WITH` before `INSERT` | Lower: the CTEs move after the column list, into the `SELECT` (MySQL takes `INSERT INTO t (..) WITH .. SELECT ..`) | Has it | Has it | Golden |
| G9 | `ORDER BY` inside a derived table, CTE or subquery without a limit | Has it | Lower: drop the `ORDER BY` (T-SQL refuses it without `OFFSET`; the order has no meaning there) | Has it | Golden |
| G10 | `LIMIT` inside `IN (SELECT ..)` | Lower: wrap the subquery, `IN (SELECT v FROM (SELECT .. LIMIT n) AS d)` (error 1235 otherwise) | Covered by G13 | Has it | Differential |
| G11 | Set operations `UNION`, `INTERSECT`, `EXCEPT` | Has them (8.0.31) | Has them | Has them | Existing set-operation cases on each engine |
| G12 | `DISTINCT ON` (capability `distinct_on`) | Refuse (type, as on SQLite) | Refuse (type) | Has it: `distinct_on` in `Duckdb.Caps` | Must-not-compile `mysql_distinct_on` and `mssql_distinct_on` when a builder reaches `DISTINCT ON` (R182, R187); until then the expects on the `NeedsCapability` text |
| G13 | `LIMIT` and `OFFSET` | Has them. `OFFSET` alone: `LIMIT 9223372036854775807 OFFSET n` (2^63 - 1, an `I64`; R159) | Lower: `OFFSET n ROWS FETCH NEXT m ROWS ONLY`; with no `ORDER BY`, add `ORDER BY (SELECT NULL)`; `LIMIT` alone is `OFFSET 0 ROWS`. A slot is allowed in both places | Has it | Golden; differential with run-time limit and offset |
| G14 | `LATERAL` | Has it (8.0.14) | Lower: `CROSS APPLY` / `OUTER APPLY` | Has it | Golden; differential only if a builder reaches `lateral` |
| G15 | Concatenation `\|\|` | Lower: `CONCAT(a, b)` (`\|\|` is `OR` unless `PIPES_AS_CONCAT`) | Lower: `CONCAT(a, b)`. The operands are never absent (the translator refuses a nullable operand), so `CONCAT`'s rule for `NULL` does not apply | Has it | Existing cases |
| G16 | `length`, `substr`, `right`, `octet_length` | Lower: `CHAR_LENGTH` for `length` (MySQL `LENGTH` counts bytes), `LENGTH` for `octet_length` | Lower: `SUBSTRING`, `LEFT`, `RIGHT`; character counts with `DATALENGTH(x) / 2` (`LEN` drops trailing spaces). `octet_length` (UTF-8 bytes): `DATALENGTH(CAST(x COLLATE Latin1_General_100_CI_AS_SC_UTF8 AS VARCHAR(MAX)))` (R131; the `_BIN2_UTF8` form undercounts on a `BIN2` column, 20 P7); fallback if a 12.4 differential case fails: refuse (render) `count_utf8_bytes` | Lower: `strlen` for `octet_length` on text | Differential for `starts_with`, `ends_with`, `count_utf8_bytes` with Unicode and trailing spaces |
| G17 | Text equality and order | Lower (DDL): every text column gets `COLLATE utf8mb4_0900_bin` (binary, `NO PAD`), so `=`, `GROUP BY`, `DISTINCT`, unique keys and order are exact | Document: SQL Server ignores trailing spaces in `=`, `GROUP BY`, `DISTINCT`, `UNION` and unique keys, for every collation. Columns get `COLLATE Latin1_General_100_BIN2` (case and accent exact). Order is by UTF-16 code unit: characters above U+FFFF sort before U+E000 to U+FFFF, unlike the other engines | Has it | Differential seeds with `'a'`, `'A'`, `'a '`, `'á'` and a character above U+FFFF; SQL Server cases that differ are listed as expected differences |

### 2.2 Null lowering and `IS DISTINCT FROM`

05 §5.4 stays as it is. Only the spelling of `Same` and `NotSame` changes.

| # | Gap | MySQL 8.4 | SQL Server 2022 | DuckDB 2.0.1 | Test |
| --- | --- | --- | --- | --- | --- |
| G18 | `null_safe_eq` | `same: "<=>"`. `NotSame` is lowered by the compiler to `(NOT (a <=> b))`, because `null_safe_eq.not_same` is an infix text and MySQL has no infix form for it | `IS NOT DISTINCT FROM`, `IS DISTINCT FROM` | `IS NOT DISTINCT FROM`, `IS DISTINCT FROM` | The 23 g6 cases (05 §5.4) on each engine; the mutant with `=` must fail on each |
| G19 | A predicate in a value position (an output column `r.?a == Ok(r.c)`, `EXISTS` in an output, a `Bool` argument) | Has it: a predicate is an integer, and `Bool` decodes from `Int` 0 or 1 (05 §8.4) | Lower: `CASE WHEN p THEN CAST(1 AS BIT) ELSE CAST(0 AS BIT) END`. In Exact polarity `p` is never unknown (null lowering makes it null-safe), so `ELSE` is correct | Has it | g6 cases `v1` to `v3` |
| G20 | A value in a predicate position (`WHERE u.active`, `NOT u.active`, `WHERE TRUE`, `And([])`) | Has it | Lower: `(x = 1)`; the literal `TRUE` is `(1 = 1)`, `FALSE` is `(1 = 0)` | Has it | Golden; differential on `Bool` columns |

The T-SQL compiler renders every expression in one of two contexts, predicate or value. This is a structural walk in `Mssql.compiler`, not in `Dialect.standard`, so other dialects do not pay for it (§6).

### 2.3 Placeholders, identifiers, booleans, literals

| # | Gap | MySQL 8.4 | SQL Server 2022 | DuckDB 2.0.1 | Test |
| --- | --- | --- | --- | --- | --- |
| G21 | Placeholder form | `?`, positional: a value read twice needs two placeholders. Lower: new optional `Spec.positional_placeholders` (§3.3). The plan has one entry per use | `@p1`, `@p2` (numbered, reuse allowed). The driver declares each parameter from its `Param` variant (`Int` `BIGINT`, `Real` `FLOAT`, `Text` `NVARCHAR(MAX)`, `Bool` `BIT`, `Bytes` `VARBINARY(MAX)`, `Null` `NVARCHAR(1)`). A `NULL` declared `NVARCHAR(1)` does not go into a `VARBINARY` column (error 257), so bytes slots are cast (G22, R133) | `$1`, typed `$1::BIGINT`, as PostgreSQL | Golden for reuse; the relay checks that the number of `Param`s equals the number of placeholders |
| G22 | Slot types | Untyped, except `Date`, `Time`, `Timestamp`, `Json`, `Numeric`: `CAST(? AS DATE)` and so on (MySQL `CAST` targets, G3) | `typed_placeholder: false`; the compiler wraps each slot whose SQL type is not the natural type of its `Param` in `CAST(@pN AS T)`. Every slot whose SQL type is bytes is `CAST(@pN AS VARBINARY(MAX))`, whatever the `Param`, so a `Null` goes into a bytes column (R133, 20 F-12.0.9). Text slots are not cast: `NVARCHAR` is the column type (G27) | `typed_placeholder: true` | Golden; differential `NULL` into a bytes column on SQL Server |
| G23 | Identifier quoting and length | Backticks, doubled inside. A name longer than 64 characters: refuse (render) | `[name]`, `]` doubled. Longer than 128 characters: refuse (render) | `"name"`, as PostgreSQL. No length limit | Golden; must-not-compile for the long name on MySQL |
| G24 | Names that differ only by case | Columns are case-insensitive | Case-insensitive under the default collation | Case-insensitive | Refuse (define) on every dialect: two columns of one table, or two tables of one schema, whose names are equal when ASCII letters are lowered (R126). Must-not-compile `case_collision.roc` |
| G25 | Boolean literals | `TRUE`, `FALSE` (= 1, 0) | `1`, `0` in values, G20 in predicates | `TRUE`, `FALSE` | Golden |
| G26 | Text literals | `'..'`, quotes doubled. Lower: a literal that holds a backslash is written `_utf8mb4 X'<hex>'`, because `\` is an escape or not by the session's `sql_mode` (`NO_BACKSLASH_ESCAPES`), and the hex form means the same in both | `N'..'` (a `'..'` literal goes through the database code page and can lose characters) | `'..'` | Golden; differential with `\`, `'` and Unicode in literals |

### 2.4 Writes: `RETURNING`, upsert, `insert_from`, `update_from`, `delete_using`

| # | Gap | MySQL 8.4 | SQL Server 2022 | DuckDB 2.0.1 | Test |
| --- | --- | --- | --- | --- | --- |
| G27 | `RETURNING` (capability `returning`) | Refuse (type): no `returning` in `Mysql.Caps` | Lower: `OUTPUT INSERTED.c AS [a]` after the column list (`INSERT`), after `SET` (`UPDATE`), before `WHERE` (`DELETE`, `DELETED.c`). Document: `OUTPUT` with no `INTO` fails on a table with an enabled trigger (error 334) | Has it | Must-not-compile `mysql/returning.roc`; golden and differential for each write on SQL Server |
| G28 | `RETURNING` rows in input order (03 R20) | Not applicable | Lower: `OUTPUT` order is not guaranteed for a multi-row `VALUES`, so a multi-row insert with `returning` renders one row per step, all in one transaction (new optional `Adapter.returning_in_order ?: Bool`, §3.2) | Has it for an insert: input order for 50 and 5,000 rows [20 P11]. An upsert returns the updated rows first [20 F-12.2.6]: a captured upsert with `returning` is one row per step (`upsert_returning_in_order: false`); a rendered multi-row upsert with `returning` is refused (render) if its order is the same (R150) | Differential: 50 rows with `returning`, order checked; on DuckDB also an upsert, captured and rendered (R150) |
| G29 | Upsert `.on_conflict(key, patch)`, `.on_conflict_ignore(key)` | Refuse (type): new capability `on_conflict`, absent from `Mysql.Caps`. MySQL's `ON DUPLICATE KEY UPDATE` fires on a conflict of any unique key, so it is not the same statement. New MySQL builder `.on_duplicate_key(\|old, new\| patch)`, gated by the capability `on_duplicate_key`, renders `INSERT .. AS new ON DUPLICATE KEY UPDATE ..`; its doc says "any unique key" | Lower: `MERGE INTO t WITH (HOLDLOCK) AS t1 USING (VALUES ..) AS src (..) ON t1.k = src.k WHEN MATCHED [AND f] THEN UPDATE SET .. WHEN NOT MATCHED THEN INSERT (..) VALUES (..) [OUTPUT ..];`. `HOLDLOCK` stops two concurrent `MERGE`s from both inserting. `on_conflict_ignore` has no `WHEN MATCHED` arm. A repeated source key fails (8672, or `Unique`), so the default `repeated_upsert_key` stays (R147). A captured upsert (`Batch`) needs the column list after the rows (`AS src (..)`), which the template cannot hold today: 12.4 asks for its form before it builds it (R147) | Has it, also for an indexed column [20 P12]. Lower (R136): two source rows with one conflict key are applied first-wins, with no error (PostgreSQL: error 21000). For `DO UPDATE` with more than one source row, the source becomes the CTE `reify_src` and the `SELECT` from it gets a guard `WHERE (SELECT CASE WHEN count(*) = count(DISTINCT (<key>)) THEN TRUE ELSE error('..') END FROM reify_src WHERE <key> IS NOT NULL)`. Captured rows (`Batch`, 20 F-12.2.7): `repeated_upsert_key: KeepsFirst`, and `Batch.expand` refuses a repeated key with `Unsupported` before it sends the statement (R147) | Must-not-compile `mysql/on_conflict.roc`; differential for upsert on SQL Server and DuckDB, on DuckDB also a repeated key (error on both engines), distinct keys and `NULL` keys; a concurrent upsert race on SQL Server (two relays) |
| G30 | Table alias in `INSERT INTO t AS t1` | Lower: no alias (MySQL reads `AS` after `VALUES` as a row alias) | Lower: no alias | Has it, also in `DO UPDATE` and `RETURNING` [20 P13] | Golden |
| G31 | `insert_from` | Has it | Has it | Has it | Existing cases |
| G32 | `update_from` | Lower: `UPDATE t AS t1, other AS o SET t1.c = .. WHERE ..` | Lower: `UPDATE t1 SET .. FROM t AS t1, other AS o WHERE ..` | Has it | Differential |
| G33 | `delete` with alias, `delete_using` (`WHERE EXISTS`) | Has `DELETE FROM t AS t1` (8.0.16). Document: error 1093 when a subquery of an `UPDATE` or `DELETE` reads the target table itself | Lower: `DELETE t1 FROM t AS t1 WHERE ..` | Has it | Differential |
| G34 | Absent `?:` fields: `DEFAULT` in `VALUES` | Has it (`default_in_values: true`) | Has it | Has it | Existing cases |
| G35 | `max_params` | 65,535 | 2,098 (2,100 for one RPC, less the two arguments of `sp_executesql`): 2,098 run, 2,099 fail with error 180 [20 P6] | 65,535 (no engine limit known; one value for all) | Batch split at the edge, on each engine |

Captured upserts on every dialect (R166, R167, R168): `expand` checks the rows of a captured list with `DO UPDATE` for a repeated key (`Unsupported`, nothing sent) when the engine does not refuse it in one statement (`repeated_upsert_key`: DuckDB `KeepsFirst`, SQLite `EachInTurn`), and on every dialect when the rows become more than one statement (`max_params`, rows of other shapes, one row per step), because the engine applies a key repeated across statements in turn. SQLite also gets the R136 guard for a rendered `DO UPDATE` with more than one source row, with a core function in place of `error()` (R168, probes first). The check's code is only in programs that have a captured list upsert (R166).

### 2.5 Types and DDL

| Roc type | MySQL 8.4 | SQL Server 2022 | DuckDB 2.0.1 |
| --- | --- | --- | --- |
| `Bool` | `TINYINT` with `CHECK (x IN (0, 1))` | `BIT` | `BOOLEAN` |
| `I8`, `I16`, `U8` | `SMALLINT` (+ range `CHECK`) | `SMALLINT` (+ `CHECK`) | `SMALLINT` (+ `CHECK`) |
| `I32`, `U16` | `INT` (+ `CHECK` for `U16`) | `INT` (+ `CHECK`) | `INTEGER` (+ `CHECK`) |
| `I64`, `U32` | `BIGINT` (+ `CHECK`) | `BIGINT` (+ `CHECK`) | `BIGINT` (+ `CHECK`) |
| `F32`, `F64` | `FLOAT`, `DOUBLE` | `REAL`, `FLOAT` | `REAL`, `DOUBLE` |
| `Dec` | `DECIMAL(39, 18)` | `DECIMAL(38, 18)`. Document: 20 integer digits, not 21; a larger value is error 8115 at run time | `DECIMAL(38, 18)`, same note |
| `Str` | `LONGTEXT COLLATE utf8mb4_0900_bin`; in a key or index `VARCHAR(255) COLLATE utf8mb4_0900_bin` | `NVARCHAR(MAX) COLLATE Latin1_General_100_BIN2`; in a key or index `NVARCHAR(450)` | `VARCHAR` |
| `List(U8)` | `LONGBLOB`; in a key `VARBINARY(255)` | `VARBINARY(MAX)`; in a key `VARBINARY(900)` | `BLOB` |
| `Sql.Date`, `Sql.Time` | `DATE`, `TIME(6)` | `DATE`, `TIME(6)` | `DATE`, `TIME` |
| `Sql.Timestamp` | `DATETIME(6)` (years 1000 to 9999) | `DATETIME2(6)` | `TIMESTAMP` |
| `Postgres.Timestamptz` | Refuse (define, render): no type keeps an instant | Refuse (define, render): `DATETIMEOFFSET` keeps the offset, so a value read back differs from PostgreSQL's (offset 0). Later: a T-SQL type of its own | Lower: `TIMESTAMPTZ`, with the session in UTC (`SET TimeZone = 'UTC'`); `Duckdb.spec.types` and `functions` list the type and its five comparisons, as `Postgres.spec` does |
| `Sql.Uuid` | `CHAR(36) COLLATE ascii_bin` | `CHAR(36) COLLATE Latin1_General_100_BIN2`. Not `UNIQUEIDENTIFIER`: it prints upper case and sorts by byte groups | `UUID` (the text is lower case [20 P8]) |
| `Sql.JsonOf(a)` | `JSON` (stored normalised: keys sorted, one space after `:` and `,` [20 F-12.0.2]; the decoder reads the value, so this does not change the result) | `NVARCHAR(MAX)` with `CHECK (ISJSON(x) = 1)` | `JSON` |
| `List(a)`, `a` not `U8` | Refuse (define), as SQLite | Refuse (define) | `a[]` (`LIST`) |
| Tag union without payloads | `VARCHAR(n)` + `CHECK` | `NVARCHAR(n)` + `CHECK` | `VARCHAR` + `CHECK` |

DDL rules:

| # | Gap | MySQL 8.4 | SQL Server 2022 | DuckDB 2.0.1 | Test |
| --- | --- | --- | --- | --- | --- |
| G36 | Identity column (`GENERATED BY DEFAULT AS IDENTITY` on PostgreSQL: an explicit value is allowed) | Lower: `BIGINT AUTO_INCREMENT`; the column must be a key, else refuse (define) | Lower: a sequence. `CREATE SEQUENCE [t_c_seq]` before the table, and `DEFAULT (NEXT VALUE FOR [t_c_seq])` on the column, which allows an explicit value, as PostgreSQL does. `IDENTITY` refuses explicit values (error 544), so it is not used | Lower: the sequence form, `CREATE SEQUENCE "t_c_seq"` and `DEFAULT nextval('t_c_seq')`; DuckDB 2.0.1 has no identity columns, and an explicit id is allowed [20 P10] | Golden DDL; differential insert with and without the id |
| G37 | Named column constraints | Lower: a column `CHECK` is written `CONSTRAINT <t>_<c>_check CHECK (..)`, so a plan can drop it by name (MySQL's own names are `t_chk_N`) | Lower: same; and each default is `CONSTRAINT <t>_<c>_default DEFAULT (..)`, because a T-SQL default is a constraint that `ALTER` drops only by name | Has it (constraints have no names in DuckDB's catalog; as SQLite) | Golden |
| G38 | Foreign key actions | `SET DEFAULT`: refuse (define); InnoDB rejects it | `RESTRICT` is lowered to `NO ACTION` (the same without deferred checks). Document: two cascade paths to one table are error 1785 when the DDL runs | `CASCADE`, `SET NULL`, `SET DEFAULT`: refuse (define); DuckDB has only `NO ACTION` and `RESTRICT` | Must-not-compile `duckdb/fk_cascade.roc`, `mysql/fk_set_default.roc` |
| G39 | Partial index (`CreateIndex.filter`) | Refuse (render): `NoForm`. `define()` has no partial index, so only a plugin's `ddl` or `Sql.from_ast` reaches it (R152) | Has it (filtered index; needs `QUOTED_IDENTIFIER ON`, which the relay sets with `sqlcmd -I`) | Refuse (render), as MySQL [20 F-12.2.12] (R152) | An expect in `src/Mysql.roc` and `src/Duckdb.roc`; no must-not-compile case (R152) |
| G40 | `CREATE TABLE` options | Lower: `ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_bin` | None | None | Golden |
| G41 | A `Str` column in a key | Lower: the bounded types of §2.5 (InnoDB refuses an index on `TEXT` without a prefix, error 1170; SQL Server refuses a `MAX` type as a key). Needs the new `Ast.ColumnDef.keyed` (§3.4). Document: a longer value is an error (MySQL 1406 in strict mode; SQL Server 2628), never cut short | Same | Not needed | Differential: a 300-character value into a unique `Str` column fails with `Server` |
| G54 | The index of a foreign key (R156, 20 F-12.3.3) | Lower: an explicit `INDEX <fk name> (<fk columns>)` with each foreign key, in `CREATE TABLE` and in `ADD CONSTRAINT` (one `ALTER TABLE`); a dropped foreign key drops its index in the same `ALTER TABLE`. MySQL silently drops only the index it made itself and then takes an index of the schema, which can no longer be dropped (1553); with an explicit index this does not happen. The catalog skips an index with a constraint's name | None: SQL Server neither makes nor takes an index for a foreign key | None | Expects in `src/Mysql.roc`; a DDL case that drops an index of its own on foreign key columns (revert: 1553); migrations e2e drops the index on `posts.author` and a foreign key |

### 2.6 Transactions, isolation, savepoints, retries

| # | Gap | MySQL 8.4 | SQL Server 2022 | DuckDB 2.0.1 | Test |
| --- | --- | --- | --- | --- | --- |
| G42 | `BEGIN` with options (05 §6.3: options go on `BEGIN`, `SET TRANSACTION` is never sent) | Lower: MySQL takes the isolation level only before the transaction. `begin` is `SET TRANSACTION ISOLATION LEVEL X[, READ ONLY]`, and `enter` starts with `START TRANSACTION`. Both go to the pinned connection in order, so no interface change. With no options, `begin` is `START TRANSACTION` | Lower: `begin` is `SET TRANSACTION ISOLATION LEVEL X`, `enter` is `BEGIN TRANSACTION`, `leave` is `SET TRANSACTION ISOLATION LEVEL READ COMMITTED` (T-SQL keeps the level for the session) | Isolation ignored, as SQLite (DuckDB has snapshot isolation only; 03 R40) | Golden of `begin`; real-engine retry tests |
| G43 | `read_only: true` | `START TRANSACTION READ ONLY` (through `SET TRANSACTION .. READ ONLY`) | Refuse at run time: `Adapter.begin` returns `Err` (changed signature, §3.2), and `transaction!` returns `Err(Db(Unsupported("a read-only transaction has no form on mssql")))` before `BEGIN` | `BEGIN TRANSACTION READ ONLY`; a write fails with `TransactionContext Error` [20 P15] | Scripted-driver test of the refusal |
| G44 | Savepoints (`savepoint!`, and `atomic()` or a split write inside a transaction, 03 R36) | `SAVEPOINT sp_N`, `RELEASE SAVEPOINT sp_N`, `ROLLBACK TO SAVEPOINT sp_N` | Lower: `SAVE TRANSACTION sp_N`, `ROLLBACK TRANSACTION sp_N`, no release. New optional `Adapter.savepoints` (§3.2) | Refuse (type) `savepoint!`: new capability `savepoints`, absent from `Duckdb.Caps`. `atomic()` and a split write inside a transaction run with no savepoint: DuckDB aborts the whole transaction on any error, so the body cannot go on after a failure, and all or nothing holds (as PostgreSQL, 03 R42) | Must-not-compile `duckdb/savepoint.roc`; scripted-driver transcript of each form |
| G45 | Errors inside a transaction | An error rolls back the statement only (as SQLite) | `XACT_ABORT` stays `OFF` (the default), so most errors roll back the statement only, and `savepoint!` works. Deadlock (1205) and some others roll back the whole transaction: the runner's `ROLLBACK` then answers error 3903, which the runner ignores. A `COMMIT` of a doomed transaction (error 3930) is `Db(RolledBack)` (03 R43) | Any error aborts the transaction (as PostgreSQL), but the `COMMIT` of an aborted transaction succeeds and keeps nothing [20 F-12.0.13]. The runner does the check (R134, R142): with `Adapter.error_aborts: true`, when the body returns `Ok`, it sends `SELECT 1 AS "alive"` on the pinned connection before `COMMIT`. A `Server` error means the engine aborted the transaction: `ROLLBACK`, `Err(Db(RolledBack))` (03 R43). Any other error: `ROLLBACK`, that error. No `COMMIT` after a failed probe. One statement per committed transaction, DuckDB only (03 R142 has the table of every case) | Real-engine tests: a body that goes on after a unique violation, on each engine; on DuckDB the result is `Err(Db(RolledBack))` with the relay not rewriting the tag, and the test fails with `error_aborts: false`. DuckDB also: a body with no error commits; a body that catches an error before its statement ran gives what the probe finds (R142) |
| G46 | Retryable errors (05 §6.3) | 1213 (deadlock, SQLSTATE 40001) is `Deadlock`, retried. 1205 (lock wait timeout) and 3572 (`NOWAIT`) are `LockNotAvailable`, not retried, as PostgreSQL's `55P03` | 1205 (deadlock victim) is `Deadlock`, retried. 3960 (snapshot update conflict) is `Serialization`, retried. 1222 (lock timeout) is `LockNotAvailable`, not retried | A message that starts with `TransactionContext Error` and holds `Conflict` (write-write conflict on a row or the catalog) is `Serialization`, retried. The text is not known yet: the CLI has one connection per process [20 P14]; 12.2 records it through the `libduckdb` relay and sets the rule to it (R138) | Real deadlock on MySQL and SQL Server, real conflict on DuckDB (two connections of one process, `relay_duckdb.py --lib`, R138), each retried once and then passing. Pipe mode cannot make two requests wait on each other [20 F-12.0.15], so the second session is the relay's `--contend` script, which makes the app's transaction the victim (R135). Without the `libduckdb` file the DuckDB case does not run, and the 12.2 findings and DOC33 say so |

### 2.7 Migrations

| # | Gap | MySQL 8.4 | SQL Server 2022 | DuckDB 2.0.1 |
| --- | --- | --- | --- | --- |
| G47 | Transactional DDL | None. Each DDL statement commits the open transaction first. Lower (R117): the plan writes one DDL statement per section; every section of a MySQL file runs on the no-transaction path of 05 §9.4 (lock, re-read the history row, run the statement, record the section in its own transaction). A failed statement leaves at most one statement in doubt, and the error says so: "MySQL DDL is not transactional: section k of `f` may be applied in part; check the table, edit the database, then run again" | Yes for the DDL the plan writes | Yes |
| G48 | Lock between two runners (03 R56, R82) | `SELECT GET_LOCK('reify_sql_migration', 0)` polled with `sleep!` as on PostgreSQL; `RELEASE_LOCK` after. A session lock, held across the section's statements | `sp_getapplock @Resource = 'reify_sql_migration', @LockMode = 'Exclusive', @LockOwner = 'Session', @LockTimeout = 0`, polled; result 0 or 1 is granted; `sp_releaseapplock` after. Nothing inside the transaction | None. Only one process can open a DuckDB file for writing, so a second process fails at connect (`Connection`). Two connections of one process both write the history row; the second meets a write-write conflict, retries, reads the row again and skips (05 §9.4 `mark`). Tested through `relay_duckdb.py --lib` (R138); the second-process case through the CLI mode [20 F-12.0.14] |
| G49 | How the plan changes a table (`alter`) | In place: `MODIFY COLUMN` with the whole column definition, one per changed column (`Migrations.alter_column: WholeColumn`, R141; only a default change alone is `ALTER COLUMN .. SET`/`DROP DEFAULT`), `RENAME COLUMN`, `DROP CHECK`, `DROP FOREIGN KEY` with its index (G54, R156), `DROP INDEX .. ON`, `RENAME INDEX`, `RENAME TABLE`. MySQL cannot rename a constraint: an edit line, so a person writes the section (R158); a rename of `<t>_pkey` to itself is `DO 0` | In place: `ALTER COLUMN c T [NOT] NULL` (a type change keeps the old nullability, a nullability change has the new type, so each node is one exact statement, R141), defaults by named constraint (G37), `EXEC sp_rename` for tables, columns, indexes and constraints. Indexes and keys on a changed column are dropped first and made again after (`Migrations.drop_dependents`, §3.2) | `Migrations.alter: Copy`, `drop_dependents: false` (R132). An explicit index blocks every `ALTER` of its table except `SET DEFAULT`, also in the transaction that drops the index; `ADD CONSTRAINT .. CHECK`, `.. FOREIGN KEY` and `DROP CONSTRAINT` are not implemented [20 P9, F-12.0.11]. In place: `SET`/`DROP DEFAULT`; on a table with no explicit index, `ADD COLUMN`, `DROP COLUMN`, renames, `SET`/`DROP NOT NULL`, and a type change of a column in no key and no foreign key. Every other change: a copy in one ordinary transactional section (`CREATE TABLE "<t>_reify_new"`, `INSERT .. SELECT` with the `-- reify: edit` markers of 05 §9.3, `DROP TABLE`, `RENAME TO`, the model's indexes). A type change of a column that a `CHECK` reads is a copy on any table [20 F-12.2.2] (R153). A table that another table's foreign key references takes in place only `ADD COLUMN` of a nullable column and `SET`/`DROP DEFAULT` [20 F-12.2.1]; any other change of it, and a copy or a rename of it, is a `-- reify: edit` line that names the referencing tables, and the file is refused until a person writes the section (DuckDB cannot turn foreign keys off) (R149) |
| G50 | Catalog that `verify!` reads | `information_schema` (`COLUMNS`, `STATISTICS`, `TABLE_CONSTRAINTS`, `KEY_COLUMN_USAGE`, `REFERENTIAL_CONSTRAINTS`) for `DATABASE()` | `sys.tables`, `sys.columns`, `sys.types`, `sys.indexes`, `sys.index_columns`, `sys.foreign_keys`, `sys.foreign_key_columns`, `sys.check_constraints` | `duckdb_tables()`, `duckdb_columns()`, `duckdb_constraints()`, `duckdb_indexes()` |
| G51 | The snapshot (05 §9.1) | The canonical spelling (R112, R143): `Sql.schema_text` with the dialect's compiler and `quote_ident: Dialect.sql_ident`, so identifiers in double quotes, the dialect's physical column type text (`LONGTEXT COLLATE utf8mb4_0900_bin`) and literals, identity written `GENERATED BY DEFAULT AS IDENTITY`. So `Migrate.read` parses it with the type as text, and the plan compares physical types. The plan's text from the snapshot has double-quoted identifiers; `Mysql.roc` turns them into backticks (R140), and a text it cannot read is a `-- reify: edit` line | Same, with no change of the identifiers: SQL Server reads `"` with `QUOTED_IDENTIFIER ON` (§4) (R140) | Same; DuckDB quotes with `"` (R140) |
| G52 | `-- reify: no-transaction` sections | Every section is one (G47); the marker is allowed and changes nothing | Needed for `ALTER DATABASE` and full-text DDL; the plan never writes them | Needed for `VACUUM`, `CHECKPOINT` |
| G53 | History table `_reify_sql_migration` (the text is `Migrations.history_table`, R155) | `name VARCHAR(255)` (a key, G41); `applied_at DATETIME(6)` | `name NVARCHAR(450)`; `applied_at DATETIME2(6)`; the statement is `IF OBJECT_ID(N'_reify_sql_migration', N'U') IS NULL CREATE TABLE ..` | As PostgreSQL (the default text) |

### 2.8 Errors and their classification

`Spec.classify` is per dialect today (05 §10.1); each new dialect gives its own. No new `ServerError` tag.

| `ServerError` | MySQL 8.4 (error number in `code`) | SQL Server 2022 (error number in `code`) | DuckDB 2.0.1 (no number: the relay puts the error type in `code`) |
| --- | --- | --- | --- |
| `Unique({ constraint })` | 1062; the name from `for key 't.name'` | 2627, 2601; the name from the message | `Constraint Error` with `duplicate key`, case ignored (three forms [20 F-12.0.12]); `constraint` is `""`, because no form names the constraint (R137). Also the `COMMIT` that fails with `Failed to commit: PRIMARY KEY or UNIQUE constraint violation` (two transactions insert one key, 20 F-12.2.5); not retried (R148) |
| `ForeignKey` | 1451, 1452 | 547 with `FOREIGN KEY` in the message | `Constraint Error` with `foreign key` |
| `Check` | 3819 | 547 with `CHECK` in the message | `Constraint Error` with `CHECK constraint` |
| `NotNull` | 1048, 1364 | 515 | `Constraint Error` with `NOT NULL` |
| `Serialization` | None | 3960 | `TransactionContext Error` with `Conflict` (text checked in 12.2 through `libduckdb`, R138) |
| `Deadlock` | 1213 | 1205 | None |
| `LockNotAvailable` | 1205, 3572 | 1222 | None |
| `Busy`, `BusySnapshot` | None | None | None |
| `Connection` (driver) | 2006, 2013 (server gone) | 10054 and the login errors | `IO Error` with `Could not set lock` (a second writer process) |

DuckDB classification reads message texts, which change between releases. This is why the DuckDB pin is exact (§1) and why each class has an engine test (P14). The texts found are in 20 F-12.0.12; the classifier reads them with case ignored. A statement after an error in a transaction (`TransactionContext Error`, `Current transaction is aborted`) and a write in a read-only transaction are `Other`.

---

## 3. Interface changes

### 3.1 The decision

The `Adapter` record grew with each feature: `alter`, `catalog`, `list_param`, `migration_lock`, `fk_pragma_outside_tx`. Three more engines would add a closed tag per engine to `migration_lock` and `catalog` (`[PgCatalog, SqliteSchema, MysqlSchema, MssqlSys, DuckdbCatalog]`). That is a list of dialects in the core, which 05 §4.1 rejects. So the split is now, before the release, while no third party depends on the record.

Decision (R110):

| Record | Holds | Required |
| --- | --- | --- |
| `Dialect.Spec` | As today, plus `migrations` and two optional fields (§3.3) | Yes |
| `Dialect.Adapter` | The run-time facts only: transactions and binding | Yes |
| `Dialect.Migrations` (new, `Spec.migrations`) | Every fact the migration plan and runner need | Yes: a dialect without it would make `migrate!` a run-time refusal; a missing record field is a compile error at the dialect, which is clearer |

An optional field (`?:`, as `Spec.functions`, 03 R94) is used only for a fact with a safe default that the existing dialects already have. A fact with no safe default is required.

### 3.2 The new records

*Illustrative*

```roc
Adapter : {
	begin_atomic : Str,
	## Changed: may refuse a mode the dialect has no form for (SQL Server `read_only`, G43).
	begin : Dialect.TxMode -> Try(Dialect.TxStart, Str),
	list_param : [JsonArray, ArrayLiteral],
	default_in_values : Bool,
	max_params : U64,
	## Optional, default `Standard` (SAVEPOINT, RELEASE SAVEPOINT, ROLLBACK TO SAVEPOINT).
	savepoints ?: [Standard, SaveTransaction, NoSavepoints],
	## Optional, default true. False: a multi-row insert with `returning` is one row per step (G28).
	returning_in_order ?: Bool,
	## Optional, default false. True (DuckDB, R134, R142): any error aborts the transaction and the
	## engine's COMMIT then succeeds with nothing kept. Before COMMIT the runner sends
	## `SELECT 1 AS "alive"`; a Server error gives ROLLBACK and Err(Db(RolledBack)).
	error_aborts ?: Bool,
	## Optional, default `Refused`: the engine fails on two source rows of one upsert with one
	## conflict key (PostgreSQL 21000). `KeepsFirst` (DuckDB, R147): it keeps the first row with no
	## error. `EachInTurn` (SQLite, R168): it applies the rows in turn with no error. For both,
	## `Batch.expand` refuses captured rows with a repeated key before it sends them. With `Refused`
	## it does so only when the rows become more than one statement (R167). Data, not a function:
	## the check's code is reached through the template of a captured list upsert (R166).
	repeated_upsert_key ?: [Refused, KeepsFirst, EachInTurn],
	## Optional, default true. False (DuckDB, R150): an upsert of several rows returns the updated
	## rows first, so a captured upsert with `returning` is one row per step, in one transaction.
	upsert_returning_in_order ?: Bool,
}

Migrations : {
	## False (MySQL): every section runs on the no-transaction path, one DDL statement per section (G47).
	transactional_ddl : Bool,
	## `Rebuild` is SQLite's procedure of 05 §9.5. `Copy` (DuckDB, R132): in place where the
	## engine allows it, else a copy of the table in an ordinary section. Others are `InPlace`.
	alter : [InPlace, Rebuild, Copy],
	## Statements around a rebuild, outside its transaction (SQLite's pragmas). Replaces `fk_pragma_outside_tx`.
	rebuild_outside : { before : List(Str), after : List(Str) },
	## True: the plan drops the indexes and keys on a changed column first and makes them again after (SQL Server).
	## DuckDB is false: the dropped index still blocks the ALTER in its transaction (R132).
	drop_dependents : Bool,
	## Identity columns written in the column, or as a sequence with a default (G36).
	identity : [Inline, Sequence],
	lock : Dialect.MigrationLock,
	catalog : Dialect.Catalog,
	## Optional, default `EachChange`: one `AlterColumn` per change of a column. `WholeColumn`
	## (MySQL, R141): one `AlterColumn` per column with `change: Whole(changes)`.
	alter_column ?: [EachChange, WholeColumn],
	## Optional, default the text of 12.1: the statement that makes the history table if it is
	## not there (G53, R155). The column names stay; the runner quotes them with the dialect's quotes.
	history_table ?: Str,
}

## The runner's lock (05 §9.4). `poll`: a session lock tried before each section, with
## `sleep!` between tries; `in_tx`: statements at the start of each section's transaction.
MigrationLock : { poll : Try(Dialect.LockPoll, [None]), in_tx : List(Str) }

## Nominal, because a function of a `Reply` in a record field meets fork issue F9 (16 F-9.1, 03 R63).
## Built with `Dialect.LockPoll.from`, read with one reader per field (R146).
LockPoll :: { take : Dialect.Request, granted : Dialect.Reply -> Bool, give : Str }

## The catalog `verify!` reads: the requests, a reader into the public live model (keys as
## `LiveKey` records), the snapshot type as the catalog writes it, and what the catalog
## shows. Built with `Dialect.Catalog.from` (R146, 20 F-12.1.5).
Catalog :: {
	requests : List(Dialect.Request),
	read : List(Dialect.Reply) -> Try(List(Dialect.LiveTable), Str),
	column_type : Str -> Str,
	reports : { identity : Bool, strict : Bool },
}
```

`Dialect.LiveTable` is the type that `Migrate.live_tables` builds today [source: src/Migrate.roc:1411], made public. The two readers that exist move out of `Migrate.roc` into the dialects: `Postgres.catalog` and `Sqlite.catalog`. A dialect near SQLite or PostgreSQL reuses one (the toy uses `Sqlite.catalog`). The core keeps no catalog tag. `pg_type` moved to `Postgres.roc` as the PostgreSQL `column_type`. Helpers for readers: `Dialect.cell_text`, `cell_int`, `cell_bool` (20 §8).

| Today | After | Values |
| --- | --- | --- |
| `Adapter.transactional_ddl` | `Migrations.transactional_ddl` | PostgreSQL, SQLite, SQL Server, DuckDB `true`; MySQL `false` |
| `Adapter.fk_pragma_outside_tx : Bool` | `Migrations.rebuild_outside` | SQLite: before `PRAGMA foreign_keys = OFF; PRAGMA legacy_alter_table = ON`, after the reverse (05 §9.5). Others: empty |
| `Adapter.migration_lock : [AdvisoryXactLock(I64), BeginImmediate]` | `Migrations.lock` | PostgreSQL: poll `pg_try_advisory_lock(k)`, `in_tx` `pg_advisory_xact_lock(k)`. SQLite: no poll, no `in_tx` (its `BEGIN IMMEDIATE` is `begin_atomic`). MySQL, SQL Server, DuckDB: G48 |
| `Adapter.alter` | `Migrations.alter` | Unchanged values for PostgreSQL (`InPlace`) and SQLite (`Rebuild`); new tag `Copy` for DuckDB; MySQL and SQL Server `InPlace` (R132) |
| None | `Adapter.error_aborts` | Default false; DuckDB true (R134); the runner's probe before `COMMIT` (R142) |
| None | `Migrations.alter_column` | Default `EachChange`; MySQL `WholeColumn` (R141) |
| None | `Migrations.history_table` | Default the 12.1 text; MySQL and SQL Server their own (G53, R155) |
| `Adapter.catalog : [PgCatalog, SqliteSchema]` | `Migrations.catalog` | `Postgres.catalog`, `Sqlite.catalog`, and one per new dialect (G50) |
| `begin : TxMode -> TxStart` | `begin : TxMode -> Try(TxStart, Str)` | Existing dialects wrap in `Ok` |
| Savepoint text in `src/Sql.roc` (`sp_open!`, `sp_release!`) [source: src/Sql.roc:3837-3846] | `Adapter.savepoints` | Default `Standard` |

### 3.3 New optional `Spec` fields

| Field | Default | Who sets it | What it changes |
| --- | --- | --- | --- |
| `positional_placeholders ?: Bool` | `false` | MySQL | `Pieces.finish` gives each placeholder use its own plan entry, so `?` needs no reuse (G21) |

The other new dialect differences are spelling, and spelling is in each dialect's `Compiler` (05 §7.1). No more `Spec` fields.

### 3.4 Changes to `Ast`

| Change | Why | Who must change |
| --- | --- | --- |
| `Ast.Ddl` gains 11 tags (R146, 20 §8): `CreateSnapTable(SnapTable)`, `CreateSnapIndex(SnapIndex)`, `AddSnapColumn({ table, column })`, `AlterColumn({ table, from : SnapColumn, to : SnapColumn, change : ColumnChange })`, `AddConstraint`, `DropConstraint`, `RenameTable`, `RenameConstraint`, `RenameIndex`, `CreateSequence`, `DropSequence` | The plan writes its statements as `Ast.Ddl` nodes, and the dialect's compiler spells them (R112). Before 12.1 `Migrate.roc` wrote PostgreSQL text with `quote`; MySQL needs `MODIFY COLUMN` with the whole column, SQL Server `sp_rename`. The plan has only snapshot text, so the nodes carry the parsed snapshot (`Ast.SnapColumn`, `SnapConstraint`, `SnapTable`, `SnapIndex`), not `ColumnDef` (R140, 20 F-12.1.2). The three `Snap` nodes exist so that a new table, an index and an added column do not get PostgreSQL's text on every dialect. `AlterColumn` holds the whole column before and after, and one `change` (20 F-12.1.3) |
| `Ast.ColumnChange` (`DropDefault`, `SetDefault`, `DropIdentity`, `AddIdentity`, `Type({ convert })`, `DropNotNull`, `SetNotNull`) gains `Whole(List(ColumnChange))` | With `Migrations.alter_column: WholeColumn` (MySQL), one node per column holds all its changes, so the compiler writes one `MODIFY COLUMN` (R141). `Dialect.standard` spells `Whole` as `Err`, so a plan line that asks for an edit | A compiler that matches every `ColumnChange` adds the tag (only the new dialects of this repository do) |
| Plan identifiers through the dialect's `quote_ident` | A name that the dialect refuses (PostgreSQL: more than 63 bytes) is a `-- reify: edit` line in the plan, so the file is refused until a person writes the statement (R146, 20 F-12.1.8) | Nothing outside the core | `Dialect.standard.ddl` renders the PostgreSQL text that the plan writes today, byte for byte. A third-party compiler that overrides `ddl` and matches every node gets a compile error for the new tags; one that passes the rest to `Dialect.standard.ddl` (the toy, through `Sqlite.compiler`) does not change |
| `Ast.DropIndex` gains `table` (R160, 20 F-12.3.6) | MySQL writes `DROP INDEX i ON t`; SQL Server too | A compiler that writes `DropIndex` with a closed record pattern adds `table` (DOC30) |
| `Ast.DropConstraint` gains `kind : [PrimaryKey, Unique, ForeignKey, Check]`, from the snapshot constraint (R156, 12.3b) | MySQL drops a foreign key with `DROP FOREIGN KEY` and its index (G54), and a primary key with `DROP PRIMARY KEY`; the other compilers ignore the field | Same as `DropIndex`; the plan text of PostgreSQL, SQLite and DuckDB does not change |
| `Ast.ColumnDef.keyed : Bool` | MySQL and SQL Server need a bounded text type for a column in a key or an index (G41). `Schema` knows the keys and the indexes; the compiler of `CreateTable` does not see the indexes | Code that builds a `ColumnDef` record literal adds the field. In this repository: `Schema.roc` and tests. FTS5 builds its DDL as `Ext` and does not change |

### 3.5 New capabilities

| Capability | Gates | Declared by |
| --- | --- | --- |
| `on_conflict` | `.on_conflict`, `.on_conflict_ignore` | PostgreSQL, SQLite, SQL Server, DuckDB |
| `savepoints` | `tx.savepoint!` | PostgreSQL, SQLite, MySQL, SQL Server |
| `on_duplicate_key` | `.on_duplicate_key` (new, MySQL) | MySQL |
| `mysql`, `mssql`, `duckdb` | Dialect-only functions, as `postgres` and `sqlite` do | Each dialect |

The capabilities of each dialect:

| Dialect | `Caps(extra)` |
| --- | --- |
| PostgreSQL | `{ postgres, returning, row_locks, distinct_on, right_join, on_conflict, savepoints, ..extra }` |
| SQLite | `{ sqlite, returning, on_conflict, savepoints, ..extra }` |
| MySQL | `{ mysql, row_locks, on_duplicate_key, savepoints, ..extra }` |
| SQL Server | `{ mssql, returning, right_join, on_conflict, savepoints, ..extra }` |
| DuckDB | `{ duckdb, returning, distinct_on, right_join, on_conflict, ..extra }` |

(Each field has type `{}`.) MySQL's `row_locks` renders `FOR UPDATE` and `FOR SHARE`, with `OF`, `NOWAIT`, `SKIP LOCKED`; `NoKeyUpdate` and `KeyShare` are refused (render).

### 3.6 Third-party dialects: the toy's migration

The toy dialect (`external/src/Toy.roc`) must change in five places (R144; the fifth was found in 12.1, 20 F-12.1.7). The changes are mechanical, and the toy is the test that the migration note is complete.

| # | Change in the toy | Note for third-party dialects (docs, DOC30) |
| --- | --- | --- |
| 1 | Move `transactional_ddl`, `alter`, `catalog`, `migration_lock`, `fk_pragma_outside_tx` out of `adapter` into `migrations: { transactional_ddl: Bool.True, alter: Rebuild, rebuild_outside: Sqlite.spec.migrations.rebuild_outside, drop_dependents: Bool.False, identity: Inline, lock: { poll: Err(None), in_tx: [] }, catalog: Sqlite.catalog }` | Or reuse the whole record: `migrations: Sqlite.spec.migrations` |
| 2 | `begin` returns `Ok({ .. })` | A dialect with a mode it cannot start returns `Err(reason)` |
| 3 | `Toy.Caps` adds `on_conflict : {}` and `savepoints : {}` | Without them, `on_conflict` and `savepoint!` do not compile for the dialect |
| 4 | Nothing for the optional fields | `savepoints`, `returning_in_order`, `error_aborts` (R134), `positional_placeholders`, `Migrations.alter_column` (R141) default to today's behaviour. A dialect that sets `error_aborts: true` must run `SELECT 1 AS "alive"` (R142). `Migrations.history_table` (R155) defaults to the 12.1 text. A dialect on an engine that applies two upsert rows with one key in turn, or keeps the first, sets `repeated_upsert_key` (`EachInTurn`, `KeepsFirst`); the toy runs on SQLite, so it sets `EachInTurn` (R168) |
| 5 | `Spec.capabilities` names `on_conflict` and `savepoints` too | Every capability of `Caps` must have its name in the config, else `define()` crashes (03 R67) |

A dialect that writes its own catalog reader or lock builds them with `Dialect.Catalog.from` and `Dialect.LockPoll.from`, and reads cells with `Dialect.cell_text`, `cell_int` and `cell_bool` (R146). DOC30 says so.

The exit test of Phase 12.1 is that the toy compiles with these five changes, its SQL runs on SQLite as before, and `Sql.plan` writes its files unchanged (16 F-9.8).

---

## 4. Rendering: where each lowering lives

Each new dialect is a module built only from the public `Sql`, `Dialect` and `Ast` surface, as `Postgres.roc` and `Sqlite.roc` are (05 §12). Each module has a `Spec`, a `Caps` alias, a `Db` alias, `Plain`, `config`, `config_with`, `catalog`, and its `classify`.

| Module | `compiler` starts from | Main overrides |
| --- | --- | --- |
| `src/Mysql.roc` | `Dialect.standard` | Backtick identifiers; `?`; `Cast` targets (G3); `FILTER` (G2); `NULLS` placement (G4); `CONCAT` (G15); `NotSame` (G18); `LIMIT` in `IN` (G10); CTEs in `INSERT` (G8); recursion hint (G7); no insert alias (G30); `update_from` (G32); `ON DUPLICATE KEY` (G29); list parameter through `JSON_TABLE(?, '$[*]' COLUMNS (v T PATH '$'))` (no `COLLATE` needed [20 P5]); DDL types, keyed text, named checks, table options (§2.5) |
| `src/Mssql.roc` | `Dialect.standard` | Predicate and value contexts (G19, G20); bracket identifiers; `@pN` and slot casts (G22); `OFFSET .. FETCH` (G13); `ORDER BY` in subqueries (G9); `FILTER` (G2); aggregates (G3); `NULLS` (G4); `CONCAT` (G15); string functions (G16); recursion (G7); `APPLY` (G14); `OUTPUT` (G27); `MERGE` (G29); `UPDATE .. FROM` and `DELETE .. FROM` (G32, G33); `N'..'` literals; list parameter through `OPENJSON(@pN)`; DDL types, sequences, named defaults and checks (§2.5) |
| `src/Duckdb.roc` | `Dialect.standard` (PostgreSQL's spelling) | `$N::T`; `strlen` (G16); list parameter `x IN (SELECT unnest(CAST(CAST($1 AS JSON) AS T[])))` [20 P4]; the repeated-key guard of an upsert (G29, R136); DDL types, identity as a sequence (G36), FK actions (G38), partial index (G39); the `Copy` plan of G49 (R132) |

`Keyword(CurrentTimestamp)` (soft delete) is lowered so it does not depend on the session time zone: MySQL `UTC_TIMESTAMP(6)`, SQL Server `SYSUTCDATETIME()`, DuckDB `CAST(now() AT TIME ZONE 'UTC' AS TIMESTAMP)` [20 P8]. `CurrentDate` and `CurrentTime` the same way.

`on_connect` per dialect:

| Dialect | `on_connect` | Why |
| --- | --- | --- |
| MySQL | `SET time_zone = '+00:00'` | `DATETIME` does not convert, so this is only for functions a plugin writes; the package uses `UTC_` functions |
| SQL Server | None | `XACT_ABORT` stays `OFF` (G45). `QUOTED_IDENTIFIER ON` and `ANSI_NULLS ON` are the defaults of every current client |
| DuckDB | `SET TimeZone = 'UTC'` | `TIMESTAMPTZ` text is read in the session time zone, as on PostgreSQL (05 §8.1) |

The rule of 05 §8.5 holds for every new dialect: a builtin maps to SQL on a dialect only when the differential suite gives Roc's answer on that engine. Until then the dialect's compiler refuses it (render), with a must-not-compile case.

---

## 5. Transports

### 5.1 Decision (R109)

No Roc platform has a MySQL, TDS or DuckDB driver, and no pip install is allowed. For 0.0.1 the test transport is pipe mode through a relay, as `tests/e2e.py` does for SQLite today: the app writes each request as one line of JSON, the relay answers each with one line of JSON. One relay per engine, in Python 3 with the standard library only. Platform drivers are Later (§5.3).

| Engine | Relay | How it reaches the engine | Binding | Results | Errors |
| --- | --- | --- | --- | --- | --- |
| MySQL | `tests/relay_mysql.py` on the host, starts one `docker exec -i <c> mysqlsh --py --file /relay/mysqlsh_side.py` per connection (the file mounted read only when the container starts) | MySQL Shell 8.4.10 is in the image [image]; its Python mode has a classic session object | Server-side: `SET @reify_q = _utf8mb4 X'..'`, `PREPARE reify_s FROM @reify_q`, `SET @reify_p1 = <literal>, ..`, `EXECUTE reify_s USING @reify_p1, ..`, `DEALLOCATE PREPARE`. Literals are hex (`_utf8mb4 X'..' COLLATE utf8mb4_0900_bin`, `X'..'`) or `<repr>e0` for a float, so they do not depend on `sql_mode` (R139, 20 F-12.0.2). The shell starts with `--uri root@localhost --socket=.. --passwords-from-stdin` and the relay waits for its ready line | Rows with types, `None` for `NULL`, bytes for blobs, from the session's result object; `affected` from the result | The error number and message from the shell's exception |
| SQL Server | `tests/relay_mssql.py` on the host, one `docker exec -i <c> /opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -C -I -r1` per connection (the password from the environment, never on the command line) | `sqlcmd` 18.7 in the image [image]. One process per connection keeps the session; each request is one batch ended by `GO`, then a sentinel `PRINT` | `EXEC sp_executesql @q, @d, @p1 = .., ..` with the declarations of G21. `sqlcmd` breaks input lines after 4,096 bytes, so the statement, the declarations and each text or bytes value go as hex lines of 1,000 characters into `VARBINARY(MAX)` variables, and each argument is on its own line; `-x -y 0`. After an error a later statement of the same batch breaks the session, so the user's statement is the last of its batch, and the next batch reads `@@ROWCOUNT` and `@@TRANCOUNT` (the `RC` and `END` lines) (R139, 20 F-12.0.4 to F-12.0.6) | A row statement that starts with `SELECT` or `WITH` gets the suffix `FOR JSON PATH, INCLUDE_NULL_VALUES` from the relay, so `NULL`, text and bytes (base64) are exact. An `OUTPUT` write is read from the text grid with `-s` set to U+001F; its fixture rule: values that `OUTPUT` returns in tests hold no U+001F, no newline and not the text `NULL` [20 P2]. Column types from `sys.dm_exec_describe_first_result_set` in the same batch; `DATETIME2` reads back with `T` (20 F-12.0.6) | `Msg n, Level l` on stderr (`-r1`) gives the number |
| DuckDB | `tests/relay_duckdb.py`, one `.tmp/duckdb/v2.0.1/duckdb -no-agent -json <file>` per connection, with `AI_AGENT` removed from the environment (the coordinator's note: the CLI changes its output format when `AI_AGENT` is set and stdout is not a terminal) | The pinned CLI, one process and one database file per connection group [20 F-12.0.14]. From 12.2 also `--lib`: `libduckdb` v2.0.1 through `ctypes`, one database per group and one connection per connection, so two connections of one process exist (R138). `--lib` is the default for every DuckDB suite once it passes the smoke test; the CLI mode stays for the second-process test and as the fallback | CLI: `PREPARE reify_s AS <sql>`, `EXECUTE reify_s(<literals>)`, `DEALLOCATE reify_s`. `--lib`: `duckdb_prepare` and `duckdb_bind_*` | CLI: JSON lines; blob escapes decoded by the relay; types from `DESCRIBE` or `result_types`; `affected` from `.changes on` [20 P3, F-12.0.10]. `--lib`: typed values from the data-chunk API | The error type and message (§2.8) |

Rules for every relay (the user's machine rules):

| Rule | How |
| --- | --- |
| Memory (R139) | MySQL `docker run --memory=1g --memory-swap=1g` with `--innodb-buffer-pool-size=64M --performance-schema=OFF`. SQL Server `--memory=2g --memory-swap=2g` with `MSSQL_MEMORY_LIMIT_MB=1536` (not 3 GB: 2 GB ran every probe, 898 MiB used [20 §1]). `libduckdb` with `memory_limit = '1GB'`, `threads = 2` (R138). The relay and the app run under `scripts/capped.sh` (`systemd-run --user --scope -p MemoryMax=16G -p MemorySwapMax=0 timeout 600`). A job that fails at a memory cap is a finding for the design agent; no cap is raised |
| Bounds | At most 10,000 requests and 10,000 rows per reply (as `tests/e2e.py`); each request has a 20 s limit; no loop without a bound |
| Files | DuckDB files, sockets and logs under `.tmp/`; `TMPDIR=<repo>/.tmp/tmp`; never `/tmp` |
| One heavy job | One engine container at a time in `ci_local.sh`; each is stopped and removed at the end |
| Busy guard | The relay answers `InTransaction` for an unpinned request on a connection inside a transaction: MySQL from the relay's count (`START TRANSACTION`, `BEGIN` open; `COMMIT`, `ROLLBACK`, DDL and error 1213 close; MySQL 8.4 has no `@@in_transaction`, R139), SQL Server from `@@TRANCOUNT`, DuckDB from its own count of `BEGIN` and `COMMIT` (as `tests/e2e.py`, 03 Q5) |
| Deadlock and conflict tests (R135) | Pipe mode has one request in flight, so two connections of the app cannot block each other [20 F-12.0.15]. `relay_X.py --contend FILE` runs a scripted second session in a thread the first time a request's `sql` holds the text of `FILE`, and makes the app's transaction the victim (SQL Server `DEADLOCK_PRIORITY HIGH`; MySQL the script writes more rows; DuckDB the script updates the row first). Once per run; no option, no hook. The pipe protocol does not change |
| Fallback | Not needed: P1 and P2 passed [20 P1, P2]. (It was a stdlib Python relay that speaks the MySQL protocol or TDS 7.4) |

### 5.2 What the relays run

| Suite | MySQL | SQL Server | DuckDB |
| --- | --- | --- | --- |
| Golden (no engine) | Yes | Yes | Yes |
| Differential (05 §13.1, `tests/differential.py`, a new target per engine) | Yes | Yes | Yes |
| Writes (`tests/writes.py`) | Yes | Yes | Yes |
| Schema DDL (`tests/schema.py`) | Yes | Yes | Yes |
| Transactions: retry, rollback, savepoints, busy guard | Yes (retry through `--contend`, R135) | Yes (retry through `--contend`, R135) | Yes (no savepoints; retry through `--lib` and `--contend`, R135, R138; the aborted `COMMIT`, R134) |
| Migrations e2e (`examples/e2e/Migrations.roc` with a folder per dialect) | Yes | Yes | Yes |
| Two runners in two processes (`scripts/race.sh`) | Yes | Yes | No: one writer process; a test checks that the second process fails at connect (CLI mode). Two runners on two connections of one process: `--lib` (R138) |
| `verify!` with no drift, and with kept drift (03 R76) | Yes | Yes | Yes |

### 5.3 Platform drivers: out of scope (R128)

| Driver | Why Later | What it needs |
| --- | --- | --- |
| MySQL wire protocol in pure Roc | `caching_sha2_password` needs TLS or RSA encryption of the password for a full login; neither platform's `Tcp` has TLS (03 R91), and RSA in Roc is new work. `mysql_native_password` is off by default in 8.4 and removed in 9.0 | TLS in a platform, or an RSA module |
| TDS (SQL Server) in pure Roc | The login packet goes through TLS unless the server allows encryption off. A full TDS client (`PRELOGIN`, `LOGIN7`, RPC, token stream) is larger than `postgres-wire` | TLS in a platform, or a server with encryption off |
| DuckDB embedded | DuckDB is a C library in the process; a Roc app reaches it only through a platform | A platform with DuckDB, or with a C call interface |

The package ships none of these drivers, now or Later (03 R128, R154); the table records why none exists in a platform. None is needed, because the package's work for these engines is the SQL text, the types and the migrations, and the relays test all three on the engines. An app on these engines supplies its own `Dialect.Driver` (the record is public, 05 §11) or uses `prepared.to_sql()`. The user decided this scope (03 R128).

---

## 6. Build cost

The dynamic budget is tight: `dynamic_dev` is close to its 15 s limit (05 §14.3). New dialects must not add run-time code to a program that does not use them. One run of `dynamic_dev` has a spread as large as its margin (11.6 to 14.5 s at a load of 4 or less for almost the same code, 03 R173), so its time is measured with the paired budget of R173, not with one run.

| Rule | How it holds |
| --- | --- |
| The core never imports a dialect module | 05 §4.1. `Sql`, `Render`, `Dialect`, `Migrate` reach a dialect only through `D.sql_config({})`. A PostgreSQL program's run-time renderer (`Dynamic.rendered`) calls `Postgres.compiler` only, so `Mssql.compiler` is never reachable and never compiled to LLVM |
| `Dialect.standard` does not grow for a new dialect | Every lowering of §4 is in the new module's own `compiler`. The only growth in `standard` is the 11 new `Ast.Ddl` nodes of §3.4, which a dynamic statement reaches through `std_ddl` (05 §14.2 item 4). They are text, about 40 lines. Measured in 12.1: the run-time binaries grew by 75 KB to 82 KB, the static binary not at all (20 §10.2) |
| No `==` on an AST value in any new compiler | As today [source: src/Dialect.roc:501-503]: match, never `==`, so no derived equality of `Ast.Expr` enters a dynamic build (08) |
| No functions in values | `Catalog` and `LockPoll` are in the config, which the dynamic value does not store (05 §4.7). The template of a captured list upsert holds one function value, `Batch.key_check` (R166); a template is in a `Prepared` payload, which already holds `read`, never in the `Dynamic` value |
| Type checking | A program that imports the package type-checks every module of it, so three modules of about 400 lines each add to `roc check` of every program. Phase 12.1 measures `roc check` and `dynamic_dev` with three empty dialect modules. If `roc check` of a PostgreSQL-only program grows by more than 0.5 s, or any §14.3 row fails, the three dialects move into separate packages (`mysql/`, `mssql/`, `duckdb/`, each with a header that imports `sql`, as `postgres-wire/` is separate, 03 R89), each published as its own bundle (R124). Measured in 12.1 (20 §10.1): +0.32 s (median), and a module that a program does not import is not type-checked, so three 419-line modules cost +0.04 s. Every §14.3 row passed. Decided (R146): the dialects stay modules of the package |
| Measured per sub-phase | The exit test of each sub-phase of Phase 12 runs `scripts/build_budget.sh` (all §14.3 rows) on the PostgreSQL programs, and once on a 400-query dynamic program for the new dialect |
| Shared code (R164) | "Must not add run-time code to a program that does not use them" is about dialect code: a compiler, its lowerings, catalog, `classify`, lock. Shared interface code that a sub-phase's decisions name (an optional field and its default, a shared runner or renderer path) may grow every program. Then: the findings give the bytes of each §14.3 row and their cause; `static_speed` does not grow; a growth of more than 16 KB in one row in one sub-phase, or `dynamic_dev` above 14 s at a load of 3 or less, goes to the design agent before the sub-phase ends. 12.3 (20 §23): +160, +720 and +4,256 bytes of shared runner code, static unchanged, `roc check` +0.02 s: met. 12.2b (20 §29.2): +26,568 bytes in `static_speed` and +30 to +53 KB in the other rows, from the R147 check in shared code: over the limits of this rule, so R166 changes its form (next row). 12.2b2 (20 §33, §35): `static_speed` 1,472 bytes smaller than before 12.2b; `dynamic_speed` and `dynamic_dev` about +9.4 KB of loaded code from R145, R150, R166 and R167, accepted (R175); one `dynamic_dev` run of 14.54 s at load 2.94, not a regression in paired runs (R173). From 12.3b, items (3) and (4) are measured as the next row says |
| Measuring the budget (R173, R175) | Against one reference tree for the rest of Phase 12 (`8f48bbe`, a worktree `.tmp/wt-r0`). Time of `dynamic_dev` (and of any row at 90 % of its limit or more): one warm-up build of each tree, then four alternated pairs; the median of the new tree at most 15 s (05 §14.3); above 14 s at a median load of 4 or less, to the design agent. Growth: the paired difference at most +0.5 s and the pre-LLVM IR count of the 100-query dynamic program at most +2 %, for 12.3b, 12.4 and 12.5 together. Bytes: the sum of `.text`, `.rodata` and `.data.rel.ro` (`size -A`), not the file size, which moves in page steps (20 F-12.2b2.3); `static_speed` at most +1,024, another row at most +16 KB in one sub-phase. 12.3b part A builds the script and takes the reference numbers, with one `--timings` build and a `QUERIES=8` build of each tree to split the fixed cost from the cost for each query. If a limit of 05 §14.3 still fails after a change of code, the design agent gives the data to the user; the limits are the user's |
| Code that only some statements need (R166) | Shared run-time code that only some statements need (the repeated-key check of a captured list upsert) is reached through a value that the renderer writes into those statements' templates, not through a call that every program has, and not through a dialect function. A program without such a statement does not hold the code, on any dialect. 12.2b2 verifies it with a positive control and a mutant (03, "R166: verification") |
| Run-time code and builtins (R171) | 08 §7 item 5: no `List.sort_with` or other builtin with a comparator, no builtin that the program may not hold yet, no call of a large package function for a small part of it; the bytes of a new run-time function are measured in `static_speed` alone before the commit |

---

## 7. Tests

| Kind | Per new dialect |
| --- | --- |
| Golden | `tests/expected/<dialect>_*.txt`: every statement shape of the existing goldens, plus every lowering of §2 |
| Must-not-compile | One case per "Refuse" row of §2, each with a control that compiles; the mutant (the capability added, or the refusal removed) compiles |
| Differential | All cases of 05 §13.1, on the engine, through the relay; the g6 null cases and their `=` mutant; expected differences listed (G17 on SQL Server only) |
| Writes, schema, transactions, migrations | §5.2 |
| Revert check | Each new test is checked against a revert of the change it covers (the organisation's rule) |
| Budget | §6 |

---

## 8. Phase plan

Phase 12 comes after Phase 11 part A and before Phase 11 part B (the release). The release of 0.0.1 moves after Phase 12 (R125). The order puts DuckDB first: it is closest to PostgreSQL, so it tests the shared interface with the least lowering. SQL Server is last: it has the most lowering.

| Phase | Scope | Exit test |
| --- | --- | --- |
| 12.0 Engine probes and relays | The three relays of §5.1 and the probes of §9.1; the engine scripts (`scripts/mysql_local.sh`, `scripts/mssql_local.sh`, `scripts/duckdb_local.sh`) with the memory rules; the probe answers recorded in a new findings file. A probe that contradicts a decision of this document goes back to the design agent before 12.1 | Each relay answers a fixed script of about 40 requests (each `Param` and `Cell` kind, `NULL`, empty text, Unicode, bytes 0 to 255, a unique error, a deadlock or conflict, a transaction, the busy guard) with the expected JSON; every probe has an answer |
| 12.1 Shared interface (built, 20 §8 to §13) | §3: the split `Adapter`, `Dialect.Migrations`, `MigrationLock`, `Catalog`, `LiveTable`; `begin` as `Try`; `savepoints`, `returning_in_order`, `error_aborts` (R134, the probe of R142), `positional_placeholders`; the `Copy` tag of `Migrations.alter` (R132, plans as `InPlace` until 12.2); the 11 `Ast.Ddl` nodes and the plan written through the compiler; `ColumnDef.keyed`; the canonical snapshot reader with type text; capabilities `on_conflict` and `savepoints`; the case-collision check (R126); the toy's migration (§3.6); three copied dialect modules (not committed) for the budget measurement of §6 | PostgreSQL and SQLite golden files, `tests/expected/migrate_plans.txt` and all snapshots byte for byte unchanged (`database_types.txt` changes by design, 20 F-12.1.1); `scripts/all_tests.sh` passes; the toy passes its tests with the five changes of §3.6; must-not-compile `case_collision.roc`; `build_budget.sh` within §14.3; the 0.5 s check of §6 decided (passed, R146) |
| 12.2 DuckDB | `src/Duckdb.roc`; §2 rows for DuckDB; `Postgres.Timestamptz` on DuckDB; the DuckDB catalog and plan with `Copy` (R132); the canonical snapshot through `Sql.schema_text` with `Dialect.sql_ident` (R143); the plan and the runner read `transactional_ddl`, `drop_dependents` and `identity` (`Sequence` writes `CreateSequence`, G36); the repeated-key guard (R136); `error_aborts: true` and no `COMMIT` after a failed probe (R142 rule 2); the DuckDB pin hashes in `scripts/env.sh`; `relay_duckdb.py --lib` (R138, needs the `libduckdb` file) and `--contend` (R135); the relay target in `differential.py`, `writes.py`, `schema.py`, `e2e` | Golden; must-not-compile (`duckdb/savepoint.roc`, `duckdb/fk_cascade.roc`, `duckdb/row_lock.roc`; the partial index is an expect, R152); differential suite on DuckDB 2.0.1 with the g6 mutant failing; writes and schema; transactions with a real conflict retried (if the `libduckdb` file is there; else recorded as not run), the aborted `COMMIT` as `Db(RolledBack)` and the other cases of R142 rule 4; the conflict text recorded and the classifier set to it; migrations e2e (8 schema versions, 05 §13) with each in-place form and a copy, and `verify!`; the plan error for a referenced table; the second writer process refused at connect; budget |
| 12.2b DuckDB follow-up (built, 20 §26 to §31; decisions R166 to R172) | `Adapter.repeated_upsert_key` and the `repeat_check` of `Batch.expand` (R147); `Adapter.upsert_returning_in_order` and `Batch.Template.one_row_steps`, which is also the `Batch` part of R145 (R150); the order check of a rendered DuckDB upsert and of `on_conflict_ignore` with `returning`, and the `NoForm` if needed (R150) | The expects and write cases of R147 (6) and R150 (5) with their revert checks; PostgreSQL and SQLite golden files unchanged; R124 and `build_budget.sh` within §14.3 |
| 12.2b2 Size and reach of the repeated-key check (built, 20 §32 to §38; decisions R173 to R177) | Part A: the check reached through the template of a captured list upsert (`Batch.KeyCheck`, `Batch.key_check`, `repeat_check` with `When`, R166); the `Split` check on every dialect (R167). Part B: SQLite `repeated_upsert_key: EachInTurn` and the toy too; the SQLite guard of a rendered multi-row `DO UPDATE`, after its probes, or the `NoForm` fallback (R168); docs/guide rows for the changed refusals | Part A: the table "R166: verification" of 03 (the bytes of each §14.3 row against before 12.2b, the positive control, the mutant); the `tiny_pg` split case with its revert check (R167). Part B: the probes of R168 (3) recorded; SQLite golden lines change only for a multi-row `DO UPDATE`; the R136 differential cases on both SQLite targets; the `codes` write cases on SQLite; the revert checks of R168 (4); PostgreSQL, MySQL and DuckDB golden files unchanged; R124 and `build_budget.sh` within §14.3 with the bytes of each row (R164) |
| 12.3 MySQL (built, 20 §20 to §25; decisions R155 to R165) | `src/Mysql.roc`; §2 rows for MySQL; `.on_duplicate_key`; non-transactional sections (R117); `Migrations.alter_column: WholeColumn` and `ColumnChange.Whole` in `Migrate` (R141); the reader that spells snapshot identifiers with backticks (R140); `GET_LOCK`; `relay_mysql.py --contend` (R135); the partial index as an expect (R152); suites set up with `Sql.create` (R151) | Golden (with the `Whole` plans of R141 and the reader cases of R140; PostgreSQL and SQLite plans unchanged); must-not-compile (`mysql/returning.roc`, `mysql/on_conflict.roc`, `mysql/full_join.roc`, `mysql/groups_frame.roc`, `mysql/fk_set_default.roc`, `mysql/timestamptz.roc`, `mysql/long_name.roc`; `mysql_distinct_on` when a builder reaches `DISTINCT ON`, R187); differential on MySQL 8.4 with the g6 mutant failing; writes; transactions with a real deadlock (1213) retried; migrations e2e (with a type change of a `CHECK` column, R153), a failed DDL section and its message, two runners in two processes; budget |
| 12.3b Shared measure and MySQL follow-up (after `scripts/ci_local.sh` passes on the 12.2b2 commits, before 12.4; R177) | Part A (shared, its own commit): the paired budget of R173 (`scripts/budget_pair.sh`, `scripts/ir_count.sh` from `.tmp/p7/irc.sh`, the reference tree `8f48bbe` in `.tmp/wt-r0` with its binaries kept); the reference numbers (paired `dynamic_dev`, the IR count, the section bytes of R175, one `--timings` build and a `QUERIES=8` build of each tree, R173 (5)); the `NoForm` of a `DO UPDATE` whose rows become more than one statement (R176) and its `NoForm` row in the error catalogue. Part B (MySQL, its own commit): the index of each foreign key (G54, R156): `CreateTable`, `CreateSnapTable`, `AddConstraint` in `src/Mysql.roc`; `Ast.DropConstraint.kind` filled by the plan; the MySQL `DropConstraint` by `kind`; the two probes of R156 (5) first | Part A: the reference numbers recorded; the expects and SQLite write cases of R176 (3) with the revert check; SQLite and toy golden lines changed only for a two-shape `DO UPDATE`. Part B: the expects, the DDL case and the e2e versions of R156 (6) with the revert check (1553); MySQL golden lines changed only by G54. Both: PostgreSQL and DuckDB golden files and plans unchanged; R124; `build_budget.sh` within §14.3 with the section bytes of each row after each part (R175) and the paired budget at the end (R173) |
| 12.4 SQL Server | `src/Mssql.roc`; §2 rows for SQL Server; predicate and value contexts; `OUTPUT`; `MERGE`; sequences; `sp_getapplock`; `count_utf8_bytes` (R131); bytes slot casts (R133); `returning_in_order: false` (R145; the `Batch` split is built in 12.2b, R150); the form of a captured `MERGE` (a question first, R147); `ALTER COLUMN` nodes as R141 says; `relay_mssql.py --contend` (R135); `Migrations.history_table` (G53, R155); `DROP INDEX .. ON` from `DropIndex.table` (R160); `DropConstraint` with `kind` (R156); `RELAY_MSSQL_KEEP=1` for the race if needed (R163); the captured `MERGE` template with the `repeat_check` of R166 (`Split`, R167) and `Field.key` on its key cells (R174); a rendered `MERGE` with `returning` that `row_each` splits is `NoForm` through the shared rule of R176 | Golden; must-not-compile (`mssql/row_lock.roc`, `mssql/groups_frame.roc`, `mssql/timestamptz.roc`; `mssql_distinct_on` when a builder reaches `DISTINCT ON`, R182); differential on SQL Server 2022 with the g6 mutant failing and the G17 differences listed; writes incl. `RETURNING` order for 50 rows (a rendered insert and an `insert_many`, R145), a concurrent `MERGE`, and an insert of a bound timestamp and time (R157); the order check of 50 rows for a captured upsert with `returning` (R172) and R167's split case with a repeated key; the expect of R176 for a split rendered `MERGE`; transactions with a real deadlock (1205) retried and the `read_only` refusal; migrations e2e and two runners; budget with the section bytes of each row (R175) and the paired budget against the reference tree, within the allowance of R173 (4) |
| 12.5 Close | Docs rows DOC30 to DOC35 (§8.1) with tested snippets; the error catalogue rows of each new dialect; the new modules (or packages, §6) in the bundles of B1 and the local bundle test B2; `ci_local.sh` with the three engine jobs, one at a time; from 12.3 (R165): a MySQL race that interleaves sections (a driver that waits after `RELEASE_LOCK`, as `postgres-interleave`), and the translated `GROUPS` and `RIGHT JOIN` cases written with `ROWS` and `LEFT JOIN` on MySQL; the SQLite page and error catalogue rows of R168 (5), with the refusal of R176; the guide line that the `RETURNING` rows of `insert_from` have no order on any engine (R170) | `scripts/ci_local.sh` passes; the bundle test passes with the new dialects imported from the bundles; every §14.3 row within its limit, `dynamic_dev` by the paired budget against the reference tree (R173) |

### 8.1 Docs rows to add to 05 §15.1

| # | Topic | What the docs say |
| --- | --- | --- |
| DOC30 | Dialects | How a third-party dialect fills `Spec`, `Adapter` and `Migrations`; the five changes of §3.6 (R144); `Dialect.Catalog.from`, `Dialect.LockPoll.from` and the `cell_*` helpers (R146); `alter_column` (R141); `history_table` (R155); `DropIndex.table` and `DropConstraint.kind` (R156, R160); what `error_aborts` costs and that the dialect must run `SELECT 1 AS "alive"` (R142); `repeated_upsert_key` and its three values (R168); a driver must give engine errors as `Server` |
| DOC31 | MySQL | `Sql.schema_text` is the snapshot, not MySQL DDL: use `Sql.create` (R151); no `RETURNING`; `.on_duplicate_key` fires on any unique key; DDL is not transactional, one statement per section, and what to do after a failed section; text columns are binary; a long value in a key column is an error; each foreign key has its own index with the key's name, so an index of your own on the same columns is a second one that you can drop, and an index named as a foreign key of its table is error 1061 (R156); a renamed constraint is a section you write, with the index of a foreign key (R158) |
| DOC32 | SQL Server | `Sql.schema_text` is the snapshot, not T-SQL: use `Sql.create` (R151); trailing spaces in text comparisons (G17); order above U+FFFF; `OUTPUT` and triggers; no read-only transactions; `Dec` range; identity through sequences |
| DOC33 | DuckDB | One writer process; no savepoints; foreign keys without actions; `Unique({ constraint })` is `""` (R137); a table change that DuckDB cannot make in place is a copy of the table, and a table that another table references cannot be copied (R132); an upsert with a repeated key fails, as on PostgreSQL (R136); with captured rows it is `Unsupported` before the statement runs (R147); a captured upsert with `returning` runs one row per step (R150), and so does `on_conflict_ignore` with `returning` (R169); a change of a referenced table other than a nullable `ADD COLUMN` or a default is a section a person writes (R149); `Sql.schema_text` is the snapshot, use `Sql.create` (R151) |
| DOC34 | Drivers | No platform driver for the three engines (R128); supply a `Dialect.Driver`, or use `to_sql()` |
| DOC35 | Error catalogue | The must-not-compile messages of each new dialect (ERR1 to ERR3 extended) |

---

## 9. Probes and unknowns

### 9.1 Probes of Phase 12.0

Answered on 2026-11-25: 20 §2. P7, P9, P12 and P14 changed decisions (R131, R132, R136, R137, R138); the others confirm the rows of §2.

| # | Question | If the answer is no |
| --- | --- | --- |
| P1 | Does `mysqlsh --py` read lines from stdin and keep one classic session, with server-side `PREPARE` and error numbers? | The MySQL relay uses `mysql --xml --force --binary-as-hex` (`NULL` is `xsi:nil`), or the stdlib protocol relay of §5.1 |
| P2 | Does `sqlcmd` keep a session over stdin batches, and does `FOR JSON PATH, INCLUDE_NULL_VALUES` work after a CTE, a set operation and `ORDER BY .. OFFSET .. FETCH`? | The stdlib TDS relay of §5.1 |
| P3 | DuckDB `-json` output of blobs, `NULL`, nested types; `PREPARE` and `EXECUTE` in the CLI | Read the values with `.mode line` and casts in the relay |
| P4 | DuckDB: `CAST(CAST($1 AS JSON) AS BIGINT[])` and the text form for `Text` items | `list_param: ArrayLiteral` with DuckDB's own list text (`['a', 'b']`) |
| P5 | MySQL `JSON_TABLE` column collation against a `utf8mb4_0900_bin` column (no "illegal mix of collations") | Add `COLLATE utf8mb4_0900_bin` to the `JSON_TABLE` column |
| P6 | SQL Server parameter limit for `sp_executesql`: 2,098 or 2,100 | Set `max_params` to the edge found |
| P7 | SQL Server: a lossless UTF-8 byte count of an `NVARCHAR` value (`DATALENGTH(CAST(x COLLATE Latin1_General_100_BIN2_UTF8 AS VARCHAR(MAX)))`) | Refuse (render) `count_utf8_bytes` on SQL Server |
| P8 | DuckDB: `UUID` text is lower case; `now() AT TIME ZONE 'UTC'` | Store `Sql.Uuid` as `VARCHAR`; another UTC form |
| P9 | DuckDB: `ALTER` on a column with an index; `ALTER TABLE .. ADD CONSTRAINT` | The fallbacks of G49 |
| P10 | DuckDB: identity columns | Sequence form (G36) |
| P11 | DuckDB: `RETURNING` order of a multi-row insert | `returning_in_order: false` |
| P12 | DuckDB: `ON CONFLICT DO UPDATE` of an indexed column | Refuse (render) that case |
| P13 | DuckDB: `INSERT INTO t AS t1` | No alias |
| P14 | DuckDB: the exact error texts of §2.8 | Change the classifier to the texts found |
| P15 | DuckDB: `BEGIN TRANSACTION READ ONLY` | Refuse `read_only` at run time, as SQL Server |

### 9.2 What this document does not know

| Item | State |
| --- | --- |
| Every [docs] row | Not run. The differential suite of each sub-phase is the test |
| T-SQL `SUBSTRING` and `LEFT` count on `NVARCHAR` with a `BIN2` collation | Code units [docs]; the differential suite with characters above U+FFFF decides |
| Cost of three modules for `roc check` | §6; measured in 12.1 |
| MySQL 9.x, SQL Server 2025, DuckDB after 2.0.1 | Not supported; each is a new pin with a full run |

---

## 10. For the user

| # | Item | Recommendation |
| --- | --- | --- |
| U-19.1 | SQL Server compares text without trailing spaces in `=`, `GROUP BY`, `DISTINCT`, `UNION` and unique keys, with every collation (G17). This breaks goal 8 of 05 §2.1 ("same answer as Roc, or refused") for text on SQL Server. A refusal of text equality would remove most queries | Accept as a documented exception for SQL Server (DOC32), with the differential cases that show it |
| U-19.2 | 0.0.1 ships MySQL, SQL Server and DuckDB as SQL, types and migrations tested through relays, with no platform driver (§5.3) | Decided by the user (R128): the package is a query builder only and ships no drivers for these engines (R154) |
| U-19.3 | MySQL has no exact upsert with a conflict target, so `on_conflict` does not compile there; the new `.on_duplicate_key` fires on any unique key (G29) | Accept |
| U-19.4 | MySQL DDL is not transactional: a failed section can leave one statement applied (G47) | Accept, with one DDL statement per section and the error message of G47 |
| U-19.5 | Two breaking changes for third-party dialects before 0.0.1: the `Adapter` split and two new capabilities (§3.6) | Accept; nobody outside this repository depends on them yet |
| U-19.6 | 05 names the release `0.1.0` (§15, B3); the README says `0.0.1` | The brief says 0.0.1. 05 §15 keeps its text until the user confirms which number is right |
