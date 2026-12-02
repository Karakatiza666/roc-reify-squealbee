# Must not compile: a dialect that refuses `Sql.Numeric.times`
# (`Spec.refused_prims`, 03 R408), and a lambda that multiplies two
# `Sql.Numeric` values on it: the build stops at the `*` with the reason.
# Control: tests/must-compile/refused_prim.roc (the same dialect, `+`).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Exact :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| Sql.config({ ..Postgres.spec, name: "exact", refused_prims: [{ prim: Code.prim(Sql.Numeric.times), why: "its product loses places" }] }, [])
}

Db : Sql.Db(Exact, Postgres.Caps({}))

Order : { id : I64, price : Sql.Numeric, count : Sql.Numeric }

orders : Sql.Table(Db, Order, { price : Sql.Numeric, count : Sql.Numeric })
orders = Sql.table("orders")

above : Sql.Numeric -> Sql.Prepared(Db, List(I64))
above = |least| Sql.from(orders).filter(|o| o.price * o.count > least).select(|o| o.id).ready()

main! = |_args| Ok({})
