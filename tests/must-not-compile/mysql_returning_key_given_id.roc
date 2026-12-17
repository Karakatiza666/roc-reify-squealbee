# Must not compile: `returning_key` on MySQL for an insert that gives its own `id`: `LAST_INSERT_ID()` is not set by a given key (27 R540).
# Control: tests/must-compile/mysql_returning_key_given_id.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Mysql

Pg : Postgres.Db({})

My : Mysql.Db({})

Note := { id : Sql.Key(Note), text : Str }.{
	parser_for : _
}

my_notes : Sql.Table(My, Note)
my_notes = Sql.table("notes")

q : Sql.Prepared(My, Sql.Key(Note))
q = Sql.insert(my_notes, { id: Sql.Key.of(7), text: "a" }).returning_key().ready()

main! = |_args| Ok({})
