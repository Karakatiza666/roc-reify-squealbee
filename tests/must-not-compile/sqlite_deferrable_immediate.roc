# Must not compile: a foreign key `Deferrable` on SQLite (27 K6). SQLite
# has no `SET CONSTRAINTS`, so a key checked at each statement cannot be
# deferred later: the schema is refused when it is evaluated.
# Control: tests/must-compile/sqlite_deferrable_immediate.roc (`InitiallyDeferred`).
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
lines_def = lines.define().identity(|l| l.id).references_with(|l| l.order, orders, |o| o.id, { on_delete: Cascade, deferrable: Deferrable }).done()

main! = |_args| Ok({})
