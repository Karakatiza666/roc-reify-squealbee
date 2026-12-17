# Must not compile: a primary key over a `varchar(c, 451)` on SQL Server (K8): 451 characters are
# 902 bytes, and a primary key holds 900.
# Control: tests/must-compile/mssql_key_too_long.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mssql

Ms : Mssql.Db({})

Page : { url : Str, hits : I64 }

pages : Sql.Table(Ms, Page)
pages = Sql.table("pages")

pages_def : Sql.Defined(Ms)
pages_def = pages.define().primary_key(|p| p.url).varchar(|p| p.url, 451).done()

main! = |_args| Ok({})
