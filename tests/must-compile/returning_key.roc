# The key that the database made, back from an insert on each dialect (27 R540):
# `RETURNING "id"`, `OUTPUT INSERTED."id"`, and on MySQL the insert, then
# `SELECT LAST_INSERT_ID()` as a second step.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite
import sql.Duckdb
import sql.Mysql
import sql.Mssql

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Duck : Duckdb.Db({})

My : Mysql.Db({})

Ms : Mssql.Db({})

Note := { id : Sql.Key(Note), text : Str }.{
	parser_for : _
}

pg_notes : Sql.Table(Pg, Note)
pg_notes = Sql.table("notes")

lite_notes : Sql.Table(Lite, Note)
lite_notes = Sql.table("notes")

duck_notes : Sql.Table(Duck, Note)
duck_notes = Sql.table("notes")

my_notes : Sql.Table(My, Note)
my_notes = Sql.table("notes")

ms_notes : Sql.Table(Ms, Note)
ms_notes = Sql.table("notes")

pg_add : Str -> Sql.Prepared(Pg, Sql.Key(Note))
pg_add = |t| Sql.insert_new(pg_notes, { text: t }).returning_key().ready()

lite_add : Str -> Sql.Prepared(Lite, Sql.Key(Note))
lite_add = |t| Sql.insert_new(lite_notes, { text: t }).returning_key().ready()

duck_add : Str -> Sql.Prepared(Duck, Sql.Key(Note))
duck_add = |t| Sql.insert_new(duck_notes, { text: t }).returning_key().ready()

my_add : Str -> Sql.Prepared(My, Sql.Key(Note))
my_add = |t| Sql.insert_new(my_notes, { text: t }).returning_key().ready()

ms_add : Str -> Sql.Prepared(Ms, Sql.Key(Note))
ms_add = |t| Sql.insert_new(ms_notes, { text: t }).returning_key().ready()

## A row that the compiler knows (a literal), not one that the program has when it runs.
my_literal : Sql.Prepared(My, Sql.Key(Note))
my_literal = Sql.insert_new(my_notes, { text: "a" }).returning_key().ready()

pg_literal : Sql.Prepared(Pg, Sql.Key(Note))
pg_literal = Sql.insert_new(pg_notes, { text: "a" }).returning_key().ready()

## The same key, by hand, on a database that has `RETURNING`.
pg_by_hand : Str -> Sql.Prepared(Pg, Sql.Key(Note))
pg_by_hand = |t| Sql.insert_new(pg_notes, { text: t }).returning_one(|n| n.id).ready()

texts : Sql.Prepared(db, out) -> List(Str)
texts = |p| (p.to_sql() ?? []).map(|s| s.sql)

expect texts(pg_add("x")) == ["INSERT INTO \"notes\" AS \"t1\" (\"text\") VALUES ($1::TEXT) RETURNING \"id\" AS \"value\""]
expect texts(pg_add("x")) == texts(pg_by_hand("x"))
expect texts(pg_literal) == ["INSERT INTO \"notes\" AS \"t1\" (\"text\") VALUES ('a') RETURNING \"id\" AS \"value\""]
expect texts(lite_add("x")) == ["INSERT INTO \"notes\" AS \"t1\" (\"text\") VALUES (?1) RETURNING \"id\" AS \"value\""]
expect texts(duck_add("x")) == ["INSERT INTO \"notes\" AS \"t1\" (\"text\") VALUES ($1::VARCHAR) RETURNING \"id\" AS \"value\""]
expect texts(ms_add("x")) == ["INSERT INTO [notes] ([text]) OUTPUT INSERTED.[id] AS [value] VALUES (@p1 COLLATE Latin1_General_100_BIN2)"]
expect texts(my_add("x")) == ["INSERT INTO `notes` (`text`) VALUES (?)", "SELECT CAST(LAST_INSERT_ID() AS SIGNED) AS `value`"]
expect texts(my_literal) == ["INSERT INTO `notes` (`text`) VALUES ('a')", "SELECT CAST(LAST_INSERT_ID() AS SIGNED) AS `value`"]

main! = |_args| Ok({})
