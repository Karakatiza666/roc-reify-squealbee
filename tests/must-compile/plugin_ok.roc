# Control for tests/must-not-compile/plugin_conflict.roc: an application
# dialect type with one plugin compiles, and its database type reaches the
# config through the type.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Dialect

vector_a = Dialect.plugin("vector_a", "vector")

App :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| app_config
}

app_config : Sql.Config
app_config = Postgres.config([vector_a])

Pg : Sql.Db(App, Postgres.Caps({ vector : {} }))

users : Sql.Table(Pg, { id : I64 }, { id : I64 })
users = Sql.table("users")

expect Sql.config_of(users).capabilities().contains("vector")

main! = |_args| Ok({})
