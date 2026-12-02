# Control of tests/must-not-compile/native_type_sqlite.roc: the same plugin
# and table on PostgreSQL, which has native enum and domain types (03 R305).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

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
app_config = Postgres.config([Postgres.native_types([Postgres.native_type(mood_type, "mood", Code.prim(Mood.is_eq))], ["CREATE TYPE mood AS ENUM ('Calm', 'Happy')"])])

Pg : Sql.Db(App, Postgres.Caps({ native_types : {} }))

feelings : Sql.Table(Pg, { id : I64, mood : Mood }, { mood : Mood })
feelings = Sql.table("feelings")

expect Sql.config_of(feelings).capabilities().contains("native_types")

main! = |_args| Ok({})
