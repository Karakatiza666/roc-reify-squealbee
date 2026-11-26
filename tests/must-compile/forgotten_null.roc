# Control for tests/must-not-compile/forgotten_null.roc: the same program with the
# mistake taken out compiles.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

User : { id : I64, email : Str, bio : Try(Str, [Null]), nick ?: Str }

users : Sql.Table(Pg, User, User)
users = Sql.table("users")

nicks : {} -> Sql.Prepared(Pg, List({ nick : Try(Str, [Null]) }))
nicks = |{}| Sql.from(users).select(|u| { nick: Sql.null(u.?nick) }).ready()

main! = |_args| Ok({})
