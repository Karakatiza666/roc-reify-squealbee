# Must not compile: `returning_key` on MySQL for a generated key stored as text: only an integer column sets `LAST_INSERT_ID()` (27 R540).
# Control: tests/must-compile/mysql_returning_key_text.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Mysql

Pg : Postgres.Db({})

My : Mysql.Db({})

Tag := { id : Sql.GeneratedOf(Tag, Str), label : Str }.{
	parser_for : _
}

tags : Sql.Table(My, Tag)
tags = Sql.table("tags")

q : Sql.Prepared(My, Sql.GeneratedOf(Tag, Str))
q = Sql.insert_new(tags, { label: "a" }).returning_key().ready()

main! = |_args| Ok({})
