# Must not compile: two plugins declare the same capability. The dialect
# type's config is a top-level constant, so the conflict check runs while
# the compiler evaluates it, and its crash stops the build (05 §7.6, D12).
# Control: tests/must-compile/plugin_ok.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Dialect

vector_a = Dialect.plugin("vector_a", "vector")

vector_b = Dialect.plugin("vector_b", "vector")

App :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| app_config
}

app_config : Sql.Config
app_config = Postgres.config([vector_a, vector_b])

Pg : Sql.Db(App, Postgres.Caps({ vector : {} }))

users : Sql.Table(Pg, { id : I64 }, { id : I64 })
users = Sql.table("users")

expect Sql.config_of(users).capabilities().contains("vector")

main! = |_args| Ok({})
