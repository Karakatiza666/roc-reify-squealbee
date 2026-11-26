# Control of ../must-not-compile/tenancy_absent.roc: the Tenancy plugin in the
# config, with the shape of `notes`.
app [] { ext: "../../src/main.roc", sql: "../../../src/main.roc" }

import sql.Sql
import sql.Postgres
import ext.Tenancy

App :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| app_config
}

app_config : Sql.Config
app_config = Postgres.config_with([Tenancy.plugin("tenant_id")], [Sql.shape(notes)])

Pg : Sql.Db(App, Postgres.Caps({ tenancy : {} }))

Note : { id : I64, tenant_id : I64, body : Str }

notes : Sql.Table(Pg, Note, { body : Str })
notes = Sql.table("notes")

schema : List(Sql.Defined(Pg))
schema = [notes.define().identity(|n| n.id).default(|n| n.tenant_id, 0).done()]

read : {} -> Sql.Prepared(Pg, List(Note))
read = |{}| Sql.from(notes).ready()

main! = |_args| Ok({})
