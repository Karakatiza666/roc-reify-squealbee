# Control of ../must-not-compile/core_override.roc: a function the package does
# not translate may be lowered by a plugin.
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
app_config = Postgres.config([{ ..Dialect.plugin("negate", "negate"), functions: [{ prim: Code.prim(I64.to_str), name: "I64.to_str", lower: |_| Ok(Literal(Bool(Bool.True))) }] }])

Pg : Sql.Db(App, Postgres.Caps({ negate : {} }))

Item : { id : I64, embedding : Pgvector.Vector }

items : Sql.Table(Pg, Item, Item)
items = Sql.table("items")

expect Sql.config_of(items).capabilities().contains("negate")

main! = |_args| Ok({})
