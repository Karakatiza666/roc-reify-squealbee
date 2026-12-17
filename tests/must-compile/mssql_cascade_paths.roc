# The control of tests/must-not-compile/mssql_cascade_paths.roc: the key from
# `posts` to `teams` is `NoAction`, so `posts` has one path of actions from
# `users`.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mssql

Ms : Mssql.Db({})

User : { id : I64, name : Str }

Team : { id : I64, owner : I64 }

Post : { id : I64, author : I64, team : I64 }

users : Sql.Table(Ms, User)
users = Sql.table("users")

teams : Sql.Table(Ms, Team)
teams = Sql.table("teams")

posts : Sql.Table(Ms, Post)
posts = Sql.table("posts")

snapshot : Str
snapshot = Sql.schema_text([users.define().identity(|u| u.id).done(), teams.define().identity(|t| t.id).references(|t| t.owner, users, |u| u.id, Cascade).done(), posts.define().identity(|p| p.id).references(|p| p.author, users, |u| u.id, Cascade).references(|p| p.team, teams, |t| t.id, NoAction).done()])

main! = |_args| Ok({})
