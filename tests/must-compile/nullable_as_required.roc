# Control for tests/must-not-compile/nullable_as_required.roc: the same program with the
# mistake taken out compiles.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

User : { id : I64, email : Str, bio : Try(Str, [Null]), nick ?: Str }

users : Sql.Table(Pg, User, User)
users = Sql.table("users")

bios : {} -> Sql.Prepared(Pg, List(Try(Str, [Null])))
bios = |{}| Sql.from(users).select(|u| u.bio).ready()

main! = |_args| Ok({})
