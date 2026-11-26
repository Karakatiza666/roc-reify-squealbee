# Control of tests/must-not-compile/refuse_outer_join_no_required.roc: the same program without the mistake.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Person : { id : I64, name : Str, score : I64 }

Loose : { a ?: I64, k : I64 }

people : Sql.Table(_, Person, Person)
people = Sql.table("people")

loose : Sql.Table(_, Loose, Loose)
loose = Sql.table("loose")

q : {} -> Sql.Prepared(Pg, List({ id : I64 }))
q = |{}| Sql.from(people).left_join(loose, |p, l| l.?a == Ok(p.id)).select(|(p, _)| { id: p.id }).ready()

main! = |_args| {
	echo!(Str.inspect(q({}).to_sql()))
	Ok({})
}
