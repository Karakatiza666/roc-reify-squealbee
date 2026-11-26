# Must not compile: two tables whose names differ only in the case of their
# letters (03 R126). MySQL, SQL Server and DuckDB read them as one name, so
# every dialect refuses them (schema list check).
# Control: tests/must-compile/case_collision.roc (two different names).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

User : { id : I64, name : Str }

users : Sql.Table(Pg, User, { name : Str })
users = Sql.table("users")

shouting : Sql.Table(Pg, User, { name : Str })
shouting = Sql.table("Users")

snapshot : Str
snapshot = Sql.schema_text([users.define().identity(|u| u.id).done(), shouting.define().identity(|u| u.id).done()])

main! = |_args| Ok({})
