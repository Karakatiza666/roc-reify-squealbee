# Control for tests/must-not-compile/prepare_on_tx.roc: prepare! on the
# `Conn`, and the prepared `Conn`'s transaction runs the statement by its name.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Item : { id : I64, name : Str }

items : Sql.Table(Pg, Item, Item)
items = Sql.table("items")

by_id : I64 -> Sql.Prepared(Pg, List(Item))
by_id = |id| Sql.from(items).filter(|i| i.id == id).ready()

outside! : Sql.Conn(Pg) => Try(List(Item), [Db(Sql.Error), App({}), TooManyRetries(Sql.Error)])
outside! = |conn| match conn.prepare!(by_id(0)) {
	Ok(named) => named.transaction!({}, |tx| tx.run!(by_id(1)).map_err(|e| Db(e)))
	Err(e) => Err(Db(e))
}

main! = |_args| Ok({})
