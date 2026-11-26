# Must not compile: a `?:` field read in a result without `Sql.null` (05 §10.2):
# `u.?nick` is `Try(Str, [MissingField])`, which no row decodes.
# Control: tests/must-compile/forgotten_null.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

User : { id : I64, email : Str, bio : Try(Str, [Null]), nick ?: Str }

users : Sql.Table(Pg, User, User)
users = Sql.table("users")

nicks : {} -> Sql.Prepared(Pg, List({ nick : Try(Str, [MissingField]) }))
nicks = |{}| Sql.from(users).select(|u| { nick: u.?nick }).ready()

main! = |_args| Ok({})
