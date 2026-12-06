# Errors

The package finds most mistakes while the compiler runs. A mistake that the types cannot show stops the build with a report. The rest come back from `run!` as a value of `Sql.Error`, tagged `Db(..)`.

| Phase | What reports it | Section |
| --- | --- | --- |
| Build | The type checker: a type mismatch or a missing method | [Type errors](#type-errors) |
| Build | The translator: `translation refused`, with a reason | [Refused translations](#refused-translations) |
| Build | A check of the schema or the config: `compile time crash`, with a reason | [Schema and config checks](#schema-and-config-checks) |
| Run | `Db(e)`, `e : Sql.Error`, from `run!`, `connect!`, `transaction!`, `migrate!` | [Run-time errors](#run-time-errors) |

Each row of the build tables has a program in `tests/must-not-compile/` (or `external/tests/must-not-compile/` for plugins). The test harness checks that the program fails with the text in the "Message" column, and that the same program without the mistake (in `tests/must-compile/`) compiles. So the messages here are the messages of the compiler that the tests run.

## Type errors

| Mistake | Message (parts) | Fix | Case |
| --- | --- | --- | --- |
| A misspelled column | `This record does not have a field named emial.` and `So maybe emial should be email?` | Use the field name of the row type | `tests/must-not-compile/misspelled_column.roc` |
| A nullable column read as a required one; a result type that is not the annotation | `This expression is used in an unexpected way.`, then the two types: `List(Try(Str, [Null]))` against `Sql.Prepared(Pg, List(Str))` | Annotate the result as `Try(a, [Null])`, or give a value for the absent case in the lambda (`u.bio ?? ""`) | `tests/must-not-compile/nullable_as_required.roc` |
| An insert without a required field | `This record is missing these fields:` | Give the field; for a column that an insert leaves to its default, use a target with `?:` on it ([writes](writes.md#keys-and-columns-that-the-database-makes)) | `tests/must-not-compile/write_insert_missing_field.roc` |
| A misspelled field in an insert | `Maybe qtty should be qty?` | Use the field name of the row type | `tests/must-not-compile/insert_new_misspelled_field.roc` |
| A field in an insert that is not a column, or the key `id` given to `insert_new` | `type mismatch`, then the record that the insert takes, `{ customer: I64, note ?: Str, qty: I64 }` | Remove the field; to give the key, use `Sql.insert`, which takes the whole row | `tests/must-not-compile/insert_new_key_given.roc` |
| `insert_new` on a table with no field `id`, such as a composite key | `This record is missing the field: id` | Use `Sql.insert` with the whole row, or a target of `without` for a key with another name | `tests/must-not-compile/insert_new_no_id.roc` |
| A 0.0.3 insert of a row with no key, `Sql.insert(orders, { customer: 1, qty: 2 })` | `This record is missing these fields:` with `- id` | Use `Sql.insert_new` ([writes](writes.md)) | `tests/must-not-compile/old_insert_without_key.roc` |
| A 0.0.3 table type with an insert type, `Sql.Table(Pg, Order, NewOrder)` | `The type Sql.Table expects 2 arguments, but got 3 instead.` | Drop the insert type: `Sql.Table(Pg, Order)` | `tests/must-not-compile/old_table_three_args.roc` |
| A remover lambda of `without` that names a field the row does not have | `type mismatch`; the lambda's type has the field, `order_id: _field`, beside the row's | Name a field of the row type | `tests/must-not-compile/remover_missing_key.roc` |
| A clause in the wrong state, such as `filter` after `group_by` | `The value's type, which does not have a method named filter, is:` and `Sql.Grouped(` | Put `filter` before `group_by` (the `WHERE`), or filter the aggregate's result | `tests/must-not-compile/clause_state.roc` |
| A `?:` field in a result without `Sql.null` | `This expression is used in an unexpected way.`, then the two types: `List({ nick: Try(Str, [MissingField]) })` against `List({ nick: Try(Str, [Null]) })` | Write `Sql.null(u.?nick)`: its type is `Try(Str, [Null])`, the type of a nullable column | `tests/must-not-compile/forgotten_null.roc` |
| A statement of one database run on a connection of another | `Sql.Conn(Lite)` against `Sql.Prepared(Pg, Sql.Written)` | Use one database type for the connection and the statement | `tests/must-not-compile/dialect_mismatch.roc` |
| A feature that the database type does not have (a method gate, such as `right_join` on SQLite before 3.39) | `type mismatch`; the type of the expression has the capability as a field, `right_join: {}`, which the database type does not have | Add the capability to the type when the engine has it (`Sqlite.right_join`), or write the query another way. The report has no hint | `tests/must-not-compile/refuse_right_join_sqlite.roc` |
| `returning` on a database type without the capability `returning` | `type mismatch` with `Sql.Prepared(NoReturning, List({ id: I64 }))` | Use a database type with `returning`. `Postgres.Db` and `Sqlite.Db` have it; a dialect of your own declares it | `tests/must-not-compile/write_returning_capability.roc` |
| An upsert (`on_conflict`, `on_conflict_ignore`) on a database type without the capability `on_conflict` | `type mismatch` with `on_conflict: {}` | Use a database type with `on_conflict`. `Postgres.Db` and `Sqlite.Db` have it; a dialect of your own declares it | `tests/must-not-compile/no_on_conflict.roc` |
| `returning` on MySQL | `type mismatch` with `returning: {}` and `Mysql.Caps({})` | Read the rows after the write ([MySQL](mysql.md)) | `tests/must-not-compile/mysql_returning.roc` |
| `returning_one` on MySQL | `type mismatch` with `returning: {}` and `Mysql.Caps({})` | Insert, then read the row by its key with `ready_one()` ([MySQL](mysql.md)) | `tests/must-not-compile/mysql_returning_one.roc` |
| `on_conflict` on MySQL | `type mismatch` with `on_conflict: {}` and `Mysql.Caps({})` | Use `on_duplicate_key`, which fires on any unique key ([MySQL](mysql.md)) | `tests/must-not-compile/mysql_on_conflict.roc` |
| `right_join` on MySQL (no `FULL JOIN`) | `type mismatch` with `right_join: {}` and `Mysql.Caps({})` | Write a `LEFT JOIN` the other way round | `tests/must-not-compile/mysql_full_join.roc` |
| `Sql.table_in` on a database type without the capability `schemas` (SQLite, or a dialect of your own without it; PostgreSQL, DuckDB, MySQL and SQL Server have it) | `type mismatch`; the handle's type has `schemas: {}`, against `Sql.Table(Lite, User)` | Use `Sql.table`; on SQLite keep the tables in one database file ([Tables of schemas](migrations.md#tables-of-schemas)) | `tests/must-not-compile/table_in_sqlite.roc` |
| `distinct_on` on MySQL | `type mismatch` with `distinct_on: {}` and `Mysql.Caps({})` | Number the rows of each key with `Sql.row_number` and keep the first ([queries](queries.md)) | `tests/must-not-compile/mysql_distinct_on.roc` |
| `distinct_on` on SQL Server | `type mismatch` with `distinct_on: {}` and `Mssql.Caps({})` | Number the rows of each key with `Sql.row_number` and keep the first ([queries](queries.md)) | `tests/must-not-compile/mssql_distinct_on.roc` |
| A row lock (`for_update`) on DuckDB | `type mismatch` with `row_locks: {}` and `Duckdb.Caps({})` | DuckDB has no row locks; it finds a write-write conflict at the statement or at `COMMIT`, which `transaction!` retries ([DuckDB](duckdb.md)) | `tests/must-not-compile/duckdb_row_lock.roc` |
| `tx.savepoint!` on DuckDB | `type mismatch` with `savepoints: {}` and `Sql.Tx(Duck)` | DuckDB has no savepoints: any error ends the transaction ([DuckDB](duckdb.md)) | `tests/must-not-compile/duckdb_savepoint.roc` |
| `tx.savepoint!` on a database type without the capability `savepoints` | `type mismatch` with `savepoints: {}` and `Sql.Tx(NoSp)` | Use a database type with `savepoints`. `Postgres.Db` and `Sqlite.Db` have it; a dialect of your own declares it | `tests/must-not-compile/no_savepoints.roc` |
| A plugin's function on a database type without the plugin's capability | `This record is missing the field: pgvector` | Add the capability to the type and the plugin to the config | `external/tests/must-not-compile/capability_missing.roc` |
| A subquery on a table of another database | `Sql.Scope(Sql.Db(Postgres.Plain, Postgres.Caps({})))` | Read only tables of the outer query's database | `tests/must-not-compile/refuse_subquery_other_db.roc` |
| A dynamic clause of another table | `Sql.Clause(Sql.Db(Postgres.Plain, Postgres.Caps({})), Post)` | Make the clause from the same table or query | `tests/must-not-compile/dyn_clause_other_table.roc` |
| `migrate!` on a transaction | `The value's type, which does not have a method named migrate!, is: Sql.Tx(Lite)` | Call `migrate!` on the `Conn`, outside a transaction | `tests/must-not-compile/migrate_on_tx.roc` |
| `prepare!` on a transaction | `The value's type, which does not have a method named prepare!, is: Sql.Tx(Pg)` | Call `prepare!` on the `Conn` before the transaction: a `Tx` of the prepared `Conn` uses its names | `tests/must-not-compile/prepare_on_tx.roc` |
| A transaction inside a transaction | `does not have a method named transaction!, is: Sql.Tx(Lite)` | Use `tx.savepoint!` | `tests/must-not-compile/tx_nested_transaction.roc` |
| A transaction body that returns its own error with no tag | `Try(Sql.Written, [App(_e), Db(Sql.Error)])` | Return `Err(App(..))` for your error and `Err(Db(..))` for a database error | `tests/must-not-compile/tx_body_bare_error.roc` |
| A helper written for 0.0.1 that returns the result of `conn.run!` under the annotation `Try(a, Sql.Error)` | `type mismatch`, then `It has the type: Try(List(Str), [Db(Sql.Error)])` and `But the annotation says it should be: Try(List(Str), Sql.Error)` | Since 0.0.2 the error comes tagged: annotate `Try(a, [Db(Sql.Error)])`, or pass `result.map_err(\|Db(e)\| e)` where a bare `Sql.Error` is wanted ([Run-time errors](#run-time-errors)) | `tests/must-not-compile/conn_error_untagged.roc` |
| A transaction body that tags the error of `tx.run!` again (code written for 0.0.1) | `type mismatch` with `Db([Db(Sql.Error), ..f])` | Drop `.map_err(\|e\| Db(e))`: `tx.run!` gives `[Db(Sql.Error)]` already, so `tx.run!(q)?` passes it on. A helper that takes a `Sql.Tx` returns `Try(a, [Db(Sql.Error)])` | `tests/must-not-compile/tx_run_tagged_twice.roc` |
| A dialect type with no config | `does not have a method named sql_config` | Give the type `sql_config : {} -> Sql.Config` | `tests/must-not-compile/not_a_dialect.roc` |
| A `Str` as a value of an unchecked statement (`${name}` in `Sql.Unchecked.query("..")`) | `type mismatch`, then `Str` and `But you are trying to use it as: Dialect.Param` | Say how the value binds: `${Text(name)}` ([queries](queries.md#raw-sql-sqlunchecked)) | `tests/must-not-compile/unchecked_text_value.roc` |
| A `Str` as the whole text of an unchecked statement | `This argument has the type: Str` and `But the function needs the first argument to be: Sql.Unchecked.Raw` | Write a string literal, or give text that the program builds as pieces: `Sql.Unchecked.pieces([Text(..), Value(..)])` | `tests/must-not-compile/unchecked_str_statement.roc` |
| A value (`${..}`) in the literal of a script (`Sql.Unchecked.script`) | `This string literal is being used where a non-string type is needed.` and `Sql.Unchecked.Script` | A script has no values: write the values in its text, or run the statements with `Sql.Unchecked.execute`, whose `${..}` are bound | `tests/must-not-compile/unchecked_script_value.roc` |
| `Postgres.ilike` in a query of another dialect | `type mismatch` and `This record is missing the field: postgres` | Use `with_ascii_lowercased().contains(..)`, which every dialect has ([queries](queries.md#text-search)) | `tests/must-not-compile/ilike_sqlite.roc` |
| `default_now` on a column that is not a `Sql.Timestamp` | `type mismatch` and `But default_now needs the first argument to be:` | Give the clock default to a `Sql.Timestamp` column | `tests/must-not-compile/default_now_not_timestamp.roc` |
| `/` of two `Sql.Numeric` values | `missing method` and `doesn't have a div_by method` | Divide in Roc after the statement, with the scale you want; PostgreSQL chooses a quotient's scale by a rule of its own ([types](types.md#exact-decimals-of-any-size)) | `tests/must-not-compile/numeric_division.roc` |
| A function that takes a query and a run-time value and filters with it (`\|q, id\| q.filter(\|p\| p.author == id)`) | `reified function captures a value` and `The chain ends in a value of type Sql.Query(Pg, Post), which is neither.` | Make the piece a row function that takes the value (`mine : Post, I64 -> Bool`) and call it in each statement's own lambda (`filter(\|p\| mine(p, id))`), or use a `Clause` ([Reusable pieces](queries.md#reusable-pieces)) | `tests/must-not-compile/fragment_capture.roc` |
| `e.to_str()` or `e.info()` on a `Sql.Error` (code written for 0.0.1) | `missing method`, then `This to_str method is being called on a value whose type doesn't have that method.` and the union spelled out, ending `Server(Dialect.ServerError), Timeout(Str), Unsupported(Str)]` | Since 0.0.2 `Sql.Error` is a plain tag union with no methods (03 R495): write `Sql.error_text(e)`, and `s.info()` in an arm that matched `Server(s)` ([What the server said](#what-the-server-said)) | `tests/must-not-compile/error_text_method.roc` |
| Code written for 0.0.1 that still tags the error of `conn.run!` (`.map_err(\|e\| Db(e))`, `? \|e\| Db(e)`), then reads it as a `Sql.Error` | `type mismatch`, then `[Db(Sql.Error), Server([Unique(_f)])]` and `But the function needs the first argument to be:` `Sql.Error` | Drop the tag: `conn.run!` gives `[Db(Sql.Error)]` since 0.0.2. While the error is only passed on or printed the leftover compiles, and prints as `Db(Db(..))`: search for `\|e\| Db(e)` | `tests/must-not-compile/conn_run_tagged_twice.roc` |
| Code written for 0.0.1 that matches a server error: `Server(ForeignKey)`, `Server(Unique({ constraint }))` | `The first pattern in this match is incompatible.`, then for the record pattern `Hint: This record is missing the field: info`, and for the bare tag `RolledBack, Server([ForeignKey])` in the type the pattern needs | Since 0.0.2 each class carries a record with `info`, and a record pattern without `..` names every field: write `Server(ForeignKey(_))`, `Server(Unique({ constraint, .. }))`. With `..`, a field added later is not a break ([Run-time errors](#run-time-errors)) | `tests/must-not-compile/server_error_bare_tag.roc` |

## Refused translations

The report has the title `translation refused`, a caret under the code that has no SQL form, and the translator's reason.

| Mistake | Message (parts) | Fix | Case |
| --- | --- | --- | --- |
| A function with no SQL form in a lambda | `translation refused` and `` `Num.I64.div_trunc_by` has no SQL form ``` | Compute it in Roc before or after the statement, or use a function that has a SQL form | `tests/must-not-compile/refuse_unmapped_builtin.roc` |
| The same inside a generic query (no database type in its annotation) | `translation refused` and `` `Num.I64.div_trunc_by` has no SQL form ``, with the caret inside the generic function, when a use fixes the dialect | As above. A use that the compiler evaluates as a constant (`pg_halves(1)`) reports a `compile time crash` at the use instead, with the same reason | `tests/must-not-compile/refuse_generic.roc` |
| `Dec` on SQLite | `Dec (SQLite has no exact decimal type; until the Dec storage choices of 05 §8 exist, store an I64 in fixed units or an F64) has no form on sqlite` | Store an `I64` in fixed units (cents), or an `F64` | `tests/must-not-compile/refuse_dec_column_sqlite.roc` |
| A `Sql.Numeric` column (with or without `Def.numeric`) or captured value on SQLite | `` translation refused: `Sql.Numeric` (SQLite has no exact decimal type; store an I64 in fixed units, or use another dialect) has no form on sqlite `` | Store an `I64` in fixed units (cents), or use another dialect ([SQLite](sqlite.md#exact-decimals)) | `tests/must-not-compile/numeric_sqlite.roc` |
| A `Sql.Numeric` column without `Def.numeric` on DuckDB, MySQL or SQL Server (a captured value is bound in the engine's widest `DECIMAL`) | `` translation refused: a `Sql.Numeric` without `Def.numeric` (an exact decimal of any precision: PostgreSQL's `NUMERIC`; DuckDB, MySQL and SQL Server need `Def.numeric(c, p, s)`) `` | Give the column its precision and scale: `.numeric(\|o\| o.total, 12, 2)` ([types](types.md#exact-decimals-on-the-other-dialects)) | |
| An operation that the dialect refuses (its `Spec.refused_prims`), such as `*` of two `Sql.Numeric` values where the engine's result differs from Roc's | `translation refused` and `` `Sql.Numeric.times` has no exact form on exact: its product loses places `` (the dialect's name and its reason) | Do the arithmetic in Roc after the read, or use `Dec` | `tests/must-not-compile/refused_prim.roc` |
| `*` of two `Sql.Numeric` values in a lambda on MySQL | `translation refused` and `` `Sql.Numeric.times` has no exact form on mysql: MySQL caps the scale of a product at 30 places `` | Multiply in Roc after the read, or use `Dec` ([MySQL](mysql.md#exact-decimals)) | `tests/must-not-compile/numeric_times_mysql.roc` |
| `+`, `-`, `*` or `round_to` of `Sql.Numeric` values in a lambda on SQL Server (above precision 38 the engine cuts the scale; `ROUND` keeps the input's scale) | `translation refused` and `` `Sql.Numeric.plus` has no exact form on mssql: SQL Server cuts the scale of a result above 38 digits of precision (do the arithmetic in Roc after the read, or use Dec) `` | Compare in the query, and do the arithmetic in Roc after the read; unary `-` and the comparisons stay ([SQL Server](mssql.md#exact-decimals)) | `tests/must-not-compile/numeric_plus_mssql.roc` |
| A captured value of a type with no column form | `this captured value cannot be bound: the type Cents has no column form` | Capture the backing value, or map the type in a plugin | `tests/must-not-compile/capture_unmapped_opaque.roc` |
| A captured list of `F64` (for `IN`) | `` a captured list of F64 cannot be bound as one parameter; lists of integers and of `Str` can `` | Filter with integers or text | `tests/must-not-compile/refuse_float_list.roc` |
| A nested list inside a nested list | `a nested list inside a nested list has no form` | Read the inner rows with a second statement and put them together with `Sql.group_children` ([queries](queries.md)) | `tests/must-not-compile/nested_list_in_list.roc` |
| Bytes in a nested list | `` bytes (`List(U8)`) in a nested list have no form `` | Read them with a second statement | `tests/must-not-compile/nested_list_bytes.roc` |
| A `Dec` in a nested list | `` a `Dec` in a nested list has no form `` | Read it with a second statement, or store an `I64` in fixed units | `tests/must-not-compile/nested_list_dec.roc` |
| A date, time, UUID, JSON or plugin column type in a nested list | `the column type Sql.Date in a nested list has no form yet` | Read it with a second statement | `tests/must-not-compile/nested_list_date.roc` |
| The rows of a group as a list (`rows.map(..)` in `aggregate`) | `a nested list has no form over the rows of a group` | Read the rows of another table in `select_with` (`t.rows(s)`) | `tests/must-not-compile/nested_list_group.roc` |
| A nested list on SQLite without JSON1 | `` needs the capability `json1` `` | Use a database type with `json1` (`Sqlite.Json1`) | `tests/must-not-compile/nested_list_json1.roc` |
| A conflict target that is not columns | `a conflict target must be columns of the table` | Name the key columns: `.on_conflict(|r| r.email, ..)` | `tests/must-not-compile/write_conflict_target.roc` |
| `returning_one` after `insert_many` of a list the program has when it runs | `` `returning_one` needs an insert of one row, and `insert_many` of a list writes any number of rows `` | `returning(..).ready()`, which gives a list | `tests/must-not-compile/returning_one_many.roc` |
| `returning_one` after `insert_from` | `` `returning_one` needs an insert of one row, and `insert_from` writes any number of rows `` | As above | `tests/must-not-compile/returning_one_from.roc` |
| `returning_one` after `on_conflict_ignore`, which writes no row on a conflict | `` `returning_one` needs an insert of one row, and `on_conflict_ignore` can write none `` | `returning(..).ready()`: an empty list on a conflict. An `on_conflict` upsert writes a row either way and may use `returning_one` | `tests/must-not-compile/returning_one_ignore.roc` |
| `ready_value()` after `select`, `aggregate` or `group_by` (the title is `compile time crash`, at the definition) | `` `ready_value` reads the one row of `totals`, and this read can give any number of rows `` | `ready_one()` (the first row, or `NotFound`) or `ready()` | `tests/must-not-compile/ready_value_select.roc` |
| `ready_value()` after `totals(..).filter(..)`, `limit` or `offset` (`compile time crash`) | `` a `filter` after `totals` (`HAVING`) can leave no row `` | `ready_one()` | `tests/must-not-compile/ready_value_having.roc` |
| A `DO UPDATE` of literal rows that become more than one statement (on SQLite, rows that leave out different `?:` fields) | `an upsert whose rows become more than one statement; give the rows as a list has no form on sqlite` | Give the rows as a list that the program captures (`insert_many(t, rows)`, checked for a repeated key when it runs), or give every row the same fields | `tests/must-not-compile/sqlite_upsert_shapes.roc` |
| The same on SQL Server: a `DO UPDATE` of literal rows with `returning` (`OUTPUT` of several rows has no order, so the rows go one to a statement) | `an upsert whose rows become more than one statement; give the rows as a list has no form on mssql` | Give the rows as a list that the program captures, or upsert one row at a time ([SQL Server](mssql.md)) | `tests/must-not-compile/mssql_upsert_rendered_returning.roc` |
| On SQL Server, a `DO UPDATE` of literal rows that leave out different `?:` fields (the rows are the source of a `MERGE`, which has no `DEFAULT`) | `an upsert whose rows leave out different fields (MERGE has no DEFAULT in its source rows) has no form on mssql` | Give every row the same fields: set the field in every row, or leave it out of every row (then the insert gives it its default). Or split the rows into one upsert per shape ([SQL Server](mssql.md)) | `tests/must-not-compile/mssql_upsert_rendered_shapes.roc` |
| On DuckDB, a `DO UPDATE` of literal rows where a row leaves out a `?:` field (the guard's CTE has no `DEFAULT`) | `an upsert (ON CONFLICT DO UPDATE) of several rows with an absent field has no form on duckdb` | Give every row every field, or give the rows as a list that the program captures | `tests/must-not-compile/duckdb_upsert_absent_field.roc` |
| On SQL Server, an insert of captured rows whose `returning` reads a captured value | `a RETURNING that reads a captured value, in an insert of captured rows has no form on mssql` | Return columns of the row, and add the value in Roc after the statement ([SQL Server](mssql.md)) | `tests/must-not-compile/mssql_returning_capture.roc` |
| A plugin's function without the plugin in the config | `` `Pgvector.cosine_distance` has no SQL form ``` | Add the plugin to the config of the database type | `external/tests/must-not-compile/plugin_absent.roc` |
| A plugin's lowering that refuses | `` `Pgvector.cosine_distance`: this build has no cosine distance ``` | The plugin's reason says what to change | `external/tests/must-not-compile/lowering_refused.roc` |

## Schema and config checks

These checks run where a definition, a schema list or a config is evaluated. Write the schema list and the config as top-level constants: then a problem stops the build (`compile time crash`) and names the table, the column or the plugins.

| Mistake | Message (parts) | Fix | Case |
| --- | --- | --- | --- |
| A capability in the database type with no plugin of that name in the config | `` the database type names the capability `tenancy`, but its config has no plugin `tenancy` `` | Add the plugin to the config, or take the capability out of the type | `tests/must-not-compile/capability_lie.roc` |
| `numeric` on a column that is not a `Sql.Numeric` | `` schema refused: the table `orders`: `numeric` is for a `Sql.Numeric` column; the column `rate` is not one `` | Give `numeric` the `Sql.Numeric` column (it may be nullable) | `tests/must-not-compile/numeric_precision_not_numeric.roc` |
| `numeric` with a scale above its precision (or a precision of 0 or above 1000) | `` the scale 12 is above the precision 2 `` | `NUMERIC(p, s)` has `p` digits, `s` of them after the point: give `s <= p` | `tests/must-not-compile/numeric_scale_above_precision.roc` |
| A plugin with transforms, and a table with no shape in the config | `` the table `posts`: the config has plugins with transforms (audit) but no shape of this table `` | Add `Sql.shape(posts)` to the shapes of `config_with` | `tests/must-not-compile/missing_shape.roc` |
| Two plugins that declare the same thing | `plugin conflict: the plugins vector_a and vector_b both declare the` | Keep one of them | `tests/must-not-compile/plugin_conflict.roc` |
| A plugin that lowers a function the package translates | `plugin conflict: the plugin negate lowers Bool.not, which the package already translates` | Remove that function from the plugin | `external/tests/must-not-compile/core_override.roc` |
| A plugin that renders one node twice on a dialect | `plugin conflict: the plugin twice renders the node x twice on postgres` | Keep one rendering of the node | `external/tests/must-not-compile/node_twice.roc` |
| `Postgres.native_types` on a config of SQLite or another dialect that has no native types | `` plugin conflict: the plugin native_types (`Postgres.native_types`) is for PostgreSQL, DuckDB and MySQL; sqlite has no native enum or domain types `` | Use a tag union without payloads (a `TEXT` column with a `CHECK`) on that dialect ([types](types.md#native-enum-and-domain-columns)); PostgreSQL, DuckDB and MySQL take the plugin | `tests/must-not-compile/native_type_sqlite.roc` |
| `Postgres.native_types` on a config of SQL Server | `` plugin conflict: the plugin native_types is for PostgreSQL, DuckDB and MySQL; SQL Server has no enum types and cannot CAST to an alias type: use a tag union without payloads `` | Use a tag union without payloads (a `TEXT` column with a `CHECK`) | `tests/must-not-compile/native_type_mssql.roc` |
| `Postgres.native_type` of a structural type (`[Calm, Happy]`, `Str`), or a name that is not `name` or `schema.name` | `not a nominal type`; `` Postgres.native_type: `mood x` is not a type name `` | Make the type opaque (`Mood :: [Calm, Happy].{ .. }`); give the SQL name as `format_type` writes it | |
| A plugin transform that crashes | `the broken transform ran` (the transform's own message) | Fix the plugin | `external/tests/must-not-compile/transform_crash.roc` |
| A `GROUPS` window frame on MySQL | `a GROUPS window frame has no form on mysql` | Use `ROWS` or `RANGE` | `tests/must-not-compile/mysql_groups_frame.roc` |
| An identifier longer than 64 characters on MySQL | `(65 characters; MySQL allows 64) has no form on mysql` | Use a shorter name; the package never cuts one | `tests/must-not-compile/mysql_long_name.roc` |
| `ON DELETE SET DEFAULT` on MySQL | `` schema refused: the table `posts`: ON DELETE SET DEFAULT has no form on mysql `` | Use `SetNull`, `Cascade`, `Restrict` or `NoAction` | `tests/must-not-compile/mysql_fk_set_default.roc` |
| A `Postgres.Timestamptz` column on MySQL | `the type Postgres.Timestamptz has no column type` | Store a `Sql.Timestamp` in UTC | `tests/must-not-compile/mysql_timestamptz.roc` |
| A list column (`List(a)`) on MySQL | `` the column `tags`: an array type (use Sql.JsonOf(List(a))) has no form on mysql `` | Use `Sql.JsonOf(List(a))`, a `JSON` column ([MySQL](mysql.md)) | `tests/must-not-compile/schema_array_mysql.roc` |
| `Def.numeric` above MySQL's limits (precision 65, scale 30) | `` `DECIMAL(66, 2)` (MySQL allows a precision of 65 and a scale of 30 at most; `Def.numeric`) has no form on mysql `` | Use a precision of 65 and a scale of 30 at most; the package never clamps ([MySQL](mysql.md#exact-decimals)) | `tests/must-not-compile/numeric_precision_mysql.roc` |
| A foreign key of a table of `Sql.table_in` to a table of `Sql.table` on MySQL | `` a foreign key from a table of the database `blog` to a table of `Sql.table` (MySQL looks for that table in `blog`; give it `Sql.table_in`) has no form on mysql `` | Give the referenced table `Sql.table_in` too ([MySQL](mysql.md#schemas)) | `tests/must-not-compile/mysql_fk_to_session.roc` |
| `Mysql.enum_type` with no labels, an empty label, a NUL or `\`, a trailing space, or a label twice | `Mysql.enum_type: the list of labels is empty` | Give each label once, as MySQL keeps it ([MySQL](mysql.md#native-enum-columns)) | `tests/must-not-compile/mysql_enum_empty.roc` |
| `ON DELETE CASCADE` (or `SetNull`, `SetDefault`) on DuckDB | `` schema refused: the table `posts`: ON DELETE CASCADE has no form on duckdb `` | Use `Restrict` or `NoAction`, and delete the child rows first ([DuckDB](duckdb.md)) | `tests/must-not-compile/duckdb_fk_cascade.roc` |
| On DuckDB, a foreign key from a table of one schema to a table of another (`Sql.table_in`, or a table of the session's schema) | `` schema refused: the table `entries`: a foreign key to a table of another schema (DuckDB: not supported) has no form on duckdb `` | Keep the two tables in one schema: DuckDB 2.0.1 refuses foreign keys across schemas ([DuckDB](duckdb.md#schemas)) | `tests/must-not-compile/duckdb_fk_other_schema.roc` |
| On DuckDB, `Def.numeric(c, p, s)` with a precision above 38 (but `(39, 18)`, the form of `Dec`) | `` `DECIMAL(40, 2)` (the most precision is 38: `Def.numeric`) has no form on duckdb `` | Give a precision of 38 or less ([DuckDB](duckdb.md#exact-decimals)) | |
| On DuckDB, a plan that moves a table to another schema (`--rename-table s.t=u.t`) | `moving a table to another schema (DuckDB has no ALTER TABLE .. SET SCHEMA) has no form on duckdb` | Plan without the rename: the table is dropped and made in the other schema, with the plan's warning about its rows ([DuckDB](duckdb.md#schemas)) | |
| A row lock (`for_update`) on SQL Server | `type mismatch` with `row_locks: {}` and `Mssql.Caps({})` | Use a `Serializable` transaction ([SQL Server](mssql.md)) | `tests/must-not-compile/mssql_row_lock.roc` |
| A `GROUPS` window frame on SQL Server | `a GROUPS window frame has no form on mssql` | Use `ROWS` | `tests/must-not-compile/mssql_groups_frame.roc` |
| A `Postgres.Timestamptz` column on SQL Server | `the type Postgres.Timestamptz has no column type` | Store a `Sql.Timestamp` in UTC | `tests/must-not-compile/mssql_timestamptz.roc` |
| An upsert of captured rows with a `?:` field on SQL Server | `MERGE has no DEFAULT in its source rows) has no form on mssql` | Give the upsert a row type with no `?:` fields ([SQL Server](mssql.md)) | `tests/must-not-compile/mssql_upsert_optional.roc` |
| `numeric(c, p, s)` with a precision above 38 on SQL Server (but `(39, 18)`, which is `Dec`'s `DECIMAL(38, 18)`) | `` `DECIMAL(40, 2)` (SQL Server's most precision is 38: `Def.numeric(c, p, s)` with p at most 38) has no form on mssql `` | Give a precision of at most 38; the package never cuts it ([SQL Server](mssql.md#exact-decimals)) | `tests/must-not-compile/numeric_precision_mssql.roc` |
| A list column (`List(Str)`) on SQL Server, which has no array type | `` schema refused: the table `items`: the column `tags`: an array type (use Sql.JsonOf(List(a))) has no form on mssql `` | Store it as `Sql.JsonOf(List(a))` | `tests/must-not-compile/schema_array_mssql.roc` |
| A field of the insert type of an `into()` target that is not a column | `` Sql.Table.into: the table `items`: the insert type has the field `nick`, which is not a column of the row type `` | Add the column to the row type, or remove the field | `tests/must-not-compile/insert_type_not_in_row.roc` |
| A field of the insert type of an `into()` target with another type than its column | `` the field `price` has the type I64 in the row type and I32 in the insert type `` | Give the field the column's type | `tests/must-not-compile/insert_type_field_type.roc` |
| A NOT NULL column with no default that the insert type of `insert_type(target)` leaves out | `` the column `active` is NOT NULL with no default, and the insert type has no field `active`: every insert would fail `` | Add the field, a default, or make the column nullable | `tests/must-not-compile/schema_missing_column.roc` |
| The identity column in the insert type of `insert_type(target)` | `` the field `id` is the identity column, which the database generates; leave it out of the insert type, or make it `?:` there `` | As the message says | `tests/must-not-compile/insert_type_identity.roc` |
| A foreign key to a column that is not a key | `` which is not its primary key or a unique key; add `unique` to `users`'s definition `` | As the message says | `tests/must-not-compile/schema_fk_not_unique.roc` |
| A foreign key to the key of a `unique_index`, on every dialect (SQL Server cannot reference a filtered index) | `` which is a `unique_index`: a foreign key cannot reference it `` | Make the key `unique` ([SQL Server](mssql.md)) | `tests/must-not-compile/schema_fk_unique_index.roc` |
| Two tables, or two columns of one table, whose names differ only in case | `` the tables `users` and `Users` differ only in the case of their letters `` | Rename one: MySQL, SQL Server and DuckDB read the two names as one, so every dialect refuses them | `tests/must-not-compile/case_collision.roc` |
| Two tables that reference each other | `` schema refused: the tables `users`, `posts` reference each other in a cycle `` | Make one of the references nullable and add it in a later migration, or remove it | `tests/must-not-compile/schema_fk_cycle.roc` |
| `Sql.table_in` with an empty schema | `` Sql.table_in: the schema of the table `users` is empty; a table of the session's `search_path` is `Sql.table("users")` `` | Name the schema, or use `Sql.table` for a table that the `search_path` finds | `tests/must-not-compile/table_in_empty_schema.roc` |
| A CTE named by a handle of `Sql.table_in` | `` translation refused: the CTE `big` is named by a handle of `Sql.table_in`; a CTE has no schema `` | Name the CTE with `Sql.table` | `tests/must-not-compile/table_in_cte.roc` |
| A column type with no form (`U64`, a record, a union with payloads) | `a U64 has no column type: it does not fit a signed 64-bit integer; use I64` | Use the type that the message names | `tests/must-not-compile/schema_type_u64.roc` |
| `Sql.JsonOf` on SQLite without `json1` | `` needs the capability `json1`, which this sqlite database type does not declare `` | Add `json1` to the SQLite type when your SQLite has it | `tests/must-not-compile/schema_json_no_json1.roc` |
| A patch that changes nothing | `translation refused: this patch changes no field, so it would write nothing` | Change a field, or remove the update | `tests/must-not-compile/write_patch_no_change.roc` |
| `ORDER BY` a constant | `translation refused: ORDER BY a parameter or a literal sorts by a constant` | Sort by a column | `tests/must-not-compile/refuse_order_by_constant.roc` |
| An outer join of a table with no required column | `a table whose row has no required column cannot be outer-joined: nothing tells an absent row from a row of NULLs` | Give the table a required column (a key) | `tests/must-not-compile/refuse_outer_join_no_required.roc` |
| A filter on a window function's result | `` a filter over a window function's result has no SQL form in the same query; read the query with `Sql.from_query` and filter that `` | As the message says | `tests/must-not-compile/refuse_window_filter.roc` |

A check of a definition (`check(name, |r| ..)`) that reads a value from around it is refused too (`reified function captures a value`): a definition is stored in the database, so it cannot hold a value of the program (`tests/must-not-compile/schema_capture.roc`).

`ready().map(|rows| ..)` in a chain whose lambda captures a run-time value is refused with `cannot bind this captured value`, and the caret is on the lambda that captures (the `filter`), not on the `map` that causes it (`tests/must-not-compile/map_capture_one_row.roc`, probe G3). `Prepared.map` keeps a function in the bound value, which the compiler cannot bind there. For one row, use `ready_one()`; for one value of `totals`, `ready_value()`; for anything else, call `map` outside the statement function, on its result (`by_id(id).map(..)`).

A dynamic clause that captures a name bound by a `match` pattern is refused (`cannot bind this captured value`). Write the clause in a helper function that takes the value as an argument (`tests/must-not-compile/dyn_match_bound_capture.roc`, fork change F3).

You can run the config checks from a test or a tool, with no schema list: `Sql.config_problems(config, table, capabilities)` and `Sql.conflicts(spec, plugins)` give the same sentences as a list (see [plugins](plugins.md#check-a-config-from-a-test)).

## Run-time errors

Every function that can fail with a `Sql.Error` gives it tagged, `Err(Db(e))` with `e : Sql.Error` (03 R488): `Sql.connect!`, `conn.run!`, `ping!`, `prepare!`, `migrate!`, `adopt!`, `verify!`, `Sql.plan`, `Sql.check`, `Sql.migration`, `plan.renaming`, `plan.renaming_table`, and a statement's `to_sql`, `checked`, `params` and `params_with`, as `tx.run!` does. So `?` merges it with the platform's errors and your own in `main!` or a handler, with no `map_err`. A transaction gives `Db(e)`, `App(e)` (your error) or `TooManyRetries(e)`.

| To | Write |
| --- | --- |
| Match one class | `Err(Db(Server(Unique({ constraint, .. })))) =>` |
| Read what the server said | `Err(Db(Server(s))) => s.info().code` |
| Log any database error | `Err(Db(e)) => Sql.error_text(e)` |
| Pass the result to a function that takes a bare `Sql.Error` (as `failed!` below) | `result.map_err(\|Db(e)\| e)` |
| Compare in a test | `r == Err(Db(RolledBack))`. A comparison written for 0.0.1, `r == Err(RolledBack)`, still compiles and is never true |

The table below names `e`, the error inside `Db(..)`. `Sql.Error` is a plain tag union (03 R495): it has no methods, so its text is the function `Sql.error_text(e)`, and the server's fields are `s.info()` on the `s` of `Server(s)`.

| Error | When it comes | What to do |
| --- | --- | --- |
| `Server(Unique({ constraint, .. }))` | The database refused a write that repeats a key. `constraint` names the key as the engine does: the constraint's or the unique index's name on PostgreSQL (`customers_email_unique`), MySQL (its primary key as `customers.PRIMARY`) and SQL Server; the columns on SQLite (`customers.email`); `""` on DuckDB | Show the user a message; the statement did nothing. `Sql.unique_columns(schema, e)` says which key of the schema it is, the same on every engine ([below](#which-key-a-unique-error-is-about)) |
| `Server(ForeignKey({ constraint, .. }))`, `Server(Check({ constraint, .. }))` | A write broke a foreign key or a `CHECK`. `constraint` is its name on PostgreSQL, a check's name on SQLite, `""` on the other engines for now | Show the user a message; the statement did nothing. On PostgreSQL, `info.detail` says which value (`Key (author)=(5) is not present in table "authors".`) |
| `Server(NotNull({ column, .. }))` | A write gave no value to a `NOT NULL` column. `column` is its name on PostgreSQL and SQLite, `""` on the other engines for now | Give the value |
| `Server(Serialization(_))`, `Deadlock(_)`, `Busy(_)`, `BusySnapshot(_)` | A conflict with another session (SQL Server: 3960 and 1205). Inside `transaction!` these are retried | Outside a transaction, try again or use `transaction!` |
| `Server(LockNotAvailable(_))` | PostgreSQL `55P03`: a lock with `NOWAIT` or a `lock_timeout`. MySQL 1205 (a lock wait timeout) and 3572 (`NOWAIT`); SQL Server 1222 (a lock timeout). None of them is retried | Try again later |
| `Server(Other(info))` | Any other server error. `info.code` is its SQLSTATE, SQLite code, error number or DuckDB error type; `info.message` the engine's text | Read `info.code` |
| `Bind({ slot, message })` with `does not fit DECIMAL(38, 18), the form of a captured Sql.Numeric on this dialect; it is not rounded` | A `Sql.Numeric` that a lambda captures has the widest form of the engine (DuckDB `DECIMAL(38, 18)`); a value with more than 18 places or more than 20 integer digits is refused before anything is sent, never rounded ([DuckDB](duckdb.md#exact-decimals)) | Round the value in Roc first, or compare in Roc after the read |
| `Decode({ column, expected, found })` | A value does not fit the Roc type: a number out of range, a NULL for a required field, a text that is not a date | Make the row type agree with the table; check the migrations ran (`verify!`) |
| `Decode({ column, expected: "a valid value", found: "the text \"NaN\"" })` | A `Sql.Numeric` read of PostgreSQL's `NaN` or `Infinity`, which are not numbers it holds; or of a value with places in a nested list, which arrives as a JSON number (`expected: "an exact number (a Sql.Numeric)"`) | Keep `NaN` out of the column (a `CHECK`), or read it as `Str` with `Sql.Unchecked.query` ([types](types.md#exact-decimals-of-any-size)) |
| `Decode({ column, expected, found })` from `Sql.Unchecked.query` | A column of the reply does not fit its field (a text read into an `I64`: `expected: "an integer (I64)", found: "the text \"O'Brien\""`, on all five engines), or the reply has no column of a field's name (`expected: "a value", found: "NULL or no column"`). Nothing checks the text against the result type before it runs | Name each column of the `SELECT` as its field (`AS name`), and give each field the type of its column ([queries](queries.md#raw-sql-sqlunchecked)) |
| `Decode({ column, expected: "one column of this name", found: "2 columns" })` from `Sql.Unchecked.query` | The reply has two columns of one name (`SELECT a.id, b.id ..`), so a field would read one of them by chance. Checked before any row is read, on every driver | Name each column once (`AS a_id`) |
| `Decode({ column, expected, found: "a column of type text" })` or `found: "no column of that name"` from `Sql.Unchecked.query`, also with no rows | PostgreSQL, and a driver of DuckDB, MySQL or SQL Server that gives `Reply.columns` (03 R421): the driver gives the reply's columns and their types ([a driver of your own](postgres.md#a-driver-of-your-own)), and a field's Roc type cannot read its column's type (`I64` from `text`, `numeric`, `bool` or a float; `Str` from an integer, `bool`, a float or `bytea`; `Bool` from anything but `bool` or an integer), or a required field has no column. A type the check does not know (`citext`, a domain) passes | Give the field the type of its column, or cast the column in the text (`id::int8`) |
| `Bind({ slot, message })` | A parameter cannot be sent; also a plugin's extra that the connection does not have | Give the extra with `conn.with_extra(name, value)` |
| `Bind({ slot, message: "the value 1.0000000000000000001 does not fit DECIMAL(38, 18), the form of a captured Sql.Numeric on this dialect; it is not rounded" })` | A captured `Sql.Numeric` on a dialect that writes it in one fixed form (its `Spec.numeric_any`) has more places or more integer digits than that form holds; nothing was sent | Round it in Roc first (`Sql.Numeric.round_to`), or compare in Roc after the read |
| `Connection(text)` | The connection failed: no server, a refused login, a lost stream. On basic-webserver, `CapacityExhausted` in the text: the process has 64 open streams | Let this `Conn` go and connect again. Answer `CapacityExhausted` with HTTP 503 |
| `Connection("the setting \"TimeZone\" is not allowed: ..")` | A PostgreSQL driver's `settings` names a parameter that the driver sets itself or that has its own field, or a name that is not letters, digits, `_` and `.`; nothing was sent ([PostgreSQL driver](postgres.md#session-settings)) | Use the field the message names, or remove the setting |
| `Connection("the user contains the byte 0")` | A PostgreSQL driver's config has the byte 0 in `user`, `database`, `password`, `application_name` or a setting (the message names it); nothing was sent | Remove the byte 0 |
| `Connection("authentication failed: the server let this login in with no password (trust) ..")` | `require_password: Bool.True`, and the server's `pg_hba.conf` logs the user in with `trust` ([PostgreSQL driver](postgres.md#login-methods)) | Fix the server's `pg_hba.conf`, or check that the host is the right server |
| `Protocol("the statement text contains the byte 0")` | `PgWire.execute!`, `send_execute!` or `simple!` with the byte 0 in the text; nothing was sent, and the session goes on | Remove the byte 0 |
| `InvalidUrl(why)` from `PgCli.from_url`, `PgServer.from_url` | A connection URL with a part the driver does not take: another query key, `sslmode=require` and up, several hosts, a Unix socket, no user, `connect_timeout` on `PgServer` (`why` names it; [PostgreSQL driver](postgres.md#from-a-url)) | Change the URL as `why` says |
| `Timeout(text)` | The PostgreSQL drivers: the server ended a statement with SQLSTATE 57014, after `statement_timeout` or the driver's cancel request ([PostgreSQL driver](postgres.md#statement-timeouts-and-cancel-requests)). The session stays usable; a transaction fails and is rolled back. Also the migration runner, when another runner holds its lock too long | Make the statement faster, or give it a longer limit |
| `Protocol(text)` | The server sent a message the driver did not expect | Let this `Conn` go |
| `Busy(InTransaction)` | A statement on a `Conn` while that `Conn`'s session is in a transaction: the body of `transaction!` used the outer `Conn` (PostgreSQL drivers) | Use `tx.run!` in the body ([transactions](transactions.md#do-not-use-the-outer-conn-in-the-body)) |
| `Busy(Pool)` | A driver reports that its pool is full (no driver of this package does yet) | Try again later |
| `RolledBack` | The server answered `COMMIT` with `ROLLBACK`: on PostgreSQL, a statement in the transaction failed and the body went on | Let the error end the body, or put the statement that may fail in `tx.savepoint!` |
| `Migration({ name, problem })` | `migrate!` refused a file before it ran anything: `Changed` (an applied file changed), `OutOfOrder`, `Edit` (a `-- reify: edit` line is left), `Text`, `ForeignKeyCheck`, `Unplanned` | Restore the applied file, or fix the new one, then deploy again |
| `Migration({ name, problem: Text(..) })` from `adopt!` | The file is in the history already, or it is for another dialect ([Migrations](migrations.md#start-from-an-existing-database)) | Nothing to record: `migrate!` skips a recorded file |
| `Migration({ name, problem: Text(..) })` with `DDL is not transactional` | MySQL: a section failed after the sections before it committed, and it may be applied in part (03 R130) | Check the table, make the database agree with the start of the section, then run `migrate!` again ([MySQL](mysql.md#after-a-failed-section)) |
| A literal multi-row upsert (`on_conflict`) with a repeated key, by engine | PostgreSQL: `Server(Other({ code: "21000", .. }))` (`cannot affect row a second time`). SQLite: `Server(Other({ code: "1", message: "integer overflow" }))`, from the package's guard ([SQLite](sqlite.md)). DuckDB: `Server(Other(..))` whose message has `reify: ON CONFLICT DO UPDATE would change one row twice`, from the package's guard. SQL Server: 8672 or 2627 (next rows). In each case the statement fails and keeps nothing | Send each key once, or give the rows as a captured list: then the package refuses a repeat before it sends anything (`Unsupported`, below) |
| SQL Server `Server(Unique({ constraint }))` (2627, 2601) | A repeated key (2601 names a unique index, such as a `unique_index`), and also: a second `NULL` in a unique key (SQL Server allows one; an upsert with two `NULL` keys inserts both and fails); `on_conflict_ignore` with a key repeated inside one statement (PostgreSQL keeps the first row). Nothing is kept ([SQL Server](mssql.md)) | Give a nullable unique column a value, or make the key a `unique_index`; remove repeated keys before an `on_conflict_ignore` |
| SQL Server `Server(Other({ code: "8672", .. }))` | A `MERGE` (an upsert) whose source rows have one key twice: it would update one row twice. Nothing is kept | Send each key once |
| SQL Server `Server(Other({ code: "1785", .. }))` | `Sql.create` or a migration section: a foreign key with `CASCADE` or `SET NULL` that makes a second path of actions to a table, or a cycle (a self-reference with an action). The `CREATE TABLE` or the section fails as a whole | Use `Restrict` (`NO ACTION`) on one of the keys, and do that action in the app ([SQL Server](mssql.md)) |
| SQL Server `Server(Other({ code: "10744", .. }))` | A limit of 0 (`FETCH NEXT 0 ROWS`), literal or bound | Check that a page size is at least 1 before the call |
| SQL Server `Server(Other({ code: "334", .. }))` | `returning` on a table with an enabled trigger: SQL Server refuses `OUTPUT` without `INTO` there, and the statement changes nothing | Leave out `returning` on that table, and read the row after the write, in the same transaction |
| SQL Server `Server(Other({ code: "2628", .. }))` | A text longer than its key column (`NVARCHAR(450)`): it is never cut | Keep key texts to 450 characters |
| SQL Server `Server(Other({ code: "10738", .. }))` | An insert of more than 1,000 literal rows in the program's text. Captured rows go 1,000 to a statement, so they never meet it | Give the rows as a list that the program captures |
| `Unsupported("a read-only transaction has no form on mssql")` | `transaction!` with `read_only` on SQL Server, before `BEGIN` ([SQL Server](mssql.md)) | Leave out `read_only` |
| `Unsupported(text)` | A dynamic statement that renders at run time, such as a plugin node on a dialect without it. Also `reify: ON CONFLICT DO UPDATE would change one row twice`: an `insert_many(..).on_conflict(..)` whose captured rows repeat a key, or whose key cannot be compared, on DuckDB and SQLite, and on every dialect when the rows are sent as more than one statement; nothing was sent ([DuckDB](duckdb.md#what-is-different), [Writes](writes.md)) | Change the statement; the text names the problem. Send each key once |
| ``Unsupported("this driver cannot run a script: its connection has no `script!`")`` | `Sql.Unchecked.script` on a driver without `script!` (`SqliteServer`, whose platform has no call for several statements); nothing was sent ([queries](queries.md#scripts)) | Run each statement with `Sql.Unchecked.execute` |
| `Unsupported("the statement text contains the byte 0")` | The text of a statement holds the byte 0 (only a `Text` piece of `Sql.Unchecked.pieces` can give one); nothing was sent. The byte would end the text early on the wire | Remove the byte; give a value that holds it as a `Value` piece |
| `NotFound` | A read function of your own (`Sql.from_ast(stmt, read)`) found no value | Handle it in that function |

`TooManyRetries(e)` is the last conflict after `retries` more runs of the body (default 3).

### What the server said

Every class of a `Server(..)` error carries `info : Dialect.ServerInfo`, all that the server said about it. A field that the engine or its driver did not give is `""` (`position` is 0). The PostgreSQL drivers give every field ([PostgreSQL driver](postgres.md#server-errors)); the other drivers give `code` and `message`, and the dialect's classifier fills the fields that the engine's message names: [DuckDB](duckdb.md#server-errors).

On SQLite, `Dialect.sqlite_classify` fills `table`, `column` and `constraint` from the message when the driver left them empty ([SQLite](sqlite.md#server-errors)).

On SQL Server the dialect reads the names of a unique key, foreign key, check or not-null error from the message, and a driver gives the place in `context` ([SQL Server](mssql.md#server-errors)).

On MySQL the classifier reads the names from the message into `schema`, `table`, `column`, `constraint` and `detail` ([MySQL](mysql.md#server-errors)).

| Field | What it holds (PostgreSQL's ErrorResponse field) |
| --- | --- |
| `code`, `message` | SQLSTATE (`C`) or the engine's code; the message (`M`) as the server wrote it, in the server's language |
| `detail`, `hint`, `context` | More about the error (`D`), a suggestion (`H`), where it came from, such as a function (`W`) |
| `position` | The 1-based character of the statement's text where the error is (`P`), as in a syntax error |
| `schema`, `table`, `column`, `data_type`, `constraint` | The objects the error is about (`s`, `t`, `c`, `d`, `n`) |

| Function | Gives |
| --- | --- |
| `s.info()`, on the `s` of `Server(s)` (a `Dialect.ServerError`) | The `info` of any class: `Err(Db(Server(s))) => s.info().code` |
| `Sql.error_text(e)` | The error as text for a log, one fact per line. For a server error, the first line has the code, the class with its key, and the message, then one line per field that is not empty: `server error 23505 (unique key "users_email_unique"): duplicate key value violates unique constraint "users_email_unique"`, `detail: Key (email)=(a@b.c) already exists.`, `table: public.users`. Every other error is one line (`connection error: ..`, `decode error in column "age": ..`) |

Write `Sql.error_text(e)` to a log, for a developer. Do not send it to a client, not even in an HTTP 500 body: the server's message and its fields can name tables, columns and values. To a user, show your own text for the class, and a generic text (such as `internal error`) for an error that is not the user's fault, as the shop example below does.

### Which key a unique error is about

`Sql.unique_columns(schema, e)` maps a `Server(Unique(..))` to the table and the columns of the schema's key: the primary key, a `unique` or a `unique_index`. It reads the names that the package gives keys in DDL (`<table>_pkey`, `<table>_<columns>_unique`), MySQL's `<table>.PRIMARY` and SQLite's column list, so one `match` works on every engine:

<!-- snippet: examples/shop/server.roc#unique -->
```roc
## A unique key, a check or a foreign key is the client's fault: 409 with
## the shop's own text. Any other error is the server's: its whole text goes
## to the log (stderr), and the client gets a 500 with a generic body, since
## `Sql.error_text(e)` can name tables, columns and values.
failed! : Sql.Error => (U16, Str)
failed! = |e| match client_fault(e) {
	Ok(text) => (409, problem(text))
	Err(NotClients) => {
		_ = Stderr.line!("internal error: ${Sql.error_text(e)}")
		(500, problem("internal error"))
	}
}

client_fault : Sql.Error -> Try(Str, [NotClients])
client_fault = |e| match (Sql.unique_columns(Shop.schema, e), e) {
	# Which key of the schema the value repeats (Shop.roc: `unique` and `unique_index`).
	(Ok({ table: "customers", columns: ["email"] }), _) => Ok("the email is taken")
	(Ok({ table: "products", columns: ["barcode"] }), _) => Ok("the barcode is taken")
	(_, Server(Unique(_))) => Ok("a value that must be unique is taken")
	(_, Server(ForeignKey(_))) => Ok("no such row")
	(_, Server(Check(_))) => Ok("a value is out of range")
	_ => Err(NotClients)
}

```

| Result | When |
| --- | --- |
| `Ok({ table, columns })` | The key of the schema, its columns in the order of its definition |
| `Err(Unnamed)` | DuckDB: its message names no constraint (03 R137), only the key's columns (`info.column`, `email` or `a, b`); `unique_columns` takes the one key of the schema with exactly those columns (03 R401), and gives `Unnamed` when no key or the keys of two tables have them. Give the keys of such tables other columns, or tell them apart before the write |
| `Err(NotInSchema(name))` | A key that the schema does not define, such as an index made by hand, or one that keeps an old table's name after a table rename on MySQL or SQL Server (which do not rename constraints) |
| `Err(NotUnique)` | Another error |

A PostgreSQL name longer than 63 bytes is cut by the server; `unique_columns` matches the cut name to the schema's.
