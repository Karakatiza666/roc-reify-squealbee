# SQL Server

The dialect `Mssql` writes SQL for SQL Server 2022 (T-SQL). Its database type is `Mssql.Db({})`. The package has no SQL Server driver: an app gives `Sql.connect!` its own `Dialect.Driver`. The tests run SQL Server through `tests/relay_mssql.py` and the container of `scripts/mssql_local.sh`.

Placeholders are `@p1`, `@p2`, ..; one value used twice is one placeholder. The driver declares each parameter from its `Param` (`Int` is `BIGINT`, `Real` is `FLOAT`, `Text` is `NVARCHAR(MAX)`, `Bool` is `BIT`, `Bytes` is `VARBINARY(MAX)`); the SQL casts a value whose type that does not give (a date, a time, a timestamp, a decimal, bytes). A `NULL` has no type of its own in a `Param`: a driver declares it with the type of the place it is used in, or SQL Server refuses it where it needs another type (an `NVARCHAR` `NULL` for a `BINARY` column of `Mssql.u128` is error 257, "Implicit conversion from data type nvarchar to binary"). The test relay asks the server (`sp_describe_undeclared_parameters`) and falls back to `NVARCHAR(1)`. A session needs `QUOTED_IDENTIFIER ON` and `ANSI_NULLS ON`, the default of every current client.

