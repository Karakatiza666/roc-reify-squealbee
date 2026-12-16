# Must not compile: `insert_new` on a table whose key the app gives (`Sql.KeyOf(Country, Str)`): it takes only a generated key (27 R534).
# Control: tests/must-compile/insert_new_given_key.roc (the full-row `Sql.insert`, which takes the key).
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
q = |n| Sql.insert_new(countries, { name: n }).ready()

main! = |_args| Ok({})
