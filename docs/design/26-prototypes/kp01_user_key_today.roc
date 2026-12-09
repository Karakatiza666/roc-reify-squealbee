# KP01 (positive, imports the package; heavy job): a typed key written in
# user code, on release 0.0.4 with no change to the package. `Key(t, k)` is a
# nominal over the storage type `k`, with a phantom marker `t` per table
# (k13b: a tag marker leaks, a nominal one holds). Its `is_eq` is written by
# hand (k03: the derived one refuses a type-variable backing), so in a lambda
# `==` arrives as a call of a user function, which the translator inlines.
# Prints the PostgreSQL text of each statement, or its error.
app [main!] { sql: "../../../src/internal.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Key(t, k) := k.{
	is_eq : Key(t, k), Key(t, k) -> Bool where [k.is_eq : k, k -> Bool]
	is_eq = |Key.(a), Key.(b)| a == b

	of : k -> Key(t, k)
	of = |v| Key.(v)

	value : Key(t, k) -> k
	value = |Key.(v)| v

	encoder_for : _
	parser_for : _
}

Users := []
Posts := []

User : { id : Key(Users, I64), name : Str }
Post : { id : Key(Posts, I64), author : Key(Users, I64), editor : Try(Key(Users, I64), [Null]), title : Str }

users : Sql.Table(Pg, User)
users = Sql.table("users")

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

## A join on the foreign key.
q_join : {} -> Sql.Prepared(Pg, List({ title : Str, by : Str }))
q_join = |{}|
	Sql.from(posts)
		.join(users, |p, u| p.author == u.id)
		.select(|(p, u)| { title: p.title, by: u.name })
		.ready()

## A captured key, bound as a parameter.
q_capture : Key(Users, I64) -> Sql.Prepared(Pg, List(Post))
q_capture = |who| Sql.from(posts).filter(|p| p.author == who).ready()

## A key made in the lambda from a literal.
q_literal : {} -> Sql.Prepared(Pg, List(Post))
q_literal = |{}| Sql.from(posts).filter(|p| p.author == Key.of(1)).ready()

## A nullable foreign key against a key.
q_nullable : {} -> Sql.Prepared(Pg, List({ title : Str, by : Str }))
q_nullable = |{}|
	Sql.from(posts)
		.join(users, |p, u| p.editor == Ok(u.id))
		.select(|(p, u)| { title: p.title, by: u.name })
		.ready()

## The group key is a typed key.
q_group : {} -> Sql.Prepared(Pg, List({ author : Key(Users, I64), n : U64 }))
q_group = |{}|
	Sql.from(posts)
		.group_by(|p| p.author)
		.aggregate(|k, rows| { author: k, n: rows.len() })
		.ready()

## A related list through `rows(s)`.
q_rows : {} -> Sql.Prepared(Pg, List({ name : Str, titles : List(Str) }))
q_rows = |{}|
	Sql.from(users)
		.select_with(|s, u| { name: u.name, titles: posts.rows(s).keep_if(|p| p.author == u.id).map(|p| p.title) })
		.ready()

## An insert with a captured key, and the generated key back.
q_insert : Key(Users, I64) -> Sql.Prepared(Pg, Key(Posts, I64))
q_insert = |who| Sql.insert_new(posts, { author: who, editor: Err(Null), title: "t" }).returning_one(|p| p.id).ready()

text : Sql.Prepared(Pg, out) -> Str
text = |p| match p.to_sql() {
	Ok(steps) => Str.join_with(steps.map(|s| s.sql), "; ")
	Err(Db(e)) => "error: ${Sql.error_text(e)}"
}

main! = |_args| {
	echo!("join: ${text(q_join({}))}\n")
	echo!("capture: ${text(q_capture(Key.of(3)))}\n")
	echo!("literal: ${text(q_literal({}))}\n")
	echo!("nullable: ${text(q_nullable({}))}\n")
	echo!("group: ${text(q_group({}))}\n")
	echo!("rows: ${text(q_rows({}))}\n")
	echo!("insert: ${text(q_insert(Key.of(3)))}\n")
	Ok({})
}
