# Must compile (03 R15): a helper generic over the row type names the
# row-decoding interface as `Sql.Readable`, without the internal `Decode`
# module. Its expects use the helper at two row types and two dialects.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Person : { id : I64, name : Str, team ?: I64 }

Team : { id : I64, title : Str }

## Every row of a table, for any table of any database.
everything : Sql.Table(Sql.Db(d, c), row, new) -> Sql.Prepared(Sql.Db(d, c), List(row)) where [d.Sql.Dialect, row.Sql.Readable]
everything = |tbl| Sql.from(tbl).ready()

## The rows a write returns, for any row type: a helper over `Sql.read_rows`.
returned : List(_) -> Try(List(row), Sql.Error) where [row.Sql.Readable]
returned = |replies| Sql.read_rows(replies)

people : Sql.Table(Pg, Person, Person)
people = Sql.table("people")

teams : Sql.Table(Lite, Team, Team)
teams = Sql.table("teams")

expect everything(people).to_sql().map_ok(|steps| steps.map(|s| s.sql)) == Ok(["SELECT \"t1\".\"id\" AS \"id\", \"t1\".\"name\" AS \"name\", \"t1\".\"team\" AS \"team\" FROM \"people\" AS \"t1\""])

expect everything(teams).to_sql().map_ok(|steps| steps.map(|s| s.sql)) == Ok(["SELECT \"t1\".\"id\" AS \"id\", \"t1\".\"title\" AS \"title\" FROM \"teams\" AS \"t1\""])

expect {
	rows : Try(List(Team), Sql.Error)
	rows = returned([{ rows: [[{ name: "id", cell: Int(1) }, { name: "title", cell: Text("red") }]], affected: 0, tag: "" }])
	rows == Ok([{ id: 1, title: "red" }])
}

main! = |_args| Ok({})
