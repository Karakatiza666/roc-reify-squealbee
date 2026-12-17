# Control of tests/must-not-compile/mssql_key_too_long.roc: `varchar(c, 450)`, the longest primary key column (900 bytes).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mssql

Ms : Mssql.Db({})

Page : { url : Str, hits : I64 }

pages : Sql.Table(Ms, Page)
pages = Sql.table("pages")

pages_def : Sql.Defined(Ms)
pages_def = pages.define().primary_key(|p| p.url).varchar(|p| p.url, 450).done()

main! = |_args| Ok({})
