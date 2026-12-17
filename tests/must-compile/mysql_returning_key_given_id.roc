# Control of tests/must-not-compile/mysql_returning_key_given_id.roc: `insert_new`, which leaves `id` to the database.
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
q = Sql.insert_new(my_notes, { text: "a" }).returning_key().ready()

main! = |_args| Ok({})
