# Control of tests/must-not-compile/ilike_sqlite.roc: on SQLite, a
# case-insensitive match of ASCII letters is `with_ascii_lowercased`.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Sqlite

Lite : Sqlite.Db({})

User : { id : I64, name : Str }

users : Sql.Table(Lite, User, User)
users = Sql.table("users")

named : Str -> Sql.Prepared(Lite, List(User))
named = |part| Sql.from(users).filter(|u| u.name.with_ascii_lowercased().contains(part.with_ascii_lowercased())).ready()

main! = |_args| Ok({})
