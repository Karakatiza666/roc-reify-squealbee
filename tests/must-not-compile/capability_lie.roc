# Must not compile: the database type names the capability `tenancy`, but the
# config has no plugin of that name, so a transform the application expects
# would not run (05 §4.1, 03 R67). The check runs in `define()` while the
# compiler evaluates the schema list, a top-level constant.
# Control: tests/must-compile/capability_kept.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

App :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| app_config
}

app_config : Sql.Config
app_config = Postgres.config([])

Pg : Sql.Db(App, Postgres.Caps({ tenancy : {} }))

users : Sql.Table(Pg, { id : I64, name : Str }, { name : Str })
users = Sql.table("users")

schema : List(Sql.Defined(Pg))
schema = [users.define().identity(|u| u.id).done()]

expect Sql.schema_text(schema) != ""

main! = |_args| Ok({})
