# Control of tests/must-not-compile/duckdb_upsert_absent_field.roc: every row gives the field.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Duckdb

Duck : Duckdb.Db({})

Code : { id : I64, code : Str, n : I64 }

NewCode : { code : Str, n ?: I64 }

codes : Sql.Table(Duck, Code)
codes = Sql.table("codes")

code_new : Sql.Into(Duck, Code, NewCode)
code_new = codes.into()

rows : List(NewCode)
rows = [{ code: "a", n: 1 }, { code: "b", n: 2 }]

q : {} -> Sql.Prepared(Duck, Sql.Written)
q = |{}| code_new.insert_many(rows).on_conflict(|c| c.code, |old, new| { ..old, n: old.n + new.n }).ready()

main! = |_args| Ok({})
