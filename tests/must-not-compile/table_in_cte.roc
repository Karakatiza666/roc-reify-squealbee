# Must not compile: a CTE named by a handle of `Sql.table_in`. A CTE has no
# schema, and the handle would read the schema's table (03 R304).
# Control: tests/must-compile/table_in_cte.roc (the CTE named by `Sql.table`).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

User : { id : I64, name : Str }

users : Sql.Table(Pg, User, { name : Str })
users = Sql.table_in("app", "users")

big : Sql.Table(Pg, User, User)
big = Sql.table_in("app", "big")

bigs : Sql.Prepared(Pg, List(Str))
bigs = Sql.with_cte(big, Sql.from(users).filter(|u| u.id > 10).select(|u| u)).then_from(big).select(|b| b.name).ready()

main! = |_args| Ok({})
