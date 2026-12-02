# Must not compile: a table of a schema on SQLite. `Sql.table_in` needs the
# capability `schemas`, which only PostgreSQL has (03 R304).
# Control: tests/must-compile/table_in_sqlite.roc (the same table on PostgreSQL).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

User : { id : I64, name : Str }

users : Sql.Table(Lite, User, { name : Str })
users = Sql.table_in("app", "users")

names : Sql.Prepared(Lite, List(Str))
names = Sql.from(users).select(|u| u.name).ready()

main! = |_args| Ok({})
