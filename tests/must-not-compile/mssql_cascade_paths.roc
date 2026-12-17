# Must not compile: a second path of foreign key actions on SQL Server (27 K7,
# 03 R542). `posts` is reached from `users` directly and through `teams`, both
# by `Cascade`: SQL Server refuses the second key (error 1785), so the schema
# list check refuses it when it is evaluated, before a server runs it.
# Control: tests/must-compile/mssql_cascade_paths.roc (one key is `NoAction`).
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
snapshot = Sql.schema_text([users.define().identity(|u| u.id).done(), teams.define().identity(|t| t.id).references(|t| t.owner, users, |u| u.id, Cascade).done(), posts.define().identity(|p| p.id).references(|p| p.author, users, |u| u.id, Cascade).references(|p| p.team, teams, |t| t.id, Cascade).done()])

main! = |_args| Ok({})
