# Must not compile: a captured `Sql.Numeric` in a query of a SQLite database:
# without `Def.numeric` it has no form there yet (03 R298, R309).
# Control: tests/must-compile/numeric_sqlite.roc (the same query on PostgreSQL).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Order : { id : I64, total : Sql.Numeric }

orders : Sql.Table(Lite, Order, { total : Sql.Numeric })
orders = Sql.table("orders")

above : Sql.Numeric -> Sql.Prepared(Lite, List(I64))
above = |least| Sql.from(orders).filter(|o| o.total > least).select(|o| o.id).ready()

main! = |_args| Ok({})