What this engine does for each feature that release 0.0.2 added, next to the other engines: [The gaps on each dialect](dialects.md#the-gaps-on-each-dialect). Scripts of the five engines side by side: [Scripts](queries.md#scripts).

## What is different

| Item | On SQL Server | What to do |
| --- | --- | --- |
| Text and trailing spaces | Text columns and literals are `Latin1_General_100_BIN2`: `'a' = 'A'` is false, as in Roc. But SQL Server ignores trailing spaces when it compares text, in every collation: `'a ' = 'a'` is true, also in `GROUP BY`, `DISTINCT`, `UNION`, unique keys, `starts_with` and `ends_with`. This is the one place where a query can give another answer than Roc. `contains` is a search (`CHARINDEX`), not a comparison: it counts trailing spaces, as Roc does | Do not store text whose meaning is in its trailing spaces, or trim it before the write |
| Text order | By UTF-16 code unit: a character above U+FFFF sorts before U+E000 to U+FFFF | Nothing, unless you sort such text |
| `NULL` in a unique key | A unique key (a nullable `unique` column, or a unique key with a nullable column) holds one `NULL` only; other engines allow many. A second `NULL` is error 2627. An upsert with two `NULL` keys inserts both rows (`NULL` never matches) and fails with 2627, with nothing kept | Give a nullable unique column a value, or make the key a `unique_index` (`.unique_index(\|u\| u.?phone)` in place of `.unique(..)`): on SQL Server it is a filtered index, `CREATE UNIQUE INDEX .. WHERE "phone" IS NOT NULL`, which holds many `NULL`s, as the other engines do. A repeated key is then error 2601, `Unique` with the index's name. A foreign key cannot reference a `unique_index` (SQL Server refuses a filtered index there, 1776), so the schema list refuses one at build time |
| Sessions and filtered indexes | A write to a table with a filtered index (a `unique_index` with a nullable column) needs `QUOTED_IDENTIFIER ON` in the session, else error 1934. Every current client turns it on; `sqlcmd` needs `-I` | Keep the client's default |
| Make tables | `Sql.schema_text` is the snapshot text of the migrations, not T-SQL | Use `Sql.create` (or a migration file) to make tables |
| Identity columns | A sequence `<table>_<column>_seq` and a default `NEXT VALUE FOR ..`. An explicit value does not move the sequence. The sequence is in the session's schema, also for a table of `Sql.table_in`, so two tables of one name in two schemas cannot both have an identity column | Do not write ids by hand into an identity column; give a table of another schema that has the name of a table with an identity a `primary_key` |
| A text in a key | A `Str` that is a key or has an index is `NVARCHAR(450)`, or `NVARCHAR(n)` with `Def.varchar`. A longer value is an error (2628), never cut. A primary key holds 900 bytes and any other key 1700, 2 for each character: a key over that stops the build ([Long text keys](keys.md#long-text-keys)) | Keep key texts to 450 characters (850 in a key other than the primary key, with `varchar`), or put the key on a hash column |
| `RETURNING` | `OUTPUT INSERTED..` (or `DELETED..`). An insert of several rows with `returning` runs one row per statement, in one transaction, so the rows come back in input order | Nothing |
| `RETURNING` on a table with a trigger | SQL Server refuses `OUTPUT` without `INTO` on a table that has an enabled trigger: error 334, and the statement changes nothing | Leave out `returning` on that table, and read the row with a query after the write, in the same transaction |
| `RETURNING` of captured rows that reads a captured value | No form: the build stops (`a RETURNING that reads a captured value, in an insert of captured rows`) | Return columns of the row, and add the value in Roc after the statement |
| Many captured rows | Captured rows (`insert_many` of a list value, an insert or an upsert) go at most 1,000 to a statement, and at most 2,098 placeholders: SQL Server takes no more rows in one `VALUES`. The statements of one write run in one transaction, and an upsert whose rows become more than one statement is checked for a repeated key before any is sent | Nothing |
| Many literal rows | An insert of more than 1,000 rows written in the program's text is one statement, and SQL Server refuses it: error 10738 | Give the rows as a list that the program captures |
| A limit of 0 | `FETCH NEXT 0 ROWS` is error 10744, for a literal limit and a bound one | Check that a page size is at least 1 before the call |
| Upsert | `MERGE INTO t WITH (HOLDLOCK) AS t1 USING (VALUES ..) AS reify_src (..) ON .. WHEN MATCHED THEN UPDATE .. WHEN NOT MATCHED THEN INSERT ..;`. `HOLDLOCK` stops two concurrent upserts from both inserting | Nothing |
| Upsert of captured rows with a `?:` field | No form: `MERGE` has no `DEFAULT` in its source rows, so a `?:` field (or a transform's default cell) stops the build | Give the upsert a row type with no `?:` fields: give every field a value |
| Upsert of rendered rows that leave out different `?:` fields | No form: a field that every row leaves out is left out of the `MERGE`'s insert, so the column gets its default; but `MERGE` has no `DEFAULT` in its source rows, so rows where one gives a field and another leaves it out stop the build (`an upsert whose rows leave out different fields`) | Give every row the same fields: set the field in every row (its default value, written out), or leave it out of every row. Or split the rows into one upsert per shape |
| Upsert of several rendered rows with `returning` | No form: the rows run one per statement | Upsert captured rows (`insert_many` of a list value), or one row at a time |
| Upsert with a repeated key | The engine refuses it (8672 or 2627) and keeps nothing; captured rows that the package splits into several statements are refused before they are sent | Send each key once |
| `on_conflict_ignore` with a repeated key | A key repeated inside one statement is error 2627 with nothing kept; PostgreSQL keeps the first row. Across the statements of a split, the later row is skipped, as on PostgreSQL | Remove repeated keys first |
| Foreign key actions on two paths | SQL Server refuses a foreign key with `CASCADE`, `SET NULL` or `SET DEFAULT` that makes a second path of actions from one table to another, or a cycle (a self-reference with an action): error 1785 when the DDL runs, and the `CREATE TABLE` or the migration section fails as a whole. The package finds it first: `Sql.schema_text`, `Sql.create`, `Sql.statements` and the migration tool stop the build and name the two keys and the paths (`users` → `teams` → `posts`; `users` → `posts`). It counts the `on_delete` actions and the `on_update` actions apart, as SQL Server does, and two keys between one pair of tables as two paths. `NoAction` and `Restrict` make no path | Use `Restrict` (`NO ACTION`) on one of the keys, and do that action in the app |
| Window frames | `GROUPS`, `EXCLUDE` and `RANGE` with an offset have no form: the build stops | Use `ROWS` |
| Row locks, `DISTINCT ON` | No `row_locks` and no `distinct_on` in `Mssql.Caps`: `for_update()` and `distinct_on` do not compile | Use a transaction with `Serializable`; for `DISTINCT ON`, number the rows of each key with `Sql.row_number` and keep the first ([queries](queries.md)) |
| `Postgres.Timestamptz` | `DATETIMEOFFSET` keeps the offset, so the type has no column type and the build stops | Store a `Sql.Timestamp` in UTC |
| `CURRENT_TIMESTAMP` (`Ast.Keyword`, a default) | `SYSUTCDATETIME()`: UTC, not the server's time zone | Nothing |
| Identifiers | `[name]`, at most 128 characters. A longer name stops the build; the package never cuts it | Use shorter names |
| `ON DELETE RESTRICT` | `NO ACTION`: the same, as SQL Server has no deferred checks | Nothing |
| Read-only transaction | No form: `transaction!({ read_only: Bool.True }, ..)` gives `Db(Unsupported("a read-only transaction has no form on mssql"))` before `BEGIN` | Leave out `read_only` |
| Isolation level | `SET TRANSACTION ISOLATION LEVEL ..` before `BEGIN TRANSACTION`, and `READ COMMITTED` again after the transaction | Nothing |
| Savepoints | `tx.savepoint!` and `atomic()` inside a transaction use `SAVE TRANSACTION` and `ROLLBACK TRANSACTION`; there is no release | Nothing |
| An error in a transaction | A failed statement (such as 2627) does not end the transaction: a body that catches the error and goes on commits the other writes. A deadlock (1205) ends it | Return the error from the body to roll back |
| Errors | 2627 and 2601 are `Unique` (with the key name), 547 `ForeignKey` or `Check`, 515 `NotNull`, each with the names of the message in `info` ([below](#server-errors)), 1205 `Deadlock` and 3960 `Serialization` (`transaction!` retries both), 1222 `LockNotAvailable` (not retried) | Nothing |

## Migrations

SQL Server DDL is transactional: each section runs in a transaction, and a failed section keeps nothing. The runners' lock is the application lock `sp_getapplock` on `reify_sql_migration`, owned by the session, which the runner tries every 50 ms.

| Change | Plan on SQL Server |
| --- | --- |
| A column's type | The column's default and checks are dropped, `ALTER TABLE .. ALTER COLUMN` with the new type and the old nullability, then the default and checks again. SQL Server refuses to alter a column that a key, an index or a foreign key reads (error 5074), so the plan drops, before, each index on the column, its primary key and unique keys, and the foreign keys that read it (its own, and those of other tables that reference it), and makes them again after: the keys, then the foreign keys |
| `NOT NULL` | `ALTER COLUMN` with the column's type |
| A default | Each default is a named constraint `<table>_<column>_default`, found in `sys.default_constraints` when it is dropped |
| A dropped column | Its default and checks first (found in the catalog), then `DROP COLUMN` |
| A renamed table, column, index or constraint | `EXEC sp_rename`, with the schema in the path for a table of `Sql.table_in` (`N'[app].[t].[c]'`) |
| A table moved to another schema (`renaming_table("app.t", "audit.t")`) | `ALTER SCHEMA [audit] TRANSFER [app].[t]`, then `sp_rename` when the name changes too |
| The primary key | Named `<table>_pkey`, so a plan can drop it |
| An identity added to or dropped from a column | No form: write the section by hand |
| `verify!` of defaults and checks | Reads `sys.default_constraints` and `sys.check_constraints`. SQL Server stores `IN (..)` as `OR` in another order, each literal in parentheses, and `COLLATE` after them; `verify!` compares the canonical form. The default of the identity's sequence is not compared ([Migrations](migrations.md#what-verify-compares)) |

## Server errors

The driver puts SQL Server's error number in `code` (`2627`), and, where it can, the place of the error from the message's header in `context`: `procedure P, line N`, or `line N`. The dialect reads the rest from the English message and fills each `info` field that the driver left `""`; a field the driver gave is kept. A server in another language still classifies by the number, with the names `""`.

| Number | Class and payload | `info` fields the dialect fills |
| --- | --- | --- |
| 2627 | `Unique({ constraint })`: the constraint's name (`users_email_unique`, or `PK__..` for a key made by hand) | `schema`, `table` (`Cannot insert duplicate key in object 'dbo.users'`), `constraint`, `detail`: `The duplicate key value is (a@b.c).` |
| 2601 | `Unique({ constraint })`: the unique index's name (a `unique_index`) | the same |
| 547, `FOREIGN KEY` (an `INSERT` or `UPDATE` of the child) | `ForeignKey({ constraint })` | `schema`, `table` and `column` of the **referenced** table (as the message names it), `constraint` |
| 547, `REFERENCE` (a `DELETE` or `UPDATE` of the parent) | `ForeignKey({ constraint })` | `schema`, `table` and `column` of the **referencing** table, `constraint` |
| 547, `CHECK` | `Check({ constraint })` | `schema`, `table`, `column` when the message names one (a table check names none), `constraint` |
| 515 | `NotNull({ column })` | `schema`, `table`, `column` |

A value of the row (the duplicate key) is only in `detail`, never in a name field. `Sql.unique_columns` reads `info.schema`, so it tells apart two tables of one name in two schemas.

## Schemas

`Mssql.Caps` has `schemas`: `Sql.table_in("app", "users")` is the table `[app].[users]`.

| Item | On SQL Server |
| --- | --- |
| A table's name | `[app].[users]`; a table of `Sql.table` has no schema in its name, so it is in the session's schema (`SCHEMA_NAME()`, usually `dbo`) |
| A new schema (`Sql.create`, a plan) | `IF SCHEMA_ID(N'app') IS NULL EXEC(N'CREATE SCHEMA [app]')`: `CREATE SCHEMA` must be the first statement of its batch (error 111), so it runs through `EXEC`, also inside a migration's transaction |
| A move (`renaming_table("app.t", "audit.t")`) | `ALTER SCHEMA [audit] TRANSFER [app].[t]`; to the session's schema, the name of `SCHEMA_NAME()` through `EXEC` |
| A foreign key to a table of another schema | Allowed: `REFERENCES [app].[t] (..)` |
| Renames | `sp_rename` paths name the schema: `N'[app].[t]'`, `N'[app].[t].[c]'` |
| `verify!` | Reads `sys.tables` of every schema but `sys`, `INFORMATION_SCHEMA`, `guest` and the `db_*` roles; it compares the session's schema and the schemas the definitions name, so a table of an unrelated schema is not reported |
| The history table and the lock | In the session's schema, as without schemas |

The app's login needs the rights on each schema it names (`CREATE SCHEMA` needs `CREATE SCHEMA` on the database).

## Exact decimals

`Sql.Numeric` needs `Def.numeric(c, p, s)` on SQL Server: the column is `DECIMAL(p, s)`.

| Item | On SQL Server |
| --- | --- |
| A column | `DECIMAL(p, s)` for `p` up to 38. A precision above 38 stops the build (`numeric_precision_mssql`), never cut; `(39, 18)` is `Dec`'s form and is `DECIMAL(38, 18)`, as a `Dec` column |
| A captured value (a value of a lambda, which has no column) | `CAST(@p1 AS DECIMAL(38, 18))`. A value that does not fit, with more than 18 places or more than 20 integer digits, is a `Bind` error before anything is sent (`the value .. does not fit DECIMAL(38, 18)`); it is never rounded |
| Comparisons (`==`, `<`, `<=`, `>`, `>=`) and unary `-` | Yes |
| `+`, `-`, `*` | Refused at build time: above precision 38 SQL Server cuts the scale of the result (`DECIMAL(38, 20) * DECIMAL(38, 20)` has 6 places) |
| `round_to` | Refused: `ROUND(1.555, 2)` is `1.560`, with the input's scale, not Roc's `1.56` |
| A cell | The driver gives a `DECIMAL` as `Text` of its digits with its scale (`3.37500`) or as `Int`; a `Real` for a `Sql.Numeric` field is a `Decode` error |

Do the arithmetic in Roc after the read (`Sql.Numeric.plus`, `times`, `round_to` are exact there), or use `Dec`.

## Scripts

`Sql.Unchecked.script(text)` sends a text of several statements with no values through the driver's `script!`. A driver of SQL Server's protocol sends it as one batch (a TDS `SQLBatch`); the test relay runs it with `EXEC (@s)`.

| Rule | Why |
| --- | --- |
| No `GO` | `GO` is a separator of `sqlcmd` and SSMS, not T-SQL: the server reads it as a name |
| `CREATE VIEW`, `PROCEDURE`, `FUNCTION`, `TRIGGER` and `SCHEMA` alone, one per script | Each must be the first statement of its batch (error 111) |
| Write `SET XACT_ABORT ON;` first to stop at the first error | Without it a failed statement (a constraint, error 2627) ends only itself: the statements before and after it stay, and the script's answer is the error. With it the batch stops at the error, and inside a transaction the whole transaction rolls back |
| Balance `BEGIN TRANSACTION` and `COMMIT` inside the script, or run it inside `transaction!` | A batch that leaves a transaction open is error 266 through `EXEC`, and the transaction stays open |

## What a driver of this engine may add

The package has no SQL Server driver. A driver gives `execute!` and `begin!`; these optional fields of `Dialect.Connection` make more of the package work:

| Field | What SQL Server has for it |
| --- | --- |
| `script!` | One `SQLBatch` of the whole text (rules [above](#scripts)) |
| `Reply.columns` | The result's column metadata (`COLMETADATA`, or `sys.dm_exec_describe_first_result_set`) with SQL Server's type names (`bigint`, `nvarchar`, `decimal`): `Sql.Unchecked.query` then checks an empty reply's types too |
| `ServerFailure.context` | `procedure P, line N` from the error's `ERROR` token |
| `run_all!` | The requests sent together (one batch, or several RPCs before the first answer is read), each result read in turn |
| `status!` | `@@TRANCOUNT` (the relay's busy guard), or the transaction descriptor of the `ENVCHANGE` tokens |
| `prepare!`, `execute_named!` | `sp_prepare` and `sp_execute` |
| `preset` | The login's `APP_NAME`, the language (`us_english`, so that the messages above are read), `QUOTED_IDENTIFIER ON` and `ANSI_NULLS ON` |
