# Typed keys: nominal rows whose keys name their row, a text key, a given
# UUID key, foreign keys, composite keys, a many-to-many join table, an alias
# row with a marker, and keys at the program's edges.
# Run: roc guide/snippets/keys.roc
app [] {
	roc: "nightly-reify-2026-12-16-874f20a",
	sql: "../../src/main.roc",
}

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

# snippet: rows
## A nominal row (`:=`) names itself in its key. `Sql.Key(Author)` is a key
## that the database makes, stored as an `I64`. `Sql.KeyOf(Country, Str)` is a
## key that the app gives, stored as text.
## A foreign key has the type of the key it references, also to the row's
## own table (`mentor`, which is nullable).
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
## typed. A marker type (`Badges := []`) names a table whose rows stay aliases.
Visit : { post : Sql.Key(Post), at : Sql.Timestamp }

visits : Sql.Table(Pg, Visit)
visits = Sql.table("visits")

Badges := []

Badge : { id : Sql.Key(Badges), label : Str }

badges : Sql.Table(Pg, Badge)
badges = Sql.table("badges")

# snippet end: alias

# snippet: generated
## A generated key (`identity`) is left out of `insert_new`, and
## `returning_key` gives it back, typed: a `Sql.Key(Post)`, not an `I64`.
add : Sql.Key(Author), Str -> Sql.Prepared(Pg, Sql.Key(Post))
add = |who, title| Sql.insert_new(posts, { author: who, title, score: 0 }).returning_key().ready()

# snippet end: generated

# snippet: given
## A key that the app gives: a UUID here, a text code above. The column has
## no default, so the app makes the value and inserts the whole row, key
## included, with `Sql.insert`.
Device := { id : Sql.KeyOf(Device, Sql.Uuid), label : Str }.{
	parser_for : _
	encoder_for : _
}

devices : Sql.Table(Pg, Device)
devices = Sql.table("devices")

device_schema : List(Sql.Defined(Pg))
device_schema = [devices.define().primary_key(|d| d.id).done()]

## A captured `Sql.KeyOf(Device, Sql.Uuid)` is refused by the compiler, so
## capture the `Sql.Uuid` and make the key inside the lambda.
register : Sql.Uuid, Str -> Sql.Prepared(Pg, Sql.Written)
register = |raw, label| Sql.insert(devices, { id: Sql.KeyOf.of(raw), label }).ready()

device : Sql.Uuid -> Sql.Prepared(Pg, Try(Device, [NotFound]))
device = |raw| Sql.from(devices).filter(|d| d.id == Sql.KeyOf.of(raw)).ready_one()

# snippet end: given

# snippet: generated_values
## Keys and values that the database makes: a key stored as an `I32`, a UUID
## key, and a column whose default is a new UUID. `identity_never_reused`
## keeps SQLite from giving the key of a deleted last row again.
Seat := { id : Sql.GeneratedOf(Seat, I32), label : Str }.{
	parser_for : _
}

Session := { id : Sql.GeneratedOf(Session, Sql.Uuid), user : Sql.Key(Author) }.{
	parser_for : _
}

Ticket := { id : Sql.Key(Ticket), code : Sql.Uuid, seat : Sql.GeneratedOf(Seat, I32) }.{
	parser_for : _
}

seats : Sql.Table(Pg, Seat)
seats = Sql.table("seats")

sessions : Sql.Table(Pg, Session)
sessions = Sql.table("sessions")

tickets : Sql.Table(Pg, Ticket)
tickets = Sql.table("tickets")

generated_schema : List(Sql.Defined(Pg))
generated_schema = [
	seats.define().identity(|s| s.id).done(),
	sessions.define().identity(|s| s.id).references(|s| s.user, authors, |a| a.id, Cascade).done(),
	tickets.define().identity_never_reused(|t| t.id).default_uuid(|t| t.code).references(|t| t.seat, seats, |s| s.id, Restrict).done(),
]

## The database makes the session's UUID, and `returning_key` gives it back.
start : Sql.Key(Author) -> Sql.Prepared(Pg, Sql.GeneratedOf(Session, Sql.Uuid))
start = |who| Sql.insert_new(sessions, { user: who }).returning_key().ready()

## An insert that leaves out the key and the code: the database makes both.
tickets_new = tickets.without(|{ id: _, code: _, ..r }| r)

sell : Sql.GeneratedOf(Seat, I32) -> Sql.Prepared(Pg, Sql.Written)
sell = |seat| tickets_new.insert({ seat: seat }).ready()

expect
	Sql.schema_text(schema.concat(generated_schema))
		.ends_with(
			"CREATE TABLE \"seats\" (\"id\" INTEGER GENERATED BY DEFAULT AS IDENTITY NOT NULL, \"label\" TEXT NOT NULL, PRIMARY KEY (\"id\"));\nCREATE TABLE \"sessions\" (\"id\" UUID NOT NULL DEFAULT (gen_random_uuid()), \"user\" BIGINT NOT NULL, PRIMARY KEY (\"id\"), CONSTRAINT \"sessions_user_fkey\" FOREIGN KEY (\"user\") REFERENCES \"authors\" (\"id\") ON DELETE CASCADE ON UPDATE NO ACTION);\nCREATE TABLE \"tickets\" (\"id\" BIGINT GENERATED BY DEFAULT AS IDENTITY NOT NULL, \"code\" UUID NOT NULL DEFAULT (gen_random_uuid()), \"seat\" INTEGER NOT NULL, PRIMARY KEY (\"id\"), CONSTRAINT \"tickets_seat_fkey\" FOREIGN KEY (\"seat\") REFERENCES \"seats\" (\"id\") ON DELETE RESTRICT ON UPDATE NO ACTION);\n",
		)

