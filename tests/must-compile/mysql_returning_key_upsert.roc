# Control of tests/must-not-compile/mysql_returning_key_upsert.roc: the upsert with no `returning_key`.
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

q : Sql.Prepared(My, Sql.Written)
q = Sql.insert_new(my_notes, { text: "a" }).on_duplicate_key(|old, new| { ..old, text: new.text }).ready()

main! = |_args| Ok({})
