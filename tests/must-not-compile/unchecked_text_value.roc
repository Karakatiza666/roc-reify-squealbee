# Must not compile: a `Str` written as a value of an unchecked statement.
# Each `${..}` of `Sql.Unchecked.query("..")` is a `Dialect.Param`, so text
# cannot be pasted into the statement; the value says how it binds
# (`Text(name)`). Control: tests/must-compile/unchecked_text_value.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Sqlite

Lite : Sqlite.Db({})

named : Str -> Sql.Prepared(Lite, List({ id : I64 }))
named = |name| Sql.Unchecked.query("SELECT id FROM people WHERE name = ${name}")

main! = |_args| Ok({})
