# Control for tests/must-not-compile/missing_shape.roc: the same program with
# the shape of `posts` in the config compiles.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Dialect

## A plugin with one transform, which leaves each statement as it is.
audit : Dialect.Plugin
audit = { ..Dialect.plugin("audit", "audit"), transforms: [|_context, stmt| stmt] }

App :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| app_config
}

app_config : Sql.Config
app_config = Postgres.config_with([audit], [Sql.shape(users), Sql.shape(posts)])

Pg : Sql.Db(App, Postgres.Caps({ audit : {} }))

users : Sql.Table(Pg, { id : I64, name : Str }, { name : Str })
users = Sql.table("users")

posts : Sql.Table(Pg, { id : I64, title : Str }, { title : Str })
posts = Sql.table("posts")

schema : List(Sql.Defined(Pg))
schema = [users.define().identity(|u| u.id).done(), posts.define().identity(|p| p.id).done()]

expect Sql.schema_text(schema) != ""

main! = |_args| Ok({})
