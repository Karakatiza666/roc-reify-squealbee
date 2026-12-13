# Typed keys (26): nominal rows whose keys name their row, a text key, a
# composite key, an alias row with a marker, and keys at the program's edges.
# Run: roc guide/snippets/keys.roc
app [] {
	roc: "nightly-reify-2026-12-08-2ceefc5",
	sql: "../../src/main.roc",
}

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

# snippet: rows
## A nominal row (`:=`) names itself in its key. `Sql.Key(Author)` is
## stored as an `I64`; `Sql.KeyOf(Country, Str)` is a key stored as text.
## A foreign key has the type of the key it references, also to the row's
## own table (`mentor`).
Country := { code : Sql.KeyOf(Country, Str), name : Str }.{
	parser_for : _
}

Author := { id : Sql.Key(Author), name : Str, country : Sql.KeyOf(Country, Str), mentor : Try(Sql.Key(Author), [Null]) }.{
	parser_for : _
}

Post := { id : Sql.Key(Post), author : Sql.Key(Author), title : Str, score : I32 }.{
	parser_for : _
}

countries : Sql.Table(Pg, Country)
countries = Sql.table("countries")

authors : Sql.Table(Pg, Author)
authors = Sql.table("authors")

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

## `identity` takes a `Sql.Key`; `references` checks that both sides are
## keys of one row.
schema : List(Sql.Defined(Pg))
schema = [
	countries.define().primary_key(|c| c.code).done(),
	authors.define().identity(|a| a.id).references(|a| a.country, countries, |c| c.code, Restrict).references(|a| a.mentor, authors, |m| m.id, SetNull).done(),
	posts.define().identity(|p| p.id).references(|p| p.author, authors, |a| a.id, Cascade).done(),
]

# snippet end: rows

# snippet: queries
## The queries do not change. `p.author == a.id` compiles; `p.id == a.id`
## is a type error (`Sql.Key(Post)` is not `Sql.Key(Author)`).
titles : Sql.Prepared(Pg, List({ title : Str, by : Str }))
titles = Sql.from(posts).join(authors, |p, a| p.author == a.id).select(|(p, a)| { title: p.title, by: a.name }).ready()

## A key from outside the program (an HTTP path, a form) is made with
## `Sql.Key.of`; `k.value()` gives the stored value back.
post_of_path : Str -> Try(Sql.Key(Post), [BadId])
post_of_path = |text| I64.from_str(text).map_ok(Sql.Key.of).map_err(|_| BadId)

post : Sql.Key(Post) -> Sql.Prepared(Pg, Try(Post, [NotFound]))
post = |id| Sql.from(posts).filter(|p| p.id == id).ready_one()

## A literal key in a lambda: `Sql.Key.of(1)`, never a bare `1`.
first_posts : Sql.Prepared(Pg, List(Post))
first_posts = Sql.from(posts).filter(|p| p.author == Sql.Key.of(1)).ready()

## The generated key of an insert is typed.
add : Sql.Key(Author), Str -> Sql.Prepared(Pg, Sql.Key(Post))
add = |who, title| Sql.insert_new(posts, { author: who, title, score: 0 }).returning_one(|p| p.id).ready()

expect post_of_path("12").map_ok(|k| k.value()) == Ok(12)
expect post_of_path("x").is_err()
# snippet end: queries

# snippet: composite
## A composite key has no key type of its own: it is several columns. Each
## column that is a key of a parent is a `Sql.Key` of that parent, and
## `references` checks the columns pair by pair, so a line of the wrong
## order table stops the build.
Order := { id : Sql.Key(Order), note : Str }.{
	parser_for : _
}

Line := { order : Sql.Key(Order), line : I32, sku : Str }.{
	parser_for : _
}

Refund := { order : Sql.Key(Order), line : I32, amount : I64 }.{
	parser_for : _
}

orders : Sql.Table(Pg, Order)
orders = Sql.table("orders")

lines : Sql.Table(Pg, Line)
lines = Sql.table("lines")

refunds : Sql.Table(Pg, Refund)
refunds = Sql.table("refunds")

order_schema : List(Sql.Defined(Pg))
order_schema = [
	orders.define().identity(|o| o.id).done(),
	lines.define().primary_key(|l| (l.order, l.line)).references(|l| l.order, orders, |o| o.id, Cascade).done(),
	refunds.define().primary_key(|r| (r.order, r.line)).references(|r| (r.order, r.line), lines, |l| (l.order, l.line), Cascade).done(),
]

# snippet end: composite

# snippet: alias
## An alias row is fine for a table that no key points to and whose own key
## nothing compares: a log, a join table. Its foreign keys can still be
## typed. A marker type (`Tags := []`) names a table whose rows stay aliases.
Visit : { post : Sql.Key(Post), at : Sql.Timestamp }

visits : Sql.Table(Pg, Visit)
visits = Sql.table("visits")

Tags := []

Tag : { id : Sql.Key(Tags), label : Str }

tags : Sql.Table(Pg, Tag)
tags = Sql.table("tags")

# snippet end: alias

main! = |_args| {
	echo!(Sql.schema_text(schema.concat(order_schema)))
	Ok({})
}
