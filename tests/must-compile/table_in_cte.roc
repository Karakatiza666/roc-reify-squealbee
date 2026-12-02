# Control of tests/must-not-compile/table_in_cte.roc: the CTE named by
# `Sql.table`, over a table of a schema (03 R304).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

User : { id : I64, name : Str }

users : Sql.Table(Pg, User, { name : Str })
users = Sql.table_in("app", "users")

big : Sql.Table(Pg, User, User)
big = Sql.table("big")

bigs : Sql.Prepared(Pg, List(Str))
bigs = Sql.with_cte(big, Sql.from(users).filter(|u| u.id > 10).select(|u| u)).then_from(big).select(|b| b.name).ready()

expect (bigs.to_sql() ?? []).map(|s| s.sql.contains("FROM \"app\".\"users\" AS") and s.sql.contains("FROM \"big\" AS")) == [Bool.True]

main! = |_args| Ok({})
