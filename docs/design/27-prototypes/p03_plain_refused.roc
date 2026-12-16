# P03 (negative): the stand-in insert_new on a plain row (`id : I64`): a type error.
app [main!] { sql: "../../../src/internal.roc" }

import sql.Sql
import sql.Postgres
import sql.Bind

Pg : Postgres.Db({})

Generated := []

Keyed(t, k, o) := k.{
	encoder_for : _
	parser_for : _
}

User : { id : I64, name : Str }

users : Sql.Table(Pg, User)
users = Sql.table("users")

insert_gen : Sql.Table(Sql.Db(d, c), { id : Keyed(t, k, Generated), ..new }), Code.Binds(Code(new), Bind.Format) -> Sql.Insert(Sql.Db(d, c), { id : Keyed(t, k, Generated), ..new }) where [d.Sql.Dialect]
insert_gen = |tbl, code| Sql.insert_new(tbl, code)

bad : Str -> Sql.Prepared(Pg, Sql.Written)
bad = |n| insert_gen(users, { name: n }).ready()

main! = |_args| Ok({})
