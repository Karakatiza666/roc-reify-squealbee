# KP10 (question, imports the package): a captured whole row whose key is
# over `Sql.Uuid` (kp06 u1 refuses a captured key alone), and the same row
# with an `I64` key, in an insert.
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

ins_uuid : Session -> Sql.Prepared(Pg, Sql.Written)
ins_uuid = |row| Sql.insert(sessions, row).ready()

ins_i64 : Post -> Sql.Prepared(Pg, Sql.Written)
ins_i64 = |row| Sql.insert(posts, row).ready()

text : Sql.Prepared(Pg, out) -> Str
text = |p| match p.to_sql() {
	Ok(steps) => Str.join_with(steps.map(|s| s.sql), "; ")
	Err(Db(e)) => "error: ${Sql.error_text(e)}"
}

main! = |_args| {
	uuid = Sql.Uuid.from_str("00000000-0000-0000-0000-000000000001") ?? crash "uuid"
	echo!("uuid: ${text(ins_uuid({ id: Key.of(uuid), user: Key.of(1) }))}\n")
	echo!("i64: ${text(ins_i64({ id: Key.of(1), author: Key.of(2), title: "t" }))}\n")
	Ok({})
}
