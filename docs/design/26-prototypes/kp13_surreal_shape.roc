# KP13 (positive, imports the package): SurrealDB's shape on 0.0.4. Rows
# stay aliases and their own `id` stays a plain `I64`; a foreign key is
# `Key(Author)`, the referenced row as the phantom (k14). The join is
# `p.author.is(a)`; a typed key comes from the table, `key_of(authors, n)`
# (a function here: user code cannot add a method to `Sql.Table`).
#   j1: the join through `is`
#   j2: the hole of k14n: a topic's id through the author table's helper
#   i1: insert_new with a captured key; the new row's key typed through
#       `key_of(posts, p.id)` in `returning_one`
app [main!] { sql: "../../../src/internal.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Key(row) := I64.{
	is_eq : Key(row), Key(row) -> Bool
	is_eq = |Key.(a), Key.(b)| a == b

	is : Key({ id : I64, ..r }), { id : I64, ..r } -> Bool
	is = |Key.(k), row| k == row.id

	encoder_for : _
	parser_for : _
}

key_of : Sql.Table(db, { id : I64, ..r }), I64 -> Key({ id : I64, ..r })
key_of = |_, n| Key.(n)

Author : { id : I64, name : Str }
Topic : { id : I64, title : Str }
Post : { id : I64, author : Key(Author), title : Str }

authors : Sql.Table(Pg, Author)
authors = Sql.table("authors")

topics : Sql.Table(Pg, Topic)
topics = Sql.table("topics")

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

j1 : {} -> Sql.Prepared(Pg, List({ title : Str, by : Str }))
j1 = |{}|
	Sql.from(posts)
		.join(authors, |p, a| p.author.is(a))
		.select(|(p, a)| { title: p.title, by: a.name })
		.ready()

j2 : {} -> Sql.Prepared(Pg, List({ title : Str, topic : Str }))
j2 = |{}|
	Sql.from(posts)
		.join(topics, |p, t| p.author == key_of(authors, t.id))
		.select(|(p, t)| { title: p.title, topic: t.title })
		.ready()

i1 : Key(Author) -> Sql.Prepared(Pg, Key(Post))
i1 = |who| Sql.insert_new(posts, { author: who, title: "t" }).returning_one(|p| key_of(posts, p.id)).ready()

text : Sql.Prepared(Pg, out) -> Str
text = |p| match p.to_sql() {
	Ok(steps) => Str.join_with(steps.map(|s| s.sql), "; ")
	Err(Db(e)) => "error: ${Sql.error_text(e)}"
}

main! = |_args| {
	echo!("j1: ${text(j1({}))}\n")
	echo!("j2: ${text(j2({}))}\n")
	echo!("i1: ${text(i1(key_of(authors, 1)))}\n")
	Ok({})
}
