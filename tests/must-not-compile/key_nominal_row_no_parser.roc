# Must not compile: a read of a nominal row that has no `parser_for` (26 F-26.28, R522).
# Control: tests/must-compile/key_nominal_row_no_parser.roc (`parser_for : _` on the row).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Author := { id : Sql.Key(Author), name : Str }

authors : Sql.Table(Pg, Author)
authors = Sql.table("authors")

q : {} -> Sql.Prepared(Pg, List(Author))
q = |{}| Sql.from(authors).ready()

main! = |_args| Ok({})
