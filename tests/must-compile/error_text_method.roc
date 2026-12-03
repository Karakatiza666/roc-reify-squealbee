# Control of tests/must-not-compile/error_text_method.roc (03 R496): the
# text of a `Sql.Error` is the function `Sql.error_text(e)`.
app [] { sql: "../../src/main.roc" }

import sql.Sql

text : Sql.Error -> Str
text = |e| Sql.error_text(e)

expect text(NotFound) == "not found"

main! = |_args| Ok({})