# snippet end: generated_values

# snippet: references
## A foreign key may reference any unique key, not only the primary key. Both
## sides have one type: here a key stored as text (`email`). A table of
## another schema (`Sql.table_in`) is referenced as any other.
Account := { id : Sql.Key(Account), email : Sql.KeyOf(Account, Str), name : Str }.{
	parser_for : _
}

Login : { email : Sql.KeyOf(Account, Str), at : Sql.Timestamp }

AuditEvent : { author : Sql.Key(Author), what : Str }

accounts : Sql.Table(Pg, Account)
accounts = Sql.table("accounts")

logins : Sql.Table(Pg, Login)
logins = Sql.table("logins")

audit_events : Sql.Table(Pg, AuditEvent)
audit_events = Sql.table_in("audit", "events")

reference_schema : List(Sql.Defined(Pg))
reference_schema = [
	accounts.define().identity(|a| a.id).unique(|a| a.email).done(),
	logins.define().references(|l| l.email, accounts, |a| a.email, Cascade).done(),
	audit_events.define().references(|e| e.author, authors, |a| a.id, NoAction).done(),
]

# snippet end: references

# snippet: references_with
## `references_with` sets what updating the referenced key does, when the
## key is checked, and its name. A country's new code reaches its offices,
## and a transaction may write an office before its country: the key is
## checked at `COMMIT`.
Office := { id : Sql.Key(Office), country : Sql.KeyOf(Country, Str), city : Str }.{
	parser_for : _
}

offices : Sql.Table(Pg, Office)
offices = Sql.table("offices")

office_schema : List(Sql.Defined(Pg))
office_schema = [
	offices.define().identity(|o| o.id).references_with(|o| o.country, countries, |c| c.code, { on_delete: Restrict, on_update: Cascade, deferrable: InitiallyDeferred, name: "office_country" }).done(),
]

# snippet end: references_with

# snippet: composite_queries
## A composite key is read pair by pair: `and` joins the tests. The pair
## `(order, line)` of a refund is the pair of the line it refunds.
refunds_of_line : Sql.Key(Order), I32 -> Sql.Prepared(Pg, List(Refund))
refunds_of_line = |order_key, n| Sql.from(refunds).filter(|r| r.order == order_key and r.line == n).ready()

refunded_lines : Sql.Prepared(Pg, List({ sku : Str, amount : I64 }))
refunded_lines = Sql.from(lines)
	.join(refunds, |l, r| l.order == r.order and l.line == r.line)
	.select(|(l, r)| { sku: l.sku, amount: r.amount })
	.ready()

# snippet end: composite_queries

# snippet: many_to_many
## A join table: its primary key is the pair (post, tag), and each column is
## the key of its parent. The row is an alias, because nothing points at it.
Tag := { id : Sql.Key(Tag), label : Str }.{
	parser_for : _
}

PostTag : { post : Sql.Key(Post), tag : Sql.Key(Tag) }

tags : Sql.Table(Pg, Tag)
tags = Sql.table("tags")

post_tags : Sql.Table(Pg, PostTag)
post_tags = Sql.table("post_tags")

tag_schema : List(Sql.Defined(Pg))
tag_schema = [
	tags.define().identity(|t| t.id).unique(|t| t.label).done(),
	post_tags.define()
		.primary_key(|pt| (pt.post, pt.tag))
		.references(|pt| pt.post, posts, |p| p.id, Cascade)
		.references(|pt| pt.tag, tags, |t| t.id, Cascade)
		.done(),
]

tag_post : Sql.Key(Post), Sql.Key(Tag) -> Sql.Prepared(Pg, Sql.Written)
tag_post = |pkey, tag_key| Sql.insert(post_tags, { post: pkey, tag: tag_key }).ready()

## The tags of one post, and the titles of the posts with one tag.
tags_of : Sql.Key(Post) -> Sql.Prepared(Pg, List(Str))
tags_of = |pkey|
	Sql.from(post_tags)
		.join(tags, |pt, t| pt.tag == t.id)
		.filter(|(pt, _)| pt.post == pkey)
		.select(|(_, t)| t.label)
		.ready()

titles_tagged : Sql.Key(Tag) -> Sql.Prepared(Pg, List(Str))
titles_tagged = |tag_key|
	Sql.from(posts)
		.join(post_tags, |p, pt| p.id == pt.post)
		.filter(|(_, pt)| pt.tag == tag_key)
		.select(|(p, _)| p.title)
		.ready()

# snippet end: many_to_many

# snippet: in_roc
## A key in Roc code: `Sql.Key.of` makes one, `value()` takes it apart, and
## keys of one row compare, sort and hash.
post_key : I64 -> Sql.Key(Post)
post_key = |n| Sql.Key.of(n)

expect post_key(1) < post_key(2)
expect [post_key(3), post_key(1)].sort_with(|a, b| a.order_relative_to(b)).map(|k| k.value()) == [1, 3]

## In JSON a key is its stored value.
expect Json.to_str({ id: post_key(5) }) == "{\"id\":5}"
# snippet end: in_roc

main! = |_args| {
	echo!(Sql.schema_text(schema.concat(order_schema).concat(device_schema).concat(reference_schema).concat(office_schema).concat(tag_schema)))
	Ok({})
}
