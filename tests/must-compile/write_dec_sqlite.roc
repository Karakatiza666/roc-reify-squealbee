# Control of tests/must-not-compile/write_dec_sqlite.roc: the same program without the mistake.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Person : { id : I64, name : Str, score : I64, team ?: I64 }

NewPerson : { name : Str, score : I64, team ?: I64 }

people : Sql.Table(_, Person, NewPerson)
people = Sql.table("people")

Priced : { id : I64, price : Dec }

NewPriced : { price : Dec }

prices : Sql.Table(_, Priced, NewPriced)
prices = Sql.table("prices")

q : NewPriced -> Sql.Prepared(Pg, Sql.Written)
q = |n| Sql.insert(prices, n).ready()

main! = |_args| Ok({})
