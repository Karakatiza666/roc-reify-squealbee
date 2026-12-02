# Must not compile: prepare! inside a transaction body. The names last until
# the session ends, and the prepared `Conn` is the value that carries them, so
# `prepare!` exists only on `Conn` (03 R303). Control:
# tests/must-compile/prepare_on_tx.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Item : { id : I64, name : Str }

items : Sql.Table(Pg, Item, Item)
items = Sql.table("items")

by_id : I64 -> Sql.Prepared(Pg, List(Item))
by_id = |id| Sql.from(items).filter(|i| i.id == id).ready()

inside! : Sql.Conn(Pg) => Try({}, [Db(Sql.Error), App({}), TooManyRetries(Sql.Error)])
inside! = |conn| conn.transaction!({}, |tx| tx.prepare!(by_id(0)).map_ok(|_| {}).map_err(|e| Db(e)))

main! = |_args| Ok({})
