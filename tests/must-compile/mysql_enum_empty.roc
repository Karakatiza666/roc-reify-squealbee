# Control of tests/must-not-compile/mysql_enum_empty.roc: the same type
# with two labels. Its expects (`roc test`) hold the SQL of an enum column
# on MySQL (03 R417): `ENUM(..)` in DDL with no `CHECK`, a captured value
# bound as text with no cast, and `verify!`'s form of the column type.
app [main!] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mysql
import sql.Postgres

Mood :: [Calm, Happy].{
	from_tag : [Calm, Happy] -> Mood
	from_tag = |t| Mood.(t)

	is_eq : Mood, Mood -> Bool
	is_eq = |Mood.(a), Mood.(b)| a == b

	parser_for : _
	encoder_for : _
}

mood : Code.Proxy(Mood)
mood = Code.proxy()

moods_config : Sql.Config
moods_config = Mysql.config([Postgres.native_types([Mysql.enum_type(mood, ["Calm", "Happy"], Code.prim(Mood.is_eq))], [])])

MoodDialect :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| moods_config
}

MyMoods : Sql.Db(MoodDialect, Mysql.Caps({ native_types : {} }))

Feeling : { id : I64, mood : Mood, plain : [Calm, Happy] }

feelings : Sql.Table(MyMoods, Feeling)
feelings = Sql.table("feelings")

feelings_def : Sql.Defined(MyMoods)
feelings_def = feelings.define().identity(|f| f.id).done()

by_mood : Mood -> Sql.Prepared(MyMoods, List(I64))
by_mood = |m| Sql.from(feelings).filter(|f| f.mood == m).select(|f| f.id).ready()

add_feeling : Mood -> Sql.Prepared(MyMoods, Sql.Written)
add_feeling = |m| feelings_new.insert({ mood: m, plain: Happy }).ready()

sqls : Sql.Prepared(MyMoods, out) -> List(Str)
sqls = |p| match p.to_sql() {
	Ok(steps) => steps.map(|s| s.sql)
	Err(Db(e)) => ["ERROR: ${Str.inspect(e)}"]
}

expect sqls(Sql.create([feelings_def])) == ["CREATE TABLE `feelings` (`id` BIGINT AUTO_INCREMENT NOT NULL, `mood` ENUM('Calm','Happy') NOT NULL, `plain` VARCHAR(5) COLLATE utf8mb4_0900_bin NOT NULL CONSTRAINT `feelings_plain_check` CHECK (`plain` IN ('Calm', 'Happy')), PRIMARY KEY (`id`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_bin"]
expect sqls(by_mood(Mood.from_tag(Calm))) == ["SELECT `t1`.`id` AS `value` FROM `feelings` AS `t1` WHERE (`t1`.`mood` = ?)"]
expect sqls(add_feeling(Mood.from_tag(Calm))) == ["INSERT INTO `feelings` (`mood`, `plain`) VALUES (?, ?)"]
expect Sql.schema_text([feelings_def]).contains("\"mood\" ENUM('Calm','Happy') NOT NULL")

main! = |_args| Ok({})

feelings_new = feelings.without(|{ id: _, ..r }| r)
