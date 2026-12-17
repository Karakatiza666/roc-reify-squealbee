# Must not compile: FTS5's functions need `sqlite` in the database type, and
# the plugin names SQLite as its dialect, so the PostgreSQL config is a
# conflict too (27 R543).
# Control: ../must-compile/fts5_on_postgres.roc.
app [] { ext: "../../src/main.roc", sql: "../../../src/main.roc" }

import sql.Sql
import sql.Postgres
import ext.Fts5

App :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| app_config
}

app_config : Sql.Config
app_config = Postgres.config([Fts5.plugin([])])

Db : Sql.Db(App, Postgres.Caps({ fts5 : {} }))

Doc : { title : Str, body : Str }

docs : Sql.Table(Db, Doc)
docs = Sql.table("docs")

found : Str -> Sql.Prepared(Db, List({ title : Str }))
found = |q| Sql.from(docs).filter_with(|s, d| Fts5.matches(s, d, q)).select(|d| { title: d.title }).ready()

main! = |_args| Ok({})
