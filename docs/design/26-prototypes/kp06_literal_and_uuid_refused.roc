# KP06 (negative, imports the package): what a user-land key cannot do on
# the pin. Expected: three errors.
#   n1: a number literal as a key, through `from_numeral`, in a filter
#       (the translator meets `Num.I64.from_numeral`)
#   n2: the same in an insert literal (the compiler cannot compute the value)
#   u1: a captured key over `Sql.Uuid` (an opaque type inside a captured
#       nominal value cannot be bound)
app [main!] { sql: "../../../src/internal.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Key(t, k) := k.{
	is_eq : Key(t, k), Key(t, k) -> Bool where [k.is_eq : k, k -> Bool]
	is_eq = |Key.(a), Key.(b)| a == b

	of : k -> Key(t, k)
	of = |v| Key.(v)

	from_numeral : Numeral -> Try(Key(t, k), [InvalidNumeral(Str)]) where [k.from_numeral : Numeral -> Try(k, [InvalidNumeral(Str)])]
	from_numeral = |n| {
		K : k
		K.from_numeral(n).map_ok(|v| Key.(v))
	}

	encoder_for : _
	parser_for : _
}

Users := []
Posts := []
Countries := []
Sessions := []

User : { id : Key(Users, I64), name : Str, country : Key(Countries, Str) }
Post : { id : Key(Posts, I64), author : Key(Users, I64), title : Str }
Country : { code : Key(Countries, Str), name : Str }
Session : { id : Key(Sessions, Sql.Uuid), user : Key(Users, I64) }

users : Sql.Table(Pg, User)
users = Sql.table("users")

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

countries : Sql.Table(Pg, Country)
countries = Sql.table("countries")

sessions : Sql.Table(Pg, Session)
sessions = Sql.table("sessions")

n1 : {} -> Sql.Prepared(Pg, List(Post))
n1 = |{}| Sql.from(posts).filter(|p| p.author == 1).ready()

n2 : {} -> Sql.Prepared(Pg, Sql.Written)
n2 = |{}| Sql.insert_new(posts, { author: 1, title: "t" }).ready()

s1 : {} -> Sql.Prepared(Pg, List({ name : Str, country : Str }))
s1 = |{}|
	Sql.from(users)
		.join(countries, |u, c| u.country == c.code)
		.select(|(u, c)| { name: u.name, country: c.name })
		.ready()

u1 : Key(Sessions, Sql.Uuid) -> Sql.Prepared(Pg, List(Session))
u1 = |id| Sql.from(sessions).filter(|s| s.id == id).ready()

ddl : Str
ddl = Sql.schema_text(
	[
		countries.define().primary_key(|c| c.code).done(),
		users.define().primary_key(|u| u.id).references(|u| u.country, countries, |c| c.code, Restrict).done(),
		sessions.define().primary_key(|s| s.id).references(|s| s.user, users, |u| u.id, Cascade).done(),
	],
)

text : Sql.Prepared(Pg, out) -> Str
text = |p| match p.to_sql() {
	Ok(steps) => Str.join_with(steps.map(|s| s.sql), "; ")
	Err(Db(e)) => "error: ${Sql.error_text(e)}"
}

main! = |_args| {
	echo!("n1: ${text(n1({}))}\n")
	echo!("n2: ${text(n2({}))}\n")
	echo!("s1: ${text(s1({}))}\n")
	uuid = Sql.Uuid.from_str("00000000-0000-0000-0000-000000000001") ?? crash "uuid"
	echo!("u1: ${text(u1(Key.of(uuid)))}\n")
	echo!("ddl: ${ddl}\n")
	Ok({})
}
