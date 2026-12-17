# Must not compile: a `unique` key over a `varchar(c, 1000)` on MySQL (K8): 1000 characters are
# 4000 bytes, and an InnoDB key holds 3072.
# Control: tests/must-compile/mysql_key_too_long.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mysql

My : Mysql.Db({})

Page : { id : I64, url : Str }

pages : Sql.Table(My, Page)
pages = Sql.table("pages")

pages_def : Sql.Defined(My)
pages_def = pages.define().identity(|p| p.id).varchar(|p| p.url, 1000).unique(|p| p.url).done()

main! = |_args| Ok({})
