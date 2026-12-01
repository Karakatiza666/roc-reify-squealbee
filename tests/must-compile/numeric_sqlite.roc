# Control of tests/must-not-compile/numeric_sqlite.roc: the same query on
# PostgreSQL, which binds the value as `$1::NUMERIC`.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Order : { id : I64, total : Sql.Numeric }

orders : Sql.Table(Pg, Order, { total : Sql.Numeric })
orders = Sql.table("orders")

above : Sql.Numeric -> Sql.Prepared(Pg, List(I64))
above = |least| Sql.from(orders).filter(|o| o.total > least).select(|o| o.id).ready()

main! = |_args| Ok({})
