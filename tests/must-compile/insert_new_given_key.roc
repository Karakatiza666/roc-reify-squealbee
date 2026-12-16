# Control of tests/must-not-compile/insert_new_given_key.roc: the full-row `Sql.insert`, which takes the key.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Country := { id : Sql.KeyOf(Country, Str), name : Str }.{
	parser_for : _
}

countries : Sql.Table(Pg, Country)
countries = Sql.table("countries")

q : Str -> Sql.Prepared(Pg, Sql.Written)
q = |n| Sql.insert(countries, { id: Sql.KeyOf.of("ua"), name: n }).ready()

main! = |_args| Ok({})
