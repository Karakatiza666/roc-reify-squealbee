# Control for tests/must-not-compile/unchecked_str_statement.roc: text that
# the program builds goes through `Sql.Unchecked.pieces`, as a `Text` piece.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Sqlite

Lite : Sqlite.Db({})

counted : Str -> Sql.Prepared(Lite, Sql.Written)
counted = |text| Sql.Unchecked.execute(Sql.Unchecked.pieces([Text(text)]))

main! = |_args| Ok({})
