# Writes

<!-- snippet: docs/guide/snippets/writes.roc#writes -->
```roc
## One row; a `?:` field that is absent gets the column's default.
add : NewUser -> Sql.Prepared(Pg, Sql.Written)
add = |u| Sql.insert(users, u).ready()

## Many rows, in statements of one transaction when they are many.
add_all : List(NewUser) -> Sql.Prepared(Pg, Sql.Written)
add_all = |list| Sql.insert_many(users, list).ready()

## Insert, or change the name of the row that has the same email.
upsert : NewUser -> Sql.Prepared(Pg, Sql.Written)
upsert = |u| Sql.insert(users, u).on_conflict(|r| r.email, |old, new| { ..old, name: new.name }).ready()

## Only the changed fields are written.
rename : I64, Str -> Sql.Prepared(Pg, Sql.Written)
rename = |id, name| Sql.update(users, |u| u.id == id, |u| { ..u, name: name }).ready()

## `returning` needs the capability `returning` (PostgreSQL has it).
remove : Str -> Sql.Prepared(Pg, List(I64))
remove = |email| Sql.delete(users, |u| u.email == email).returning(|u| u.id).ready()

```

| Call | SQL |
| --- | --- |
| `Sql.insert(table, row)`, `Sql.insert_many(table, rows)` | `INSERT`. An absent `?:` field and the identity are left to the database |
| `Sql.insert_from(table, query)` | `INSERT .. SELECT` |
| `.on_conflict(\|r\| key, \|old, new\| patch)`, `.on_conflict_ignore(\|r\| key)` | `ON CONFLICT .. DO UPDATE`, `DO NOTHING`, on a database type with the capability `on_conflict` (PostgreSQL, SQLite, DuckDB and SQL Server have it; MySQL has `on_duplicate_key`, [MySQL](mysql.md)). `new` is the row that the insert wanted to write (`excluded`). Two rows with one key fail, as on PostgreSQL: one statement fails on the engine (on SQLite with `integer overflow`); captured rows on SQLite and DuckDB, and captured rows sent as more than one statement, get `Err(Unsupported(..))` before anything is sent ([Errors](errors.md)) |
| `Sql.update(table, \|r\| test, \|r\| { ..r, field: value })` | `UPDATE`; only the changed fields |
| `Sql.update_from(table, other, \|r, o\| test, \|r, o\| patch)` | `UPDATE .. FROM` |
| `Sql.delete(table, \|r\| test)`, `Sql.delete_using(table, other, \|r, o\| test)` | `DELETE` |
| `.returning(\|r\| ..)` | `RETURNING`, on a database type with the capability `returning`. The result is the list of values. The rows of an insert or upsert of given rows (`insert`, `insert_many`) come back in input order on every engine. The rows of `insert_from` come from a query, so they have no order on any engine (03 R170): sort them in Roc, or return a key |

`ready()` gives `Sql.Prepared(db, Sql.Written)` (`{ affected }`), or the list of `returning` values.

Rows known only at run time: on SQLite a column left out is left out of the statement, so rows of other shapes go in other statements. Rows above the dialect's parameter limit (and on SQL Server above 1,000 rows) are split into statements of one transaction.

Refused at the build: a patch that changes nothing, a conflict target that is not columns, a value with no SQL form, `Dec` on SQLite (see [errors](errors.md)).
