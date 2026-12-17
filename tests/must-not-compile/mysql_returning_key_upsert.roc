# Must not compile: `returning_key` on MySQL for an upsert: `LAST_INSERT_ID()` is not the key of a row that it updates (27 R540).
# Control: tests/must-compile/mysql_returning_key_upsert.roc.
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
q = Sql.insert_new(my_notes, { text: "a" }).on_duplicate_key(|old, new| { ..old, text: new.text }).returning_key().ready()

main! = |_args| Ok({})
