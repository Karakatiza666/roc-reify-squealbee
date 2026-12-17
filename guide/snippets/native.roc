# Native enum and domain columns on PostgreSQL.
# Run: roc test guide/snippets/native.roc
app [] {
	roc: "nightly-reify-2026-12-16-874f20a",
	sql: "../../src/main.roc",
}

import sql.Sql
import sql.Postgres

# snippet: types
## `CREATE TYPE mood AS ENUM ('Calm', 'Happy', 'Sad')`: the labels are tag names.
## Opaque, so `==` (its own `is_eq`) reaches the translator by name; its
## codecs write and read the label.
Mood :: [Calm, Happy, Sad].{
	from_tag : [Calm, Happy, Sad] -> Mood
	from_tag = |t| Mood.(t)

	tag : Mood -> [Calm, Happy, Sad]
	tag = |Mood.(t)| t

	to_str : Mood -> Str
	to_str = |Mood.(t)| match t {
		Calm => "Calm"
		Happy => "Happy"
		Sad => "Sad"
	}

	from_str : Str -> Try(Mood, [NotALabel(Str)])
	from_str = |text| match text {
		"Calm" => Ok(Mood.(Calm))
		"Happy" => Ok(Mood.(Happy))
		"Sad" => Ok(Mood.(Sad))
		_ => Err(NotALabel(text))
	}

	is_eq : Mood, Mood -> Bool
	is_eq = |Mood.(a), Mood.(b)| a == b

	## Bound as its label, `$1::mood`.
	encoder_for : Sql.BindFormat -> (Mood, List(U8) -> Try(List(U8), []))
	encoder_for = |_| |v, out| Sql.bind_text(v.to_str(), out)

	parser_for : encoding -> (state -> Try({ value : Mood, rest : state }, err))
		where [encoding.parse_str : encoding, state -> Try({ value : Str, rest : state }, err), encoding.invalid_value : encoding, state -> err]
	parser_for = |encoding| |state| {
		got = encoding.parse_str(state)?
		match Mood.from_str(got.value) {
			Ok(v) => Ok({ value: v, rest: got.rest })
			Err(_) => Err(encoding.invalid_value(state))
		}
	}
}

## `CREATE DOMAIN positive_int AS integer CHECK (VALUE > 0)`: an opaque `I32`.
PositiveInt :: I32.{
	from_value : I32 -> PositiveInt
	from_value = |v| PositiveInt.(v)

	value : PositiveInt -> I32
	value = |PositiveInt.(v)| v

	is_eq : PositiveInt, PositiveInt -> Bool
	is_eq = |PositiveInt.(a), PositiveInt.(b)| a == b

	## Bound as its digits, `$1::positive_int`; read as an `I32`.
	encoder_for : Sql.BindFormat -> (PositiveInt, List(U8) -> Try(List(U8), []))
	encoder_for = |_| |PositiveInt.(v), out| Sql.bind_text(v.to_str(), out)

	parser_for : encoding -> (state -> Try({ value : PositiveInt, rest : state }, err))
		where [encoding.parse_i32 : encoding, state -> Try({ value : I32, rest : state }, err)]
	parser_for = |encoding| |state| {
		got = encoding.parse_i32(state)?
		Ok({ value: PositiveInt.(got.value), rest: got.rest })
	}
}

mood_type : Code.Proxy(Mood)
mood_type = Code.proxy()

positive_int_type : Code.Proxy(PositiveInt)
positive_int_type = Code.proxy()

## The config: each Roc type and the SQL name of its type, and the statements
## that make the types. A setup statement must be safe to run twice:
## PostgreSQL has no `CREATE TYPE IF NOT EXISTS`, so each one is a `DO` block
## that ignores `duplicate_object`.
config : Sql.Config
config = Postgres.config([
	Postgres.native_types(
		[Postgres.native_type(mood_type, "mood", Code.prim(Mood.is_eq)), Postgres.native_type(positive_int_type, "positive_int", Code.prim(PositiveInt.is_eq))],
		[
			"DO $$ BEGIN CREATE TYPE mood AS ENUM ('Calm', 'Happy', 'Sad'); EXCEPTION WHEN duplicate_object THEN NULL; END $$",
			"DO $$ BEGIN CREATE DOMAIN positive_int AS integer CHECK (VALUE > 0); EXCEPTION WHEN duplicate_object THEN NULL; END $$",
		],
	),
])

App :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| config
}

Pg : Sql.Db(App, Postgres.Caps({ native_types : {} }))

# snippet end: types

# snippet: table
Person : { id : I64, mood : Mood, age : Try(PositiveInt, [Null]) }

people : Sql.Table(Pg, Person)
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
