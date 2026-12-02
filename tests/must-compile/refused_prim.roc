# Control of tests/must-not-compile/refused_prim.roc: the same dialect, which
# refuses `Sql.Numeric.times` (`Spec.refused_prims`, 03 R408), and a lambda
# that adds two `Sql.Numeric` values: `+` is not refused.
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
above = |least| Sql.from(orders).filter(|o| o.price + o.count > least).select(|o| o.id).ready()

main! = |_args| Ok({})
