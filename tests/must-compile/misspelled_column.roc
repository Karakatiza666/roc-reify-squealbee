# Control for tests/must-not-compile/misspelled_column.roc: the same program with the
# mistake taken out compiles.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

User : { id : I64, email : Str, bio : Try(Str, [Null]), nick ?: Str }

users : Sql.Table(Pg, User, User)
users = Sql.table("users")

emails : {} -> Sql.Prepared(Pg, List(Str))
emails = |{}| Sql.from(users).select(|u| u.email).ready()

main! = |_args| Ok({})
