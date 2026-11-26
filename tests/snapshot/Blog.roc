import sql.Sql
import sql.Postgres
import sql.Sqlite

## The example schema (05 §3.1), shared by tests/snapshot/schema.roc (which prints
## each dialect's snapshot) and tests/snapshot/migrate.roc (the migration tool).
## Row types are the columns, and each table's definition adds its keys,
## defaults, checks, foreign keys and indexes as lambdas over the row. The
## same definitions serve PostgreSQL and SQLite; each dialect has its own
## snapshot and migration files in its own folder (03 Q8): tests/snapshot/db/postgres/
## and tests/snapshot/db/sqlite/.
Blog :: [].{

	Pg : Postgres.Db({})

	Lite : Sqlite.Db({})

	pg_schema : List(Sql.Defined(Blog.Pg))
	pg_schema = [users_def({}), posts_def({}), tags_def({})]

	lite_schema : List(Sql.Defined(Blog.Lite))
	lite_schema = [users_def({}), posts_def({}), tags_def({})]

	## A rule the database enforces, which the program can call too.
	named : { name : Str, ..others } -> Bool
	named = |u| u.name != ""
}

## Row types are the schema. `?:` is a nullable column.
User : { id : I64, email : Str, name : Str, bio ?: Str, active : Bool, role : [Admin, Author, Reader], joined : Sql.Date }

NewUser : { email : Str, name : Str, bio ?: Str, active ?: Bool, role ?: [Admin, Author, Reader], joined : Sql.Date }

Post : { id : I64, author : I64, title : Str, score : I32, reviewer ?: I64 }

NewPost : { author : I64, title : Str, score : I32, reviewer ?: I64 }

Tag : { post : I64, label : Str }

## Handles, generic over the database, so one definition serves both dialects.
users : {} -> Sql.Table(db, User, NewUser)
users = |{}| Sql.table("users")

posts : {} -> Sql.Table(db, Post, NewPost)
posts = |{}| Sql.table("posts")

tags : {} -> Sql.Table(db, Tag, Tag)
tags = |{}| Sql.table("tags")

users_def = |{}|
	users({}).define()
		.identity(|u| u.id)
		.unique(|u| u.email)
		.default(|u| u.active, Bool.True)
		.default(|u| u.role, Reader)
		.check("users_named", Blog.named)
		.done()

posts_def = |{}|
	posts({}).define()
		.identity(|p| p.id)
		.references(|p| p.author, users({}), |u| u.id, Cascade)
		.references(|p| p.?reviewer, users({}), |u| u.id, SetNull)
		.check("posts_score_in_range", |p| p.score >= -100 and p.score <= 100)
		.index(|p| (p.author, p.score))
		.done()

tags_def = |{}|
	tags({}).define()
		.primary_key(|t| (t.post, t.label))
		.references(|t| t.post, posts({}), |p| p.id, Cascade)
		.done()
