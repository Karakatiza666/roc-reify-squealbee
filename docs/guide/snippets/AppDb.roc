import sql.Sql
import sql.Postgres
import ext.Pgvector
import ext.SoftDelete

# snippet: module
## The database type, its config and its schema list, in one module. The app
## that runs the queries imports it, and so does the CI snapshot test
## (snapshot_check.roc). Each one evaluates `schema`, so the checks of
## `define()` run for this database type in both programs.
AppDb :: [].{

	## The app's dialect type: PostgreSQL with two plugins.
	Pg : Sql.Db(AppDialect, Postgres.Caps({ pgvector : {}, soft_delete : {} }))

	## Every table of `schema` has its shape here: soft delete has a
	## transform, and a transform sees only the tables listed here.
	config : Sql.Config
	config = Postgres.config_with([Pgvector.plugin, SoftDelete.plugin("deleted_at")], [Sql.shape(users), Sql.shape(posts)])

	users : Sql.Table(AppDb.Pg, User, NewUser)
	users = Sql.table("users")

	posts : Sql.Table(AppDb.Pg, Post, NewPost)
	posts = Sql.table("posts")

	schema : List(Sql.Defined(AppDb.Pg))
	schema = [
		users.define().identity(|u| u.id).done(),
		posts.define().identity(|p| p.id).references(|p| p.author, users, |u| u.id, Cascade).index(|p| p.author).done(),
	]
}

AppDialect :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| AppDb.config
}

User : { id : I64, name : Str, deleted_at : Try(Sql.Timestamp, [Null]) }

NewUser : { name : Str, deleted_at : Try(Sql.Timestamp, [Null]) }

Post : { id : I64, author : I64, title : Str, deleted_at : Try(Sql.Timestamp, [Null]) }

NewPost : { author : I64, title : Str, deleted_at : Try(Sql.Timestamp, [Null]) }
# snippet end: module
