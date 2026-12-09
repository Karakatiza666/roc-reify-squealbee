# Control of tests/must-not-compile/key_nominal_row_no_parser.roc: `parser_for : _` on the row in place of the mistake.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Author := { id : Sql.Key(Author), name : Str }.{
	parser_for : _
}

authors : Sql.Table(Pg, Author)
authors = Sql.table("authors")

q : {} -> Sql.Prepared(Pg, List(Author))
q = |{}| Sql.from(authors).ready()

main! = |_args| Ok({})
