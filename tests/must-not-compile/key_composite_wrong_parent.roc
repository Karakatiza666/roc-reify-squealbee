# Must not compile: a composite foreign key whose first column is a key of another parent than the table it references (26 §10.1, R519).
# Control: tests/must-compile/key_composite_wrong_parent.roc (the columns of the right parent).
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

Order := { id : Sql.Key(Order), note : Str }.{
	parser_for : _
}

Shipment := { order : Sql.Key(Order), line : I64, qty : I64 }.{
	parser_for : _
}

Line := { order : Sql.Key(Order), line : I64, sku : Str }.{
	parser_for : _
}

Return := { order : Sql.Key(Order), line : I64, why : Str }.{
	parser_for : _
}

Refund := { order : Sql.Key(Author), line : I64, amount : I64 }.{
	parser_for : _
}

lines : Sql.Table(Pg, Line)
lines = Sql.table("lines")

refunds : Sql.Table(Pg, Refund)
refunds = Sql.table("refunds")

refunds_def : Sql.Defined(Pg)
refunds_def = refunds.define().primary_key(|r| (r.order, r.line)).references(|r| (r.order, r.line), lines, |l| (l.order, l.line), Cascade).done()

main! = |_args| Ok({})
