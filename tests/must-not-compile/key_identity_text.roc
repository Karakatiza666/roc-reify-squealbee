# Must not compile: `identity` on a generated key stored as text: an identity is an `I64` or a `Sql.Key(t)` (26 R515, 27 R535).
# Control: tests/must-compile/key_identity_text.roc (a key stored as an `I64`).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Author := { id : Sql.Key(Author), name : Str }.{
	parser_for : _
}

Topic := { id : Sql.Key(Topic), title : Str }.{
	parser_for : _
}

Post := { id : Sql.Key(Post), author : Sql.Key(Author), title : Str }.{
	parser_for : _
}

authors : Sql.Table(Pg, Author)
authors = Sql.table("authors")

topics : Sql.Table(Pg, Topic)
topics = Sql.table("topics")

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

Country := { code : Sql.GeneratedOf(Country, Str), name : Str }.{
	parser_for : _
}

countries : Sql.Table(Pg, Country)
countries = Sql.table("countries")

countries_def : Sql.Defined(Pg)
countries_def = countries.define().identity(|c| c.code).done()

main! = |_args| Ok({})
