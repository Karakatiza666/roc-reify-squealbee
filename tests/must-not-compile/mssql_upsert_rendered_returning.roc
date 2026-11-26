# Must not compile: an upsert of two rendered rows with `returning` on SQL Server (03 R176). `OUTPUT` of a multi-row statement has no order, so the rows become one statement each, and a split `DO UPDATE` has no form.
# Control: tests/must-compile/mssql_upsert_rendered_returning.roc (the rows as a list value).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mssql

Ms : Mssql.Db({})

Code : { id : I64, code : Str, n : I64 }

NewCode : { code : Str, n : I64 }

codes : Sql.Table(Ms, Code, NewCode)
codes = Sql.table("codes")

q : {} -> Sql.Prepared(Ms, List({ n : I64 }))
q = |{}| Sql.insert_many(codes, [{ code: "a", n: 1 }, { code: "b", n: 2 }]).on_conflict(|c| c.code, |old, new| { ..old, n: old.n + new.n }).returning(|c| { n: c.n }).ready()

main! = |_args| Ok({})
