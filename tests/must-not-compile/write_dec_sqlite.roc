# Must not compile: an insert of a row with a `Dec` field on SQLite (03 R5).
# Control: tests/must-compile/write_dec_sqlite.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Person : { id : I64, name : Str, score : I64, team ?: I64 }

people : Sql.Table(_, Person)
people = Sql.table("people")

Priced : { id : I64, price : Dec }

NewPriced : { price : Dec }

prices : Sql.Table(_, Priced)
prices = Sql.table("prices")

q : NewPriced -> Sql.Prepared(Lite, Sql.Written)
q = |n| prices_new.insert(n).ready()

main! = |_args| Ok({})

prices_new = prices.without(|{ id: _, ..r }| r)
