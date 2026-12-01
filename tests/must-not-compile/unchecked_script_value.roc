# Must not compile: a value inside the literal of a script. A script is sent
# as it is, with no values (03 R289), so `Sql.Unchecked.Script` has no
# `from_interpolation`. Control: tests/must-compile/unchecked_script_value.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

seed : Sql.Prepared(Pg, {})
seed = Sql.Unchecked.script("INSERT INTO tags VALUES (${Int(1)}); INSERT INTO tags VALUES (2)")

main! = |_args| Ok({})
