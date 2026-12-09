# KP09 (positive, imports the package): the join and the scalar-subquery
# form of kp07 on the five dialects, with typed keys. Written by hand from a
# template: one table pair and two statements per dialect.
app [main!] { sql: "../../../src/internal.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite
import sql.Duckdb
import sql.Mysql
import sql.Mssql

Key(t, k) := k.{
	is_eq : Key(t, k), Key(t, k) -> Bool where [k.is_eq : k, k -> Bool]
	is_eq = |Key.(a), Key.(b)| a == b

	encoder_for : _
	parser_for : _
}

Users := []
Posts := []

User : { id : Key(Users, I64), name : Str, karma : I64, age : I64 }
Post : { id : Key(Posts, I64), author : Key(Users, I64), title : Str }

text : Sql.Prepared(db, out) -> Str
text = |p| match p.to_sql() {
	Ok(steps) => Str.join_with(steps.map(|s| s.sql), "; ")
	Err(Db(e)) => "error: ${Sql.error_text(e)}"
}

Pg : Postgres.Db({})

users_pg : Sql.Table(Pg, User)
users_pg = Sql.table("users")

posts_pg : Sql.Table(Pg, Post)
posts_pg = Sql.table("posts")

join_pg : {} -> Sql.Prepared(Pg, List({ title : Str, karma : I64, age : I64 }))
join_pg = |{}|
	Sql.from(posts_pg)
		.join(users_pg, |p, u| p.author == u.id)
		.select(|(p, u)| { title: p.title, karma: u.karma, age: u.age })
		.ready()

scalar_pg : {} -> Sql.Prepared(Pg, List({ title : Str, karma : Try(I64, [Null]), age : Try(I64, [Null]) }))
scalar_pg = |{}|
	Sql.from(posts_pg)
		.select_with(
			|s, p| {
				title: p.title,
				karma: Sql.max_of(users_pg.rows(s).keep_if(|u| u.id == p.author).map(|u| u.karma)),
				age: Sql.max_of(users_pg.rows(s).keep_if(|u| u.id == p.author).map(|u| u.age)),
			},
		)
		.ready()

Lite : Sqlite.Db({})

users_lite : Sql.Table(Lite, User)
users_lite = Sql.table("users")

posts_lite : Sql.Table(Lite, Post)
posts_lite = Sql.table("posts")

join_lite : {} -> Sql.Prepared(Lite, List({ title : Str, karma : I64, age : I64 }))
join_lite = |{}|
	Sql.from(posts_lite)
		.join(users_lite, |p, u| p.author == u.id)
		.select(|(p, u)| { title: p.title, karma: u.karma, age: u.age })
		.ready()

scalar_lite : {} -> Sql.Prepared(Lite, List({ title : Str, karma : Try(I64, [Null]), age : Try(I64, [Null]) }))
scalar_lite = |{}|
	Sql.from(posts_lite)
		.select_with(
			|s, p| {
				title: p.title,
				karma: Sql.max_of(users_lite.rows(s).keep_if(|u| u.id == p.author).map(|u| u.karma)),
				age: Sql.max_of(users_lite.rows(s).keep_if(|u| u.id == p.author).map(|u| u.age)),
			},
		)
		.ready()

Duck : Duckdb.Db({})

users_duck : Sql.Table(Duck, User)
users_duck = Sql.table("users")

posts_duck : Sql.Table(Duck, Post)
posts_duck = Sql.table("posts")

join_duck : {} -> Sql.Prepared(Duck, List({ title : Str, karma : I64, age : I64 }))
join_duck = |{}|
	Sql.from(posts_duck)
		.join(users_duck, |p, u| p.author == u.id)
		.select(|(p, u)| { title: p.title, karma: u.karma, age: u.age })
		.ready()

scalar_duck : {} -> Sql.Prepared(Duck, List({ title : Str, karma : Try(I64, [Null]), age : Try(I64, [Null]) }))
scalar_duck = |{}|
	Sql.from(posts_duck)
		.select_with(
			|s, p| {
				title: p.title,
				karma: Sql.max_of(users_duck.rows(s).keep_if(|u| u.id == p.author).map(|u| u.karma)),
				age: Sql.max_of(users_duck.rows(s).keep_if(|u| u.id == p.author).map(|u| u.age)),
			},
		)
		.ready()

My : Mysql.Db({})

users_my : Sql.Table(My, User)
users_my = Sql.table("users")

posts_my : Sql.Table(My, Post)
posts_my = Sql.table("posts")

join_my : {} -> Sql.Prepared(My, List({ title : Str, karma : I64, age : I64 }))
join_my = |{}|
	Sql.from(posts_my)
		.join(users_my, |p, u| p.author == u.id)
		.select(|(p, u)| { title: p.title, karma: u.karma, age: u.age })
		.ready()

scalar_my : {} -> Sql.Prepared(My, List({ title : Str, karma : Try(I64, [Null]), age : Try(I64, [Null]) }))
scalar_my = |{}|
	Sql.from(posts_my)
		.select_with(
			|s, p| {
				title: p.title,
				karma: Sql.max_of(users_my.rows(s).keep_if(|u| u.id == p.author).map(|u| u.karma)),
				age: Sql.max_of(users_my.rows(s).keep_if(|u| u.id == p.author).map(|u| u.age)),
			},
		)
		.ready()

Ms : Mssql.Db({})

users_ms : Sql.Table(Ms, User)
users_ms = Sql.table("users")

posts_ms : Sql.Table(Ms, Post)
posts_ms = Sql.table("posts")

join_ms : {} -> Sql.Prepared(Ms, List({ title : Str, karma : I64, age : I64 }))
join_ms = |{}|
	Sql.from(posts_ms)
		.join(users_ms, |p, u| p.author == u.id)
		.select(|(p, u)| { title: p.title, karma: u.karma, age: u.age })
		.ready()

scalar_ms : {} -> Sql.Prepared(Ms, List({ title : Str, karma : Try(I64, [Null]), age : Try(I64, [Null]) }))
scalar_ms = |{}|
	Sql.from(posts_ms)
		.select_with(
			|s, p| {
				title: p.title,
				karma: Sql.max_of(users_ms.rows(s).keep_if(|u| u.id == p.author).map(|u| u.karma)),
				age: Sql.max_of(users_ms.rows(s).keep_if(|u| u.id == p.author).map(|u| u.age)),
			},
		)
		.ready()

main! = |_args| {
	echo!("Postgres join: ${text(join_pg({}))}\n")
	echo!("Postgres scalar: ${text(scalar_pg({}))}\n")
	echo!("Sqlite join: ${text(join_lite({}))}\n")
	echo!("Sqlite scalar: ${text(scalar_lite({}))}\n")
	echo!("Duckdb join: ${text(join_duck({}))}\n")
	echo!("Duckdb scalar: ${text(scalar_duck({}))}\n")
	echo!("Mysql join: ${text(join_my({}))}\n")
	echo!("Mysql scalar: ${text(scalar_my({}))}\n")
	echo!("Mssql join: ${text(join_ms({}))}\n")
	echo!("Mssql scalar: ${text(scalar_ms({}))}\n")
	Ok({})
}
