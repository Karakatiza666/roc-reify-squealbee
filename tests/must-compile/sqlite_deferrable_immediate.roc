# Control of tests/must-not-compile/sqlite_deferrable_immediate.roc: the
# foreign key `InitiallyDeferred`, which SQLite checks at COMMIT.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Sqlite

Lite : Sqlite.Db({})

Order : { id : I64, total : I64 }

Line : { id : I64, order : I64 }

orders : Sql.Table(Lite, Order)
orders = Sql.table("orders")

lines : Sql.Table(Lite, Line)
lines = Sql.table("lines")

lines_def : Sql.Defined(Lite)
lines_def = lines.define().identity(|l| l.id).references_with(|l| l.order, orders, |o| o.id, { on_delete: Cascade, deferrable: InitiallyDeferred }).done()

main! = |_args| Ok({})
