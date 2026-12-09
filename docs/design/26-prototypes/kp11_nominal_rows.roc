# KP11 (question, imports the package): nominal rows, so that the key names
# its own row: `Post := { id : Key(Post), author : Key(Author), .. }`
# (F-26.20). Each statement of 0.0.4's API, end to end on release 0.0.4.
# The errors of this file are the findings; kp11b keeps the parts that pass.
app [main!] { sql: "../../../src/internal.roc" }

import sql.Sql
import sql.Postgres
import sql.Dialect

Pg : Postgres.Db({})

Key(row) := I64.{
	is_eq : Key(row), Key(row) -> Bool
	is_eq = |Key.(a), Key.(b)| a == b

	of : I64 -> Key(row)
	of = |n| Key.(n)

	value : Key(row) -> I64
	value = |Key.(n)| n

	encoder_for : _
	parser_for : _
}

Author := { id : Key(Author), name : Str }.{
	parser_for : _
	encoder_for : _
}

Post := { id : Key(Post), author : Key(Author), editor : Try(Key(Author), [Null]), title : Str }.{
	parser_for : _
	encoder_for : _
}

authors : Sql.Table(Pg, Author)
authors = Sql.table("authors")

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

## from, filter on a captured key, the whole row.
f1 : Key(Author) -> Sql.Prepared(Pg, List(Post))
f1 = |who| Sql.from(posts).filter(|p| p.author == who).ready()

## join, fields of both.
j1 : {} -> Sql.Prepared(Pg, List({ title : Str, by : Str }))
j1 = |{}|
	Sql.from(posts)
		.join(authors, |p, a| p.author == a.id)
		.select(|(p, a)| { title: p.title, by: a.name })
		.ready()

## join, the whole other row.
j2 : {} -> Sql.Prepared(Pg, List(Author))
j2 = |{}|
	Sql.from(posts)
		.join(authors, |p, a| p.author == a.id)
		.select(|(_, a)| a)
		.ready()

## insert_new (rule B) and the generated key.
i1 : Key(Author) -> Sql.Prepared(Pg, Key(Post))
i1 = |who| Sql.insert_new(posts, { author: who, editor: Err(Null), title: "t" }).returning_one(|p| p.id).ready()

## Sql.Into through a remover.
post_new = posts.without(|{ id: _, ..r }| r)

w1 : Key(Author) -> Sql.Prepared(Pg, Sql.Written)
w1 = |who| post_new.insert({ author: who, editor: Err(Null), title: "t" }).ready()

## update with a record update of the row.
u1 : Key(Post), Str -> Sql.Prepared(Pg, Sql.Written)
u1 = |id, t| Sql.update(posts, |p| p.id == id, |p| { ..p, title: t }).ready()

## rows(s).
r1 : {} -> Sql.Prepared(Pg, List({ name : Str, titles : List(Str) }))
r1 = |{}|
	Sql.from(authors)
		.select_with(|s, a| { name: a.name, titles: posts.rows(s).keep_if(|p| p.author == a.id).map(|p| p.title) })
		.ready()

ddl : Str
ddl = Sql.schema_text(
	[
		authors.define().primary_key(|a| a.id).done(),
		posts.define().primary_key(|p| p.id).references(|p| p.author, authors, |a| a.id, Cascade).done(),
	],
)

reply : List(Dialect.Reply)
reply = [{ rows: [[{ name: "author", cell: Int(1) }, { name: "editor", cell: Null }, { name: "id", cell: Int(10) }, { name: "title", cell: Text("a") }]], affected: 0, tag: "SELECT 1" }]

decoded : Str
decoded = match Sql.read_rows(reply) {
	Ok(rows) => {
		ps : List(Post)
		ps = rows
		Str.join_with(ps.map(|p| "${p.id.value().to_str()} by ${p.author.value().to_str()}"), "; ")
	}
	Err(e) => "decode error: ${Sql.error_text(e)}"
}

text : Sql.Prepared(Pg, out) -> Str
text = |p| match p.to_sql() {
	Ok(steps) => Str.join_with(steps.map(|s| s.sql), "; ")
	Err(Db(e)) => "error: ${Sql.error_text(e)}"
}

main! = |_args| {
	echo!("f1: ${text(f1(Key.of(1)))}\n")
	echo!("j1: ${text(j1({}))}\n")
	echo!("j2: ${text(j2({}))}\n")
	echo!("i1: ${text(i1(Key.of(1)))}\n")
	echo!("w1: ${text(w1(Key.of(1)))}\n")
	echo!("u1: ${text(u1(Key.of(10), "t"))}\n")
	echo!("r1: ${text(r1({}))}\n")
	echo!("ddl: ${ddl}\n")
	echo!("decode: ${decoded}\n")
	Ok({})
}
