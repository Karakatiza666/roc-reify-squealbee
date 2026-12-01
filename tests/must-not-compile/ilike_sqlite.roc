# Must not compile: `Postgres.ilike` in a query of a SQLite database. It
# needs the capability `postgres` of the scope's database type.
# Control: tests/must-compile/ilike_sqlite.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Lite : Sqlite.Db({})

User : { id : I64, name : Str }

users : Sql.Table(Lite, User, User)
users = Sql.table("users")

named : Str -> Sql.Prepared(Lite, List(User))
named = |pattern| Sql.from(users).filter_with(|s, u| Postgres.ilike(s, u.name, pattern)).ready()

main! = |_args| Ok({})
