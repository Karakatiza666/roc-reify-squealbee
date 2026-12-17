# Control of tests/must-not-compile/mysql_returning_key_text.roc: the insert with no `returning_key`.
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

q : Sql.Prepared(My, Sql.Written)
q = Sql.insert_new(tags, { label: "a" }).ready()

main! = |_args| Ok({})
