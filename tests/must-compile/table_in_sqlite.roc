# Control of tests/must-not-compile/table_in_sqlite.roc: the same table on
# PostgreSQL, which has the capability `schemas` (03 R304).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

User : { id : I64, name : Str }

users : Sql.Table(Pg, User, { name : Str })
users = Sql.table_in("app", "users")

names : Sql.Prepared(Pg, List(Str))
names = Sql.from(users).select(|u| u.name).ready()

main! = |_args| Ok({})
