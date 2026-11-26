# Control of tests/must-not-compile/case_collision.roc: two tables whose names
# differ by more than case.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

User : { id : I64, name : Str }

users : Sql.Table(Pg, User, { name : Str })
users = Sql.table("users")

members : Sql.Table(Pg, User, { name : Str })
members = Sql.table("members")

snapshot : Str
snapshot = Sql.schema_text([users.define().identity(|u| u.id).done(), members.define().identity(|u| u.id).done()])

expect snapshot != ""

main! = |_args| Ok({})
