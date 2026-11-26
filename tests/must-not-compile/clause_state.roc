# Must not compile: a clause in the wrong state (05 §10.2): `filter` on a
# grouped query, which has only `aggregate`. The type checker reports a
# missing method, with no hint about the states.
# Control: tests/must-compile/clause_state.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

User : { id : I64, email : Str, bio : Try(Str, [Null]), nick ?: Str }

users : Sql.Table(Pg, User, User)
users = Sql.table("users")

emails : {} -> Sql.Prepared(Pg, List({ email : Str, n : U64 }))
emails = |{}| Sql.from(users).group_by(|u| u.email).filter(|u| u.id > 0).aggregate(|email, rows| { email: email, n: rows.len() }).ready()

main! = |_args| Ok({})
