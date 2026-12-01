# Must not compile: a `Str` given as the whole text of an unchecked
# statement. Only a string literal, or `Sql.Unchecked.pieces`, makes a
# `Sql.Unchecked.Raw`, so text that the program builds is never sent by
# accident. Control: tests/must-compile/unchecked_str_statement.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Sqlite

Lite : Sqlite.Db({})

counted : Str -> Sql.Prepared(Lite, Sql.Written)
counted = |text| Sql.Unchecked.execute(text)

main! = |_args| Ok({})
