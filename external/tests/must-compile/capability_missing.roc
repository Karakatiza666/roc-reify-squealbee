# Control of ../must-not-compile/capability_missing.roc and plugin_absent.roc.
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
app_config = Postgres.config([Pgvector.plugin])

Pg : Sql.Db(App, Postgres.Caps({ pgvector : {} }))

Item : { id : I64, embedding : Pgvector.Vector }

items : Sql.Table(Pg, Item, Item)
items = Sql.table("items")

near : Pgvector.Vector -> Sql.Prepared(Pg, List({ id : I64 }))
near = |probe| Sql.from(items).filter_with(|s, i| Pgvector.cosine_distance(s, i.embedding, probe) < 0.5).select(|i| { id: i.id }).ready()

main! = |_args| Ok({})
