# Must not compile: the plugin of the database's own enum and domain types
# (`Postgres.native_types`) on a SQLite config. SQLite has no such types, so
# the config's conflict check refuses it while the compiler evaluates the
# constant (03 R305).
# Control: tests/must-compile/native_type_sqlite.roc (the same on PostgreSQL).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Mood :: [Calm, Happy].{
	from_tag : [Calm, Happy] -> Mood
	from_tag = |t| Mood.(t)

	tag : Mood -> [Calm, Happy]
	tag = |Mood.(t)| t

	is_eq : Mood, Mood -> Bool
	is_eq = |Mood.(a), Mood.(b)| a == b

	parser_for : _
	encoder_for : _
}

mood_type : Code.Proxy(Mood)
mood_type = Code.proxy()

App :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| app_config
}

app_config : Sql.Config
app_config = Sqlite.config([Postgres.native_types([Postgres.native_type(mood_type, "mood", Code.prim(Mood.is_eq))], ["CREATE TYPE mood AS ENUM ('Calm', 'Happy')"])])

Lite : Sql.Db(App, Sqlite.Caps({ native_types : {} }))

feelings : Sql.Table(Lite, { id : I64, mood : Mood }, { mood : Mood })
feelings = Sql.table("feelings")

expect Sql.config_of(feelings).capabilities().contains("native_types")

main! = |_args| Ok({})
