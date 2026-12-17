# Must not compile: `identity_never_reused` beside `identity`: a table has one identity (27 R539).
# Control: tests/must-compile/identity_never_reused_twice.roc (`identity_never_reused` alone).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Sqlite

Lite : Sqlite.Db({})

Ticket := { id : Sql.Key(Ticket), seat : Sql.GeneratedOf(Ticket, I32) }.{
	parser_for : _
}

tickets : Sql.Table(Lite, Ticket)
tickets = Sql.table("tickets")

tickets_def : Sql.Defined(Lite)
tickets_def = tickets.define().identity_never_reused(|t| t.id).identity(|t| t.seat).done()

main! = |_args| Ok({})
