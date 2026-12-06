# Control of tests/must-not-compile/mssql_upsert_rendered_returning.roc: the rows as a list value (captured, one row per step).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mssql

Ms : Mssql.Db({})

Code : { id : I64, code : Str, n : I64 }

NewCode : { code : Str, n : I64 }

codes : Sql.Table(Ms, Code)
codes = Sql.table("codes")

code_new = codes.without(|{ id: _, ..r }| r)

q : List(NewCode) -> Sql.Prepared(Ms, List({ n : I64 }))
q = |ns| code_new.insert_many(ns).on_conflict(|c| c.code, |old, new| { ..old, n: old.n + new.n }).returning(|c| { n: c.n }).ready()

main! = |_args| Ok({})
