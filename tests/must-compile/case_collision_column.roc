# Control of tests/must-not-compile/case_collision_column.roc: two columns
# whose names differ by more than case.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

User : { id : I64, userName : Str, login : Str }

users : Sql.Table(Pg, User, { userName : Str, login : Str })
users = Sql.table("users")

snapshot : Str
snapshot = Sql.schema_text([users.define().identity(|u| u.id).done()])

main! = |_args| Ok({})

expect snapshot != ""
