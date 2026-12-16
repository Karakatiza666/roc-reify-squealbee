# Must not compile: `primary_key` on the row's own generated key (`Sql.Key(Badge)` in `Badge`): that key is an `identity`, or a `Sql.KeyOf(Badge, I64)` that the app gives (27 R535).
# Control: tests/must-compile/key_generated_primary_key.roc (a key of another row as the primary key).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Badge := { id : Sql.Key(Badge), label : Str }.{
	parser_for : _
}

badges : Sql.Table(Pg, Badge)
badges = Sql.table("badges")

badges_def : Sql.Defined(Pg)
badges_def = badges.define().primary_key(|b| b.id).done()

main! = |_args| Ok({})
