# Control of tests/must-not-compile/mssql_returning_capture.roc: it returns columns of the row.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mssql

Ms : Mssql.Db({})

Code : { id : I64, code : Str, n : I64 }

NewCode : { code : Str, n : I64 }

codes : Sql.Table(Ms, Code)
codes = Sql.table("codes")

code_new = codes.without(|{ id: _, ..r }| r)

q : List(NewCode) -> Sql.Prepared(Ms, List({ id : I64, n : I64 }))
q = |ns| code_new.insert_many(ns).returning(|c| { id: c.id, n: c.n }).ready()

main! = |_args| Ok({})
