# Must compile: a query generic over the database, with no annotation, whose
# subquery reads a generic table handle. The scope of `filter_with` ties the
# handle to the outer query, so a use fixes both (03 R6; 09 F-2.9, F-2.19).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Person : { id : I64, name : Str, team : I64, score : I64 }

Team : { id : I64, title : Str }

people : {} -> Sql.Table(db, Person, Person)
people = |{}| Sql.table("people")

teams : {} -> Sql.Table(db, Team, Team)
teams = |{}| Sql.table("teams")

busy = |min| Sql.from(teams({})).filter_with(|s, t| people({}).rows(s).any(|p| p.team == t.id and p.score > min)).select(|t| { title: t.title }).ready()

on_pg : Sql.Prepared(Pg, out) -> Str
on_pg = |p| text(p)

on_lite : Sql.Prepared(Lite, out) -> Str
on_lite = |p| text(p)

text : Sql.Prepared(db, out) -> Str
text = |p| match p.to_sql() {
	Ok([step]) => step.sql
	_ => "ERROR"
}

expect on_pg(busy(5)) == "SELECT \"t1\".\"title\" AS \"title\" FROM \"teams\" AS \"t1\" WHERE EXISTS (SELECT CAST(1 AS BIGINT) AS \"value\" FROM \"people\" AS \"s1\" WHERE ((\"s1\".\"team\" = \"t1\".\"id\") AND ($1::BIGINT < \"s1\".\"score\")))"
expect on_lite(busy(5)).ends_with("AND (?1 < \"s1\".\"score\")))")

main! = |_args| Ok({})
