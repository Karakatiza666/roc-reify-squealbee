# Must not compile: `returning_key` on `insert_from`, which writes any number of rows (27 R540).
# Control: tests/must-compile/returning_key_from.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Mysql

Pg : Postgres.Db({})

My : Mysql.Db({})

Note := { id : Sql.Key(Note), text : Str }.{
	parser_for : _
}

pg_notes : Sql.Table(Pg, Note)
pg_notes = Sql.table("notes")

q : Sql.Prepared(Pg, Sql.Key(Note))
q = Sql.insert_from(pg_notes, Sql.from(pg_notes).select(|x| x)).returning_key().ready()

main! = |_args| Ok({})
