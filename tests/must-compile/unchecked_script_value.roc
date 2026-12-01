# Control for tests/must-not-compile/unchecked_script_value.roc: the values
# are written in the script's text, or the statements go through
# `Sql.Unchecked.execute`, whose values bind.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

seed : Sql.Prepared(Pg, {})
seed = Sql.Unchecked.script("INSERT INTO tags VALUES (1); INSERT INTO tags VALUES (2)")

seed_from : Str -> Sql.Prepared(Pg, {})
seed_from = |text| Sql.Unchecked.script(Sql.Unchecked.Script.from_text(text))

one : I64 -> Sql.Prepared(Pg, Sql.Written)
one = |n| Sql.Unchecked.execute("INSERT INTO tags VALUES (${Int(n)})")

main! = |_args| Ok({})
