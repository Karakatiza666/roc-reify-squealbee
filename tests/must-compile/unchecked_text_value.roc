# Control for tests/must-not-compile/unchecked_text_value.roc: the value
# says how it binds.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Sqlite

Lite : Sqlite.Db({})

named : Str -> Sql.Prepared(Lite, List({ id : I64 }))
named = |name| Sql.Unchecked.query("SELECT id FROM people WHERE name = ${Text(name)}")

main! = |_args| Ok({})
