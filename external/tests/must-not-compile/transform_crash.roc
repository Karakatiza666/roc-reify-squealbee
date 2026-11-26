# Must not compile: a transform runs while the compiler runs `ready()`, so its
# crash stops the build with its message (05 §7.4).
# Control: ../must-compile/transform_crash.roc.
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
app_config = Postgres.config([{ ..Dialect.plugin("broken", "broken"), transforms: [|_, s| if (Bool.True) crash "the broken transform ran" else s] }])

Pg : Sql.Db(App, Postgres.Caps({ broken : {} }))

Item : { id : I64, embedding : Pgvector.Vector }

items : Sql.Table(Pg, Item, Item)
items = Sql.table("items")

all_ids : Sql.Prepared(Pg, List({ id : I64 }))
all_ids = Sql.from(items).select(|i| { id: i.id }).ready()

main! = |_args| Ok({})
