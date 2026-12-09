# KP03 (negative, imports the package; heavy job): the mistakes that a typed
# key turns into type errors, with the key of kp01. One error each:
#   e1: a join on the wrong table's key (`p.author == t.id`, t a topic)
#   e2: an insert value of the wrong table (a post's id as an author)
#   e3: a captured key of the wrong table in a filter
#   e4: the typed `references_id` with the wrong table
#   e5: `identity` on a key column (0.0.4 takes `Code(row -> I64)`)
#   e6: a key against a plain number column (a table not yet migrated)
app [main!] { sql: "../../../src/internal.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Key(t, k) := k.{
	is_eq : Key(t, k), Key(t, k) -> Bool where [k.is_eq : k, k -> Bool]
	is_eq = |Key.(a), Key.(b)| a == b

	of : k -> Key(t, k)
	of = |v| Key.(v)

	encoder_for : _
	parser_for : _
}

Users := []
Posts := []
Topics := []

User : { id : Key(Users, I64), name : Str }
Post : { id : Key(Posts, I64), author : Key(Users, I64), title : Str }
Topic : { id : Key(Topics, I64), title : Str }
Legacy : { id : I64, owner : I64 }

users : Sql.Table(Pg, User)
users = Sql.table("users")

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

topics : Sql.Table(Pg, Topic)
topics = Sql.table("topics")

legacy : Sql.Table(Pg, Legacy)
legacy = Sql.table("legacy")

references_id : Sql.Def(db, row), Code(row -> Key(t, k)), Sql.Table(db, { id : Key(t, k), ..other }), [NoAction, Restrict, Cascade, SetNull, SetDefault] -> Sql.Def(db, row)
references_id = |d, ours, target, action| d.references(ours, target, |o| o.id, action)

e1 = |{}|
	Sql.from(posts)
		.join(topics, |p, t| p.author == t.id)
		.select(|(p, t)| { a: p.title, b: t.title })
		.ready()

e2 : Post -> Sql.Prepared(Pg, Sql.Written)
e2 = |other| Sql.insert_new(posts, { author: other.id, title: "t" }).ready()

e3 : Key(Posts, I64) -> Sql.Prepared(Pg, List(Post))
e3 = |who| Sql.from(posts).filter(|p| p.author == who).ready()

e4 = posts.define().primary_key(|p| p.id) |> references_id(|p| p.author, topics, Cascade)

e5 = users.define().identity(|u| u.id)

e6 = |{}|
	Sql.from(legacy)
		.join(users, |l, u| l.owner == u.id)
		.select(|(l, u)| { a: l.id, b: u.name })
		.ready()

main! = |_args| Ok({})
