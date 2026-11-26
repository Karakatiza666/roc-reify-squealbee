# Must not compile: a plugin may not change how the package translates one
# of its own functions (05 §7.6); a dialect's `Spec` is the place for that.
# Control: ../must-compile/core_override.roc.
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
app_config = Postgres.config([{ ..Dialect.plugin("negate", "negate"), functions: [{ prim: Code.prim(Bool.not), name: "Bool.not", lower: |_| Ok(Literal(Bool(Bool.True))) }] }])

Pg : Sql.Db(App, Postgres.Caps({ negate : {} }))

Item : { id : I64, embedding : Pgvector.Vector }

items : Sql.Table(Pg, Item, Item)
items = Sql.table("items")

expect Sql.config_of(items).capabilities().contains("negate")

main! = |_args| Ok({})
