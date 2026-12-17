import sql.Dialect
import sql.Schema
import sql.Postgres
import sql.Mssql

## SQL Server's second path of foreign key actions (27 K7, 03 R542): what
## `Schema.text` says of lists of tables checked for SQL Server, and of the
## same lists checked for PostgreSQL, which takes them. The tables are drafts
## of the row `Node`; each has the foreign keys of its links. The expects
## are at the end.
CascadePaths :: [].{

	## The lists that SQL Server refuses.
	lists : List(List((Str, List(Link))))
	lists = [two_paths_delete, two_paths_update, parallel_keys, self_delete, self_update, cycle]
}

Node : { id : I64, a : I64, b : I64, n ?: I64 }

node_row : Code.Proxy(Node)
node_row = Code.proxy()

Action : [NoAction, Restrict, Cascade, SetNull, SetDefault]

## A foreign key of a table: its column, the table it references and its actions.
Link : { column : Str, parent : Str, on_delete : Action, on_update : Action }

## A key from `column` to `parent` that deletes with `on_delete` and updates with `NoAction`.
on_delete : Str, Str, Action -> Link
on_delete = |column, parent, action| { column, parent, on_delete: action, on_update: NoAction }

## A key from `column` to `parent` that updates with `on_update` and deletes with `NoAction`.
on_update : Str, Str, Action -> Link
on_update = |column, parent, action| { column, parent, on_delete: NoAction, on_update: action }

## The error of the schema list of the tables `(name, links)` on `spec`, or "" when the list is taken.
refusal : Dialect.Spec, List((Str, List(Link))) -> Str
refusal = |spec, tables| {
	checked = tables.map(|(name, links)| Schema.table({ ..Schema.draft("", name, Code.ty_of(node_row)), identity: ["id"], refs: links.map(ref_of) }, [], spec, []))
	match checked.keep_oks(|t| t) {
		made if made.len() == tables.len() =>
			match Schema.text(made) {
				Ok(_) => ""
				Err(why) => why
			}
		_ => "a definition is refused"
	}
}

ref_of : Link -> Schema.Ref
ref_of = |l| { columns: [l.column], types: [I64], schema: "", table: l.parent, ref_columns: ["id"], ref_types: [I64], on_delete: l.on_delete, on_update: l.on_update, deferrable: NotDeferrable, name: "" }

## `users` is referenced by `posts.a` and by `teams.a`, and `teams` by `posts.b`:
## two paths from `users` to `posts`, one direct and one through `teams`.
two_paths : Action -> List((Str, List(Link)))
two_paths = |action| [("users", []), ("teams", [on_delete("a", "users", Cascade)]), ("posts", [on_delete("a", "users", Cascade), on_delete("n", "teams", action)])]

two_paths_delete : List((Str, List(Link)))
two_paths_delete = two_paths(Cascade)

two_paths_update : List((Str, List(Link)))
two_paths_update = [("users", []), ("teams", [on_update("a", "users", Cascade)]), ("posts", [on_update("a", "users", Cascade), on_update("b", "teams", Cascade)])]

parallel_keys : List((Str, List(Link)))
parallel_keys = [("users", []), ("posts", [on_update("a", "users", Cascade), on_update("b", "users", Cascade)])]

self_delete : List((Str, List(Link)))
self_delete = [("nodes", [on_delete("a", "nodes", Cascade)])]

self_update : List((Str, List(Link)))
self_update = [("nodes", [on_update("a", "nodes", Cascade)])]

cycle : List((Str, List(Link)))
cycle = [("ping", [on_delete("a", "pong", Cascade)]), ("pong", [on_delete("a", "ping", Cascade)])]

# Two paths of delete actions: the second key is refused, and each action
# that changes the child counts.
expect refusal(Mssql.spec, two_paths_delete) == "on SQL Server, the foreign keys `posts_n_fkey` and `posts_a_fkey` make two paths of `on_delete` actions from `users` to `posts` (`users` → `teams` → `posts`; `users` → `posts`): SQL Server refuses the second one (error 1785); make one foreign key on these paths `NoAction` and do that action in the app"
expect refusal(Mssql.spec, two_paths(SetNull)).contains("make two paths of `on_delete` actions")
expect refusal(Mssql.spec, two_paths(SetDefault)).contains("make two paths of `on_delete` actions")
expect refusal(Mssql.spec, two_paths(NoAction)) == ""
expect refusal(Mssql.spec, two_paths(Restrict)) == ""

# The same for update actions, in a graph of their own.
expect refusal(Mssql.spec, two_paths_update).contains("make two paths of `on_update` actions from `users` to `posts`")

# Two keys between one pair of tables are two paths.
expect refusal(Mssql.spec, parallel_keys).contains("the foreign keys `posts_a_fkey` and `posts_b_fkey` make two paths of `on_update` actions from `users` to `posts` (`users` → `posts`; `users` → `posts`)")

# SQL Server counts a delete path and an update path apart (probe of 27 WP4, SQL Server 2022): a path of each kind to one table is taken, also
# when one table has both actions on one key.
expect
	refusal(Mssql.spec, [("users", []), ("teams", [on_update("a", "users", Cascade)]), ("posts", [on_delete("a", "users", Cascade), on_update("b", "teams", Cascade)])]) == ""
expect
	refusal(Mssql.spec, [("users", []), ("posts", [on_delete("a", "users", Cascade), on_update("b", "users", Cascade)])]) == ""
expect
	refusal(Mssql.spec, [("users", []), ("teams", [on_delete("a", "users", Cascade)]), ("posts", [on_update("a", "users", Cascade), on_delete("b", "teams", Cascade)])]) == ""

# A self-reference is a cycle, and so is a ring of tables.
expect refusal(Mssql.spec, self_delete) == "on SQL Server, the foreign keys `nodes_a_fkey` make a cycle of `on_delete` actions (`nodes` → `nodes`): SQL Server refuses the last one (error 1785); make one of them `NoAction` and do that action in the app"
expect refusal(Mssql.spec, self_update).contains("make a cycle of `on_update` actions (`nodes` → `nodes`)")
expect refusal(Mssql.spec, cycle) == "on SQL Server, the foreign keys `ping_a_fkey`, `pong_a_fkey` make a cycle of `on_delete` actions (`pong` → `ping` → `pong`): SQL Server refuses the last one (error 1785); make one of them `NoAction` and do that action in the app"
expect refusal(Mssql.spec, [("nodes", [on_delete("a", "nodes", NoAction)])]) == ""
expect refusal(Mssql.spec, [("nodes", [on_update("a", "nodes", Restrict)])]) == ""

# A cycle that the walk meets after another table: `users` is no part of the ring.
expect refusal(Mssql.spec, [("users", []), ("ping", [on_delete("a", "users", Cascade), on_delete("b", "pong", Cascade)]), ("pong", [on_delete("a", "ping", Cascade)])]).contains("a cycle of `on_delete` actions (`ping` → `pong` → `ping`)")

# PostgreSQL takes every one of them.
expect CascadePaths.lists.drop_if(|tables| tables == cycle).all(|tables| refusal(Postgres.spec, tables) == "")

# A ring of tables is refused on every dialect, since no order creates each after the tables it references; SQL Server says the cascade first.
expect refusal(Postgres.spec, cycle).contains("reference each other in a cycle")
expect refusal(Mssql.spec, two_paths_delete) != ""
