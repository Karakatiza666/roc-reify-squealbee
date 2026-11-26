# Must not compile: a misspelled column (05 §10.2, the first row). The type checker reports it at the line.
# Control: tests/must-compile/misspelled_column.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

User : { id : I64, email : Str, bio : Try(Str, [Null]), nick ?: Str }

users : Sql.Table(Pg, User, User)
users = Sql.table("users")

emails : {} -> Sql.Prepared(Pg, List(Str))
emails = |{}| Sql.from(users).select(|u| u.emial).ready()

main! = |_args| Ok({})
