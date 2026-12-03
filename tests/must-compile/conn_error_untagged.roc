# Control of tests/must-not-compile/conn_error_untagged.roc (03 R488): the
# helper annotated with the error of `conn.run!` as it is, tagged
# `[Db(Sql.Error)]`, compiles.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Sqlite

Lite : Sqlite.Db({})

Note : { id : I64, body : Str }

notes : Sql.Table(Lite, Note, { body : Str })
notes = Sql.table("notes")

bodies! : Sql.Conn(Lite) => Try(List(Str), [Db(Sql.Error)])
bodies! = |conn| conn.run!(Sql.from(notes).select(|n| n.body).ready())

main! = |_args| Ok({})
