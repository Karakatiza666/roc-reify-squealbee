# Control of tests/must-not-compile/returning_key_given_key.roc: the insert with no `returning_key`.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Mysql

Pg : Postgres.Db({})

My : Mysql.Db({})

Country := { id : Sql.KeyOf(Country, Str), name : Str }.{
	parser_for : _
}

countries : Sql.Table(Pg, Country)
countries = Sql.table("countries")

q : Sql.Prepared(Pg, Sql.Written)
q = Sql.insert(countries, { id: Sql.KeyOf.of("ua"), name: "Ukraine" }).ready()

main! = |_args| Ok({})
