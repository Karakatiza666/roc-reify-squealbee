# Control for tests/must-not-compile/capability_lie.roc: the same program with
# the plugin `tenancy` in the config compiles.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Dialect

App :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| app_config
}

app_config : Sql.Config
app_config = Postgres.config([Dialect.plugin("tenancy", "tenancy")])

Pg : Sql.Db(App, Postgres.Caps({ tenancy : {} }))

users : Sql.Table(Pg, { id : I64, name : Str }, { name : Str })
users = Sql.table("users")

schema : List(Sql.Defined(Pg))
schema = [users.define().identity(|u| u.id).done()]

expect Sql.schema_text(schema) != ""

main! = |_args| Ok({})
