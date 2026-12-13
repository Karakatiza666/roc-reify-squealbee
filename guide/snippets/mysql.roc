# An inline enum column on MySQL.
# Run: roc test guide/snippets/mysql.roc
app [] {
	roc: "nightly-reify-2026-12-08-2ceefc5",
	sql: "../../src/main.roc",
}

import sql.Sql
import sql.Mysql
import sql.Postgres

## The labels of `ENUM('Calm','Happy')`; opaque, with its own `is_eq` and
## codecs, as for `Postgres.native_type`.
Mood :: [Calm, Happy].{
	from_tag : [Calm, Happy] -> Mood
	from_tag = |t| Mood.(t)

	to_str : Mood -> Str
	to_str = |Mood.(t)| match t {
		Calm => "Calm"
		Happy => "Happy"
	}

	is_eq : Mood, Mood -> Bool
	is_eq = |Mood.(a), Mood.(b)| a == b

	encoder_for : Sql.BindFormat -> (Mood, List(U8) -> Try(List(U8), []))
	encoder_for = |_| |v, out| Sql.bind_text(v.to_str(), out)

	parser_for : encoding -> (state -> Try({ value : Mood, rest : state }, err))
		where [encoding.parse_str : encoding, state -> Try({ value : Str, rest : state }, err), encoding.invalid_value : encoding, state -> err]
	parser_for = |encoding| |state| {
		got = encoding.parse_str(state)?
		match got.value {
			"Calm" => Ok({ value: Mood.(Calm), rest: got.rest })
			"Happy" => Ok({ value: Mood.(Happy), rest: got.rest })
			_ => Err(encoding.invalid_value(state))
		}
	}
}

mood : Code.Proxy(Mood)
mood = Code.proxy()

# snippet: enum
moods_config : Sql.Config
moods_config = Mysql.config([Postgres.native_types([Mysql.enum_type(mood, ["Calm", "Happy"], Code.prim(Mood.is_eq))], [])])

# snippet end: enum
MyMoods :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| moods_config
}

My : Sql.Db(MyMoods, Mysql.Caps({ native_types : {} }))

Feeling : { id : I64, mood : Mood }

feelings : Sql.Table(My, Feeling)
feelings = Sql.table("feelings")

feelings_def : Sql.Defined(My)
feelings_def = feelings.define().identity(|f| f.id).done()

by_mood : Mood -> Sql.Prepared(My, List(I64))
by_mood = |m| Sql.from(feelings).filter(|f| f.mood == m).select(|f| f.id).ready()

expect Sql.create([feelings_def]).to_sql().map_ok(|steps| steps.map(|s| s.sql)) == Ok(["CREATE TABLE `feelings` (`id` BIGINT AUTO_INCREMENT NOT NULL, `mood` ENUM('Calm','Happy') NOT NULL, PRIMARY KEY (`id`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_bin"])
expect by_mood(Mood.from_tag(Calm)).to_sql().map_ok(|steps| steps.map(|s| s.sql)) == Ok(["SELECT `t1`.`id` AS `value` FROM `feelings` AS `t1` WHERE (`t1`.`mood` = ?)"])

main! = |_args| Ok({})
