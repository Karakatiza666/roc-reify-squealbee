# Must not compile: `Mysql.enum_type` with no labels (03 R417): the config
# that holds it stops the build.
# Control: tests/must-compile/mysql_enum_empty.roc (the same type with two labels).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mysql
import sql.Postgres

Mood :: [Calm, Happy].{
	is_eq : Mood, Mood -> Bool
	is_eq = |Mood.(a), Mood.(b)| a == b

	parser_for : _
	encoder_for : _
}

mood : Code.Proxy(Mood)
mood = Code.proxy()

moods_config : Sql.Config
moods_config = Mysql.config([Postgres.native_types([Mysql.enum_type(mood, [], Code.prim(Mood.is_eq))], [])])

main! = |_args| Ok({})
