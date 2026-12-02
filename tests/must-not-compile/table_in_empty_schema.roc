# Must not compile: `Sql.table_in` with an empty schema. A table of the
# session's `search_path` is `Sql.table` (03 R304).
# Control: tests/must-compile/table_in_empty_schema.roc (the schema `app`).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

User : { id : I64, name : Str }

users : Sql.Table(Pg, User, { name : Str })
users = Sql.table_in("", "users")

snapshot : Str
snapshot = Sql.schema_text([users.define().identity(|u| u.id).done()])

main! = |_args| Ok({})
