# Must not compile: SQL cannot filter on a window function's result in the
# same query; the refusal says to read the query with `Sql.from_query`.
# Control: tests/must-compile/refuse_window_filter.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Person : { id : I64, name : Str, score : I64 }

Loose : { a ?: I64 }

people : Sql.Table(_, Person, Person)
people = Sql.table("people")

loose : Sql.Table(_, Loose, Loose)
loose = Sql.table("loose")

q : {} -> Sql.Prepared(Pg, List({ id : I64, r : I64 }))
q = |{}| Sql.from(people).select_w(|w, _s, p| { id: p.id, r: Sql.rank(w, Sql.over(w).order_asc(p.score)) }).filter(|x| x.r < 3).ready()

main! = |_args| Ok({})
