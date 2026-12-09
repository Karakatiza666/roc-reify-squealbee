# KP02 (positive, imports the package; heavy job): the user-land key of kp01
# in the schema and at the edges of a statement, on release 0.0.4.
#   ddl:      `primary_key` and today's `references` on key columns, and
#             the DDL that `schema_text` writes for them
#   typed:    a typed `references` written as a wrapper of today's one
#   decode:   rows with keys decoded from replies (no server: `read_rows`)
#   order:    `>` on a key (keyset pages), written by hand on `Key`
#   upsert:   `on_conflict` on the key
#   nested:   a nested list of keys (`rows(s).map(|p| p.id)`)
#   children: `Sql.group_children` keyed by a key (`to_hash`)
#   update:   a patch that keeps the key, and a delete by a captured key
app [main!] { sql: "../../../src/internal.roc" }

import sql.Sql
import sql.Postgres
import sql.Dialect

Pg : Postgres.Db({})

Key(t, k) := k.{
	is_eq : Key(t, k), Key(t, k) -> Bool where [k.is_eq : k, k -> Bool]
	is_eq = |Key.(a), Key.(b)| a == b

	is_gt : Key(t, k), Key(t, k) -> Bool where [k.is_gt : k, k -> Bool]
	is_gt = |Key.(a), Key.(b)| a > b

	to_hash : Key(t, k), Hasher -> Hasher where [k.to_hash : k, Hasher -> Hasher]
	to_hash = |Key.(a), h| a.to_hash(h)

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

## A typed `references` as a wrapper of 0.0.4's: both sides must be the same
## `Key(t, k)`, and the target's key is its field `id`.
references_id : Sql.Def(db, row), Code(row -> Key(t, k)), Sql.Table(db, { id : Key(t, k), ..other }), [NoAction, Restrict, Cascade, SetNull, SetDefault] -> Sql.Def(db, row)
references_id = |d, ours, target, action| d.references(ours, target, |o| o.id, action)

users_def : Sql.Defined(Pg)
users_def = users.define().primary_key(|u| u.id).done()

posts_def : Sql.Defined(Pg)
posts_def =
	posts.define()
		.primary_key(|p| p.id)
		.references(|p| p.editor, users, |u| u.id, SetNull)
		|> references_id(|p| p.author, users, Cascade)
		|> Sql.Def.done

q_page : Key(Posts, I64) -> Sql.Prepared(Pg, List(Post))
q_page = |after| Sql.from(posts).filter(|p| p.id > after).order_by(|p| p.id, Asc).limit(10).ready()

q_upsert : User -> Sql.Prepared(Pg, Sql.Written)
q_upsert = |u| Sql.insert(users, u).on_conflict(|r| r.id, |_old, new| new).ready()

## A nested list of `Key`s is refused today (a `Named` over a scalar has
## no form there, Translate.element_ok); the plain value of each key is not.
q_nested : {} -> Sql.Prepared(Pg, List({ name : Str, post_ids : List(I64) }))
q_nested = |{}|
	Sql.from(users)
		.select_with(|s, u| { name: u.name, post_ids: posts.rows(s).keep_if(|p| p.author == u.id).map(|p| p.id.value()) })
		.ready()

q_update : Key(Posts, I64), Str -> Sql.Prepared(Pg, Sql.Written)
q_update = |id, t| Sql.update(posts, |p| p.id == id, |p| { ..p, title: t }).ready()

q_delete : Key(Users, I64) -> Sql.Prepared(Pg, Sql.Written)
q_delete = |id| Sql.delete(posts, |p| p.author == id).ready()

text : Sql.Prepared(Pg, out) -> Str
text = |p| match p.to_sql() {
	Ok(steps) => Str.join_with(steps.map(|s| s.sql), "; ")
	Err(Db(e)) => "error: ${Sql.error_text(e)}"
}

reply : List(Dialect.Reply)
reply = [
	{
		rows: [
			[{ name: "author", cell: Int(1) }, { name: "editor", cell: Null }, { name: "id", cell: Int(10) }, { name: "title", cell: Text("a") }],
			[{ name: "author", cell: Int(1) }, { name: "editor", cell: Int(2) }, { name: "id", cell: Int(11) }, { name: "title", cell: Text("b") }],
		],
		affected: 0,
		tag: "SELECT 2",
	},
]

decoded : Str
decoded = match Sql.read_rows(reply) {
	Ok(rows) => {
		ps : List(Post)
		ps = rows
		Str.join_with(ps.map(|p| "${p.id.value().to_str()} by ${p.author.value().to_str()} ed ${Str.inspect(p.editor.map_ok(|e| e.value()))}"), "; ")
	}
	Err(e) => "decode error: ${Sql.error_text(e)}"
}

children : Str
children = {
	us : List(User)
	us = [{ id: Key.of(1), name: "ada" }]
	ps : List(Post)
	ps = [{ id: Key.of(10), author: Key.of(1), editor: Err(Null), title: "a" }]
	Sql.group_children(us, |u| u.id, ps, |p| p.author).map(|(u, cs)| "${u.name}: ${cs.len().to_str()}") |> Str.join_with(", ")
}

main! = |_args| {
	echo!("ddl: ${Sql.schema_text([users_def, posts_def])}\n")
	echo!("page: ${text(q_page(Key.of(10)))}\n")
	echo!("upsert: ${text(q_upsert({ id: Key.of(1), name: "a" }))}\n")
	echo!("nested: ${text(q_nested({}))}\n")
	echo!("update: ${text(q_update(Key.of(10), "t"))}\n")
	echo!("delete: ${text(q_delete(Key.of(1)))}\n")
	echo!("decode: ${decoded}\n")
	echo!("children: ${children}\n")
	Ok({})
}
