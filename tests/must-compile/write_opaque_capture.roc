# Must compile (12 F-5.9, resolved): captured values of the package's column
# types bind through `Code.Binds` (`Bind.Format`): an insert of a captured row
# with a `Sql.Date`, `Sql.Time`, `Sql.Timestamp`, `Sql.Uuid` and `Sql.JsonOf`
# field, a filter on a captured `Sql.Date`, and an update that sets a captured
# `Sql.Uuid`, on both dialects. It was a must-not-compile case until then.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Dated : { id : I64, day : Sql.Date, clock : Sql.Time, at : Sql.Timestamp, key : Sql.Uuid, doc : Sql.JsonOf({ a : I64 }), seen : Try(Sql.Date, [Null]) }

NewDated : { day : Sql.Date, clock : Sql.Time, at : Sql.Timestamp, key : Sql.Uuid, doc : Sql.JsonOf({ a : I64 }), seen : Try(Sql.Date, [Null]) }

dated : Sql.Table(Pg, Dated)
dated = Sql.table("dated")

lite_dated : Sql.Table(Lite, Dated)
lite_dated = Sql.table("dated")

lite_dated_new = lite_dated.without(|{ id: _, ..r }| r)

insert_pg : NewDated -> Sql.Prepared(Pg, Sql.Written)
insert_pg = |n| dated_new.insert(n).ready()

insert_lite : List(NewDated) -> Sql.Prepared(Lite, Sql.Written)
insert_lite = |ns| lite_dated_new.insert_many(ns).ready()

since_pg : Sql.Date -> Sql.Prepared(Pg, List({ id : I64 }))
since_pg = |since| Sql.from(dated).filter(|p| p.day > since).select(|p| { id: p.id }).ready()

since_lite : Sql.Date -> Sql.Prepared(Lite, List({ id : I64 }))
since_lite = |since| Sql.from(lite_dated).filter(|p| p.day > since).select(|p| { id: p.id }).ready()

rekey : I64, Sql.Uuid -> Sql.Prepared(Pg, Sql.Written)
rekey = |id, key| Sql.update(dated, |r| r.id == id, |r| { ..r, key }).ready()

day : Sql.Date
day = Sql.Date.from_days(19782)

expect since_pg(day).to_sql().map_ok(|steps| steps.map(|s| s.sql)) == Ok(["SELECT \"t1\".\"id\" AS \"id\" FROM \"dated\" AS \"t1\" WHERE ($1::DATE < \"t1\".\"day\")"])
expect since_lite(day).params() == Ok([[Text("2024-02-29")]])
expect rekey(3, Sql.Uuid.from_str("0e1a2b3c-4d5e-6f70-8192-a3b4c5d6e7f8") ?? crash "a UUID").params() == Ok([[Text("0e1a2b3c-4d5e-6f70-8192-a3b4c5d6e7f8"), Int(3)]])

main! = |_args| Ok({})

dated_new = dated.without(|{ id: _, ..r }| r)
