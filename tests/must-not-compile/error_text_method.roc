# Must not compile (03 R496): `e.to_str()` on a `Sql.Error`. `Sql.Error` is a
# plain tag union (R495), and a method never reaches a structural type (24
# S2), so the text of an error is the function `Sql.error_text(e)`. The
# report spells out the union and does not name `Sql.error_text` (24 M5);
# docs/guide/errors.md quotes it.
# Control: tests/must-compile/error_text_method.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql

text : Sql.Error -> Str
text = |e| e.to_str()

expect text(NotFound) == "not found"

main! = |_args| Ok({})
