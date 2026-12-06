# Must not compile: an insert of captured rows on SQL Server whose `returning`
# reads a captured value (03 R179 (4)). The `OUTPUT` text of a captured insert
# is fixed when the template is made, so it cannot hold a placeholder.
# Control: tests/must-compile/mssql_returning_capture.roc (it returns columns of the row).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mssql

Ms : Mssql.Db({})

Code : { id : I64, code : Str, n : I64 }

NewCode : { code : Str, n : I64 }

codes : Sql.Table(Ms, Code)
codes = Sql.table("codes")

code_new = codes.without(|{ id: _, ..r }| r)

q : List(NewCode), I64 -> Sql.Prepared(Ms, List({ id : I64, more : I64 }))
q = |ns, k| code_new.insert_many(ns).returning(|c| { id: c.id, more: c.n + k }).ready()

main! = |_args| Ok({})
