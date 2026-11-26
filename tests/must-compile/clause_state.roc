# Control for tests/must-not-compile/clause_state.roc: the same program with the
# mistake taken out compiles.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

User : { id : I64, email : Str, bio : Try(Str, [Null]), nick ?: Str }

users : Sql.Table(Pg, User, User)
users = Sql.table("users")

emails : {} -> Sql.Prepared(Pg, List({ email : Str, n : U64 }))
emails = |{}| Sql.from(users).filter(|u| u.id > 0).group_by(|u| u.email).aggregate(|email, rows| { email: email, n: rows.len() }).ready()

main! = |_args| Ok({})
