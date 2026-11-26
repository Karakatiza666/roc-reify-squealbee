# Must not compile: a database type whose dialect is not a dialect type.
# `Sql.config_of`, as every builder of Phase 2 will, requires
# `d.sql_config : {} -> Sql.Config` of the dialect `d` (05 §4.1).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

NotADialect :: {}

Broken : Sql.Db(NotADialect, Postgres.Caps({}))

users : Sql.Table(Broken, { id : I64 }, { id : I64 })
users = Sql.table("users")

expect Sql.config_of(users).capabilities() == []

main! = |_args| Ok({})
