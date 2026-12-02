# Native enum and domain columns on PostgreSQL (03 R305).
# Run: roc test docs/guide/snippets/native.roc
app [] { sql: "../../../src/main.roc" }

import sql.Sql
import sql.Postgres

# snippet: types
## `CREATE TYPE mood AS ENUM ('Calm', 'Happy', 'Sad')`: the labels are tag names.
## Opaque, so `==` (its own `is_eq`) reaches the translator by name.
Mood :: [Calm, Happy, Sad].{
	from_tag : [Calm, Happy, Sad] -> Mood
	from_tag = |t| Mood.(t)

	tag : Mood -> [Calm, Happy, Sad]
	tag = |Mood.(t)| t

	is_eq : Mood, Mood -> Bool
	is_eq = |Mood.(a), Mood.(b)| a == b

	parser_for : _
	encoder_for : _
}

## `CREATE DOMAIN positive_int AS integer CHECK (VALUE > 0)`: an opaque `I32`.
PositiveInt :: I32.{
	from_value : I32 -> PositiveInt
	from_value = |v| PositiveInt.(v)

	value : PositiveInt -> I32
	value = |PositiveInt.(v)| v

	is_eq : PositiveInt, PositiveInt -> Bool
	is_eq = |PositiveInt.(a), PositiveInt.(b)| a == b

	parser_for : _
	encoder_for : _
}

mood_type : Code.Proxy(Mood)
mood_type = Code.proxy()

positive_int_type : Code.Proxy(PositiveInt)
positive_int_type = Code.proxy()

## The config: each Roc type and the SQL name of its type, and the statements
## that make the types (`Sql.setup`).
config : Sql.Config
config = Postgres.config(
	[
		Postgres.native_types(
			[Postgres.native_type(mood_type, "mood", Code.prim(Mood.is_eq)), Postgres.native_type(positive_int_type, "positive_int", Code.prim(PositiveInt.is_eq))],
			["CREATE TYPE mood AS ENUM ('Calm', 'Happy', 'Sad')", "CREATE DOMAIN positive_int AS integer CHECK (VALUE > 0)"],
		),
	],
)

App :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| config
}

Pg : Sql.Db(App, Postgres.Caps({ native_types : {} }))
# snippet end: types

# snippet: table
Person : { id : I64, mood : Mood, age : Try(PositiveInt, [Null]) }

people : Sql.Table(Pg, Person, { mood : Mood, age ?: PositiveInt })
people = Sql.table("people")

# `"mood" mood NOT NULL`, `"age" positive_int`: no CHECK of the package.
people_def : Sql.Defined(Pg)
people_def = people.define().identity(|p| p.id).done()

# A captured value binds as `$1::mood`.
in_mood : Mood -> Sql.Prepared(Pg, List(I64))
in_mood = |m| Sql.from(people).filter(|p| p.mood == m).select(|p| p.id).ready()

# snippet end: table

expect
	match people_def.statements() {
		[create, ..] => create.contains("\"mood\" mood NOT NULL") and create.contains("\"age\" positive_int,")
		_ => Bool.False
	}

expect
	match in_mood(Mood.from_tag(Happy)).to_sql() {
		Ok([step]) => step.sql.contains("$1::mood")
		_ => Bool.False
	}

main! = |_args| Ok({})
