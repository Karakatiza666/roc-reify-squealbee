# Must not compile: two columns of one table whose names differ only in the
# case of their letters (03 R126): one name on MySQL, SQL Server and DuckDB.
# The check runs in `define()..done()`.
# Control: tests/must-compile/case_collision_column.roc (two different names).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

User : { id : I64, userName : Str, username : Str }

users : Sql.Table(Pg, User, { userName : Str, username : Str })
users = Sql.table("users")

snapshot : Str
snapshot = Sql.schema_text([users.define().identity(|u| u.id).done()])

main! = |_args| Ok({})
