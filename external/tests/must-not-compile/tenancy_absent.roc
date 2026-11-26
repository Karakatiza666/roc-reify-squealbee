# Must not compile: the database type names `tenancy`, but the config has no
# Tenancy plugin, so every read would show every tenant's rows (05 §4.1,
# 03 R67). The schema list, a top-level constant, stops the build.
# Control: ../must-compile/tenancy_present.roc.
app [] { ext: "../../src/main.roc", sql: "../../../src/main.roc" }

import sql.Sql
import sql.Postgres

App :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| app_config
}

app_config : Sql.Config
app_config = Postgres.config([])

Pg : Sql.Db(App, Postgres.Caps({ tenancy : {} }))

Note : { id : I64, tenant_id : I64, body : Str }

notes : Sql.Table(Pg, Note, { body : Str })
notes = Sql.table("notes")

schema : List(Sql.Defined(Pg))
schema = [notes.define().identity(|n| n.id).default(|n| n.tenant_id, 0).done()]

read : {} -> Sql.Prepared(Pg, List(Note))
read = |{}| Sql.from(notes).ready()

main! = |_args| Ok({})
