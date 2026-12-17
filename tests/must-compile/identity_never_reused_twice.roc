# Control of tests/must-not-compile/identity_never_reused_twice.roc:
# `identity_never_reused` alone, with an `I32` key.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Sqlite

Lite : Sqlite.Db({})

Ticket := { id : Sql.GeneratedOf(Ticket, I32), seat : I32 }.{
	parser_for : _
}

tickets : Sql.Table(Lite, Ticket)
tickets = Sql.table("tickets")

tickets_def : Sql.Defined(Lite)
tickets_def = tickets.define().identity_never_reused(|t| t.id).done()

expect Sql.schema_text([tickets_def]) == "CREATE TABLE \"tickets\" (\"id\" INTEGER PRIMARY KEY AUTOINCREMENT CHECK (\"id\" BETWEEN -2147483648 AND 2147483647), \"seat\" INTEGER NOT NULL CHECK (\"seat\" BETWEEN -2147483648 AND 2147483647)) STRICT;\n"

main! = |_args| Ok({})
