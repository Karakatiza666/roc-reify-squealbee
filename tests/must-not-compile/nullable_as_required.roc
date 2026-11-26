# Must not compile: a nullable column read as a required one: the result type disagrees with the annotation (05 §10.2).
# Control: tests/must-compile/nullable_as_required.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

User : { id : I64, email : Str, bio : Try(Str, [Null]), nick ?: Str }

users : Sql.Table(Pg, User, User)
users = Sql.table("users")

bios : {} -> Sql.Prepared(Pg, List(Str))
bios = |{}| Sql.from(users).select(|u| u.bio).ready()

main! = |_args| Ok({})
