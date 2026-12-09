# KP05 (positive, imports the package): keys over other storage types.
#   s1: a key over `Str` (a natural key), joined and in the DDL
#   u2: a key over `Sql.Uuid`: the captured `Sql.Uuid` wrapped in the lambda
#       (kp06 u1: a captured `Key` over an opaque type cannot be bound)
#   ddl: the three tables, with foreign keys over I64, Str and to a UUID-keyed row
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

s1 : {} -> Sql.Prepared(Pg, List({ name : Str, country : Str }))
s1 = |{}|
	Sql.from(users)
		.join(countries, |u, c| u.country == c.code)
		.select(|(u, c)| { name: u.name, country: c.name })
		.ready()

u2 : Sql.Uuid -> Sql.Prepared(Pg, List(Session))
u2 = |raw| Sql.from(sessions).filter(|s| s.id == Key.of(raw)).ready()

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
	echo!("s1: ${text(s1({}))}\n")
	uuid = Sql.Uuid.from_str("00000000-0000-0000-0000-000000000001") ?? crash "uuid"
	echo!("u2: ${text(u2(uuid))}\n")
	echo!("ddl: ${ddl}\n")
	Ok({})
}
