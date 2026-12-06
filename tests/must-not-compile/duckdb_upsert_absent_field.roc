# Must not compile: a rendered upsert of two rows on DuckDB where a row leaves
# out a `?:` field (20 F-12.3b.2, Q-12.3b.1). The guard of 03 R136 puts the
# rows in a CTE, which has no `DEFAULT`, so the form is refused when it renders.
# Control: tests/must-compile/duckdb_upsert_absent_field.roc (every row gives the field).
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
rows = [{ code: "a", n: 1 }, { code: "b" }]

q : {} -> Sql.Prepared(Duck, Sql.Written)
q = |{}| code_new.insert_many(rows).on_conflict(|c| c.code, |old, new| { ..old, n: old.n + new.n }).ready()

main! = |_args| Ok({})
