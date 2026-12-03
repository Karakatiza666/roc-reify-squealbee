# Must not compile (03 R488): a helper written for 0.0.1, annotated with the
# bare `Sql.Error`, that returns the result of `conn.run!`, whose error is
# tagged `[Db(Sql.Error)]` since 0.0.2 (24 C4).
# Control: tests/must-compile/conn_error_untagged.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Sqlite

Lite : Sqlite.Db({})

Note : { id : I64, body : Str }

notes : Sql.Table(Lite, Note, { body : Str })
notes = Sql.table("notes")

bodies! : Sql.Conn(Lite) => Try(List(Str), Sql.Error)
bodies! = |conn| conn.run!(Sql.from(notes).select(|n| n.body).ready())

main! = |_args| Ok({})
