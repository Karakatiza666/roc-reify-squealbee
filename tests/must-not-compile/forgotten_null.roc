# Must not compile: a `?:` field read in a result without `Sql.null` (05 §10.2).
# The result type says `Try(Str, [Null])`, as with `Sql.null`, but `u.?nick` is
# `Try(Str, [MissingField])`, so the two types do not match.
# Control: tests/must-compile/forgotten_null.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

User : { id : I64, email : Str, bio : Try(Str, [Null]), nick ?: Str }

users : Sql.Table(Pg, User, User)
users = Sql.table("users")

nicks : {} -> Sql.Prepared(Pg, List({ nick : Try(Str, [Null]) }))
nicks = |{}| Sql.from(users).select(|u| { nick: u.?nick }).ready()

main! = |_args| Ok({})
