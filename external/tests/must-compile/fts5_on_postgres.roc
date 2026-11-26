# Control of ../must-not-compile/fts5_on_postgres.roc: the same on SQLite.
app [] { ext: "../../src/main.roc", sql: "../../../src/main.roc" }

import sql.Sql
import sql.Sqlite
import ext.Fts5

App :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| app_config
}

app_config : Sql.Config
app_config = Sqlite.config([Fts5.plugin([])])

Db : Sql.Db(App, Sqlite.Caps({ fts5 : {} }))

Doc : { title : Str, body : Str }

docs : Sql.Table(Db, Doc, Doc)
docs = Sql.table("docs")

found : Str -> Sql.Prepared(Db, List({ title : Str }))
found = |q| Sql.from(docs).filter_with(|s, d| Fts5.matches(s, d, q)).select(|d| { title: d.title }).ready()

main! = |_args| Ok({})
