# Control of ../must-not-compile/function_conflict.roc: the copy lowers no function.
app [] { ext: "../../src/main.roc", sql: "../../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Dialect
import ext.Pgvector

App :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| app_config
}

app_config : Sql.Config
app_config = Postgres.config([Pgvector.plugin, { ..Pgvector.plugin, name: "pgvector_copy", capability: "pgvector_copy", types: [], nodes: [], ddl: [], functions: [] }])

Pg : Sql.Db(App, Postgres.Caps({ pgvector : {} }))

Item : { id : I64, embedding : Pgvector.Vector }

items : Sql.Table(Pg, Item, Item)
items = Sql.table("items")

expect Sql.config_of(items).capabilities().contains("pgvector_copy")

main! = |_args| Ok({})
