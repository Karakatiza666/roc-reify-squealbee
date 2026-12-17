# Must not compile: `returning_key` on a table whose key the app gives (`Sql.KeyOf(Country, Str)`): the database made no key to return (27 R540).
# Control: tests/must-compile/returning_key_given_key.roc.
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

q : Sql.Prepared(Pg, Sql.Key(Country))
q = Sql.insert(countries, { id: Sql.KeyOf.of("ua"), name: "Ukraine" }).returning_key().ready()

main! = |_args| Ok({})
