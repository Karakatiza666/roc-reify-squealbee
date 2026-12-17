# Control of tests/must-not-compile/returning_key_from.roc: the insert of a query with no `returning_key`.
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

q : Sql.Prepared(Pg, Sql.Written)
q = Sql.insert_from(pg_notes, Sql.from(pg_notes).select(|x| x)).ready()

main! = |_args| Ok({})
