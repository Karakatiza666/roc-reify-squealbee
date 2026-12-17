# Control of tests/must-not-compile/mysql_key_too_long.roc: `varchar(c, 768)`, the longest key column (3072 bytes).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mysql

My : Mysql.Db({})

Page : { id : I64, url : Str }

pages : Sql.Table(My, Page)
pages = Sql.table("pages")

pages_def : Sql.Defined(My)
pages_def = pages.define().identity(|p| p.id).varchar(|p| p.url, 768).unique(|p| p.url).done()

main! = |_args| Ok({})
