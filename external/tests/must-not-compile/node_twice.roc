# Must not compile: a plugin renders one node twice on one dialect (05 §7.6).
# Control: ../must-compile/node_twice.roc.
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
app_config = Postgres.config([{ ..Dialect.plugin("twice", "twice"), nodes: [{ name: "x", dialects: ["postgres"], render: |_, _, _| Ok(Dialect.Pieces.text("1")) }, { name: "x", dialects: ["postgres"], render: |_, _, _| Ok(Dialect.Pieces.text("2")) }] }])

Pg : Sql.Db(App, Postgres.Caps({ twice : {} }))

Item : { id : I64, embedding : Pgvector.Vector }

items : Sql.Table(Pg, Item, Item)
items = Sql.table("items")

expect Sql.config_of(items).capabilities().contains("twice")

main! = |_args| Ok({})
