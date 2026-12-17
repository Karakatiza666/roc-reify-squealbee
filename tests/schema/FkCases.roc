import sql.Sql
import sql.Migrate
import sql.Postgres
import sql.Sqlite
import sql.Duckdb
import sql.Mysql
import sql.Mssql

## The cases of a foreign key's options (27 K6) for tests/schema.py, in the
## form of tests/schema/SecondCases.roc:
## - an update of a referenced key that cascades or sets NULL
## - a key deferred to `COMMIT` (PostgreSQL, SQLite), violated and repaired
##   in one transaction, or left violated
## - a key that a transaction defers (PostgreSQL)
## - the plans that change `on_update` and the key's name, applied, then the
##   key's behaviour or its name in the engine's catalog
##
## DuckDB has no action but `NO ACTION`: its case is a named key that
## refuses a row.
FkCases :: [].{

	Case : { name : Str, target : Str, setup : List(Str), steps : List(Str), refused : Str, want : List(Str) }

	cases : List(FkCases.Case)
	cases = pg_cases.concat(lite_cases).concat(duck_cases).concat(my_cases).concat(ms_cases)
}

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Duck : Duckdb.Db({})

My : Mysql.Db({})

Ms : Mssql.Db({})

FkParent : { id : I64, name : Str }

FkChild : { id : I64, parent : I64 }

FkNote : { id : I64, parent ?: I64 }

parents : {} -> Sql.Table(db, FkParent)
parents = |{}| Sql.table("fk_parents")

children : {} -> Sql.Table(db, FkChild)
children = |{}| Sql.table("fk_children")

notes : {} -> Sql.Table(db, FkNote)
notes = |{}| Sql.table("fk_notes")

lines : {} -> Sql.Table(db, FkChild)
lines = |{}| Sql.table("fk_lines")

later : {} -> Sql.Table(db, FkChild)
later = |{}| Sql.table("fk_later")

## The parent's key is given, so that a case can update it.
parent_def = |{}| parents({}).define().primary_key(|p| p.id).done()

## v1 of the plans: the key with `references`.
child_plain_def = |{}| children({}).define().identity(|c| c.id).references(|c| c.parent, parents({}), |p| p.id, NoAction).done()

## v2: an update of the parent's key cascades.
child_def = |{}| children({}).define().identity(|c| c.id).references_with(|c| c.parent, parents({}), |p| p.id, { on_delete: NoAction, on_update: Cascade }).done()

## v3: the key has a name of its own.
child_named_def = |{}| children({}).define().identity(|c| c.id).references_with(|c| c.parent, parents({}), |p| p.id, { on_delete: NoAction, on_update: Cascade, name: "fk_children_parent_link" }).done()

note_def = |{}| notes({}).define().identity(|n| n.id).references_with(|n| n.?parent, parents({}), |p| p.id, { on_delete: NoAction, on_update: SetNull }).done()

line_def = |deferrable| lines({}).define().identity(|l| l.id).references_with(|l| l.parent, parents({}), |p| p.id, { on_delete: NoAction, deferrable }).done()

## The statements that make a schema, or the reason as the one line.
created : List(Sql.Defined(Sql.Db(d, c))) -> List(Str) where [d.Sql.Dialect]
created = |defs| match Sql.create(defs).to_sql() {
	Ok(steps) => steps.map(|x| x.sql)
	Err(Db(e)) => ["ERROR ${Str.inspect(e)}"]
}

## The statements of the plan from the snapshot of `before` to `after`.
planned : List(Sql.Defined(Sql.Db(d, c))), List(Sql.Defined(Sql.Db(d, c))) -> List(Str) where [d.Sql.Dialect]
planned = |before, after| match Sql.plan(Sql.schema_text(before), after) {
	Ok(p) => p.statements(KeepData).join()
	Err(_) => ["PLAN ERROR"]
}

## A case on one target.
case : Str, Str, List(Str), List(Str), List(Str) -> FkCases.Case
case = |name, target, setup, steps, want| { name, target, setup, steps, refused: "", want }

## A case whose last step the engine refuses for a foreign key.
refused : Str, Str, List(Str), List(Str) -> FkCases.Case
refused = |name, target, setup, steps| { name, target, setup, steps, refused: "fk", want: [] }

## The writes and reads, with the identifiers quoted by `q`.
Sqls : { parents : Str, update : Str, children : Str, notes : Str, read_children : Str, read_notes : Str }

sqls : (Str -> Str) -> Sqls
sqls = |q| {
	parents: "INSERT INTO ${q("fk_parents")} (${q("id")}, ${q("name")}) VALUES (1, 'a'), (2, 'b')",
	update: "UPDATE ${q("fk_parents")} SET ${q("id")} = 5 WHERE ${q("id")} = 1",
	children: "INSERT INTO ${q("fk_children")} (${q("parent")}) VALUES (1), (2)",
	notes: "INSERT INTO ${q("fk_notes")} (${q("parent")}) VALUES (1), (2)",
	read_children: "SELECT ${q("parent")} FROM ${q("fk_children")}",
	read_notes: "SELECT ${q("parent")} FROM ${q("fk_notes")}",
}

dq : Str -> Str
dq = |n| "\"${n}\""

parent_rows : List(Str)
parent_rows = ["{\"parent\":5}", "{\"parent\":2}"]

note_rows : List(Str)
note_rows = ["{\"parent\":null}", "{\"parent\":2}"]

## The checks of every engine with update actions: an update of a parent's
## key cascades to `fk_children` and sets `fk_notes` to NULL, and after the
## plan that gives `on_update` (v1 to v2) an update cascades.
updates : Str, (Str -> Str), List(Str), List(Str), List(Str) -> List(FkCases.Case)
updates = |target, q, setup, plain_setup, plan| {
	s = sqls(q)
	[
		case("fk_update_cascade", target, setup, [s.parents, s.children, s.update, s.read_children], parent_rows),
		case("fk_update_set_null", target, setup, [s.parents, s.notes, s.update, s.read_notes], note_rows),
		case("fk_plan_on_update", target, plain_setup, plan.concat([s.parents, s.children, s.update, s.read_children]), parent_rows),
	]
}

# ------------------------------------------------------------- PostgreSQL

pg_schema : List(Sql.Defined(Pg))
pg_schema = [parent_def({}), child_def({}), note_def({}), line_def(InitiallyDeferred), later({}).define().identity(|l| l.id).references_with(|l| l.parent, parents({}), |p| p.id, { on_delete: NoAction, deferrable: Deferrable }).done()]

pg_v1 : List(Sql.Defined(Pg))
pg_v1 = [parent_def({}), child_plain_def({})]

pg_v2 : List(Sql.Defined(Pg))
pg_v2 = [parent_def({}), child_def({})]

pg_v3 : List(Sql.Defined(Pg))
pg_v3 = [parent_def({}), child_named_def({})]

## The cases run in one transaction (differential.py): `SET CONSTRAINTS ALL
## IMMEDIATE` checks the deferred keys as `COMMIT` would.
pg_cases : List(FkCases.Case)
pg_cases = {
	setup = created(pg_schema)
	s = sqls(dq)
	updates("postgres", dq, setup, created(pg_v1), planned(pg_v1, pg_v2)).concat([
		case("fk_deferred_repaired", "postgres", setup, ["INSERT INTO \"fk_lines\" (\"parent\") VALUES (9)", "INSERT INTO \"fk_parents\" (\"id\", \"name\") VALUES (9, 'late')", "SET CONSTRAINTS ALL IMMEDIATE", "SELECT \"parent\" FROM \"fk_lines\""], ["{\"parent\":9}"]),
		refused("fk_deferred_violated", "postgres", setup, ["INSERT INTO \"fk_lines\" (\"parent\") VALUES (9)", "SET CONSTRAINTS ALL IMMEDIATE"]),
		case("fk_deferrable_deferred", "postgres", setup, ["SET CONSTRAINTS ALL DEFERRED", "INSERT INTO \"fk_later\" (\"parent\") VALUES (9)", "INSERT INTO \"fk_parents\" (\"id\", \"name\") VALUES (9, 'late')", "SET CONSTRAINTS ALL IMMEDIATE", "SELECT \"parent\" FROM \"fk_later\""], ["{\"parent\":9}"]),
		refused("fk_deferrable_immediate", "postgres", setup, [s.parents, "INSERT INTO \"fk_later\" (\"parent\") VALUES (9)"]),
		case("fk_plan_name", "postgres", created(pg_v2), planned(pg_v2, pg_v3).append("SELECT conname::text AS \"name\" FROM pg_constraint WHERE conrelid = 'fk_children'::regclass AND contype = 'f'"), ["{\"name\":\"fk_children_parent_link\"}"]),
	])
}

# ----------------------------------------------------------------- SQLite

lite_schema : List(Sql.Defined(Lite))
lite_schema = [parent_def({}), child_def({}), note_def({}), line_def(InitiallyDeferred)]

lite_v1 : List(Sql.Defined(Lite))
lite_v1 = [parent_def({}), child_plain_def({})]

lite_v2 : List(Sql.Defined(Lite))
lite_v2 = [parent_def({}), child_def({})]

lite_v3 : List(Sql.Defined(Lite))
lite_v3 = [parent_def({}), child_named_def({})]

## A plan of SQLite rebuilds `fk_children`, and then the runner swaps the tables.
lite_rebuilt : List(Sql.Defined(Lite)), List(Sql.Defined(Lite)) -> List(Str)
lite_rebuilt = |before, after| planned(before, after).concat(Migrate.swap("fk_children"))

## SQLite checks a deferred key at `COMMIT`.
lite_cases : List(FkCases.Case)
lite_cases = {
	setup = created(lite_schema)
	updates("sqlite", dq, setup, created(lite_v1), lite_rebuilt(lite_v1, lite_v2)).concat([
		case("fk_deferred_repaired", "sqlite", setup, ["BEGIN", "INSERT INTO \"fk_lines\" (\"parent\") VALUES (9)", "INSERT INTO \"fk_parents\" (\"id\", \"name\") VALUES (9, 'late')", "COMMIT", "SELECT \"parent\" FROM \"fk_lines\""], ["{\"parent\":9}"]),
		refused("fk_deferred_violated", "sqlite", setup, ["BEGIN", "INSERT INTO \"fk_lines\" (\"parent\") VALUES (9)", "COMMIT"]),
		case("fk_plan_name", "sqlite", created(lite_v2), lite_rebuilt(lite_v2, lite_v3).append("SELECT \"name\" FROM sqlite_schema WHERE \"sql\" LIKE '%\"fk_children_parent_link\"%'"), ["{\"name\":\"fk_children\"}"]),
	])
}

# ----------------------------------------------------------------- DuckDB

duck_schema : List(Sql.Defined(Duck))
duck_schema = [parent_def({}), lines({}).define().identity(|l| l.id).references_with(|l| l.parent, parents({}), |p| p.id, { on_delete: Restrict, on_update: Restrict, name: "fk_lines_parent_link" }).done()]

duck_cases : List(FkCases.Case)
duck_cases = [
	refused("fk_named_refuses", "duckdb", created(duck_schema), ["INSERT INTO \"fk_lines\" (\"parent\") VALUES (9)"]),
]

# ------------------------------------------------------------------ MySQL

my_schema : List(Sql.Defined(My))
my_schema = [parent_def({}), child_def({}), note_def({}), line_def(NotDeferrable)]

my_v1 : List(Sql.Defined(My))
my_v1 = [parent_def({}), child_plain_def({})]

my_v2 : List(Sql.Defined(My))
my_v2 = [parent_def({}), child_def({})]

my_v3 : List(Sql.Defined(My))
my_v3 = [parent_def({}), child_named_def({})]

bq : Str -> Str
bq = |n| "`${n}`"

## MySQL renames no foreign key: the plan drops it and adds it with its name.
my_cases : List(FkCases.Case)
my_cases = {
	setup = created(my_schema)
	s = sqls(bq)
	updates("mysql", bq, setup, created(my_v1), planned(my_v1, my_v2)).concat([
		refused("fk_update_no_action", "mysql", setup, [s.parents, "INSERT INTO `fk_lines` (`parent`) VALUES (1)", s.update]),
		case("fk_plan_name", "mysql", created(my_v2), planned(my_v2, my_v3).append("SELECT CONSTRAINT_NAME AS `name` FROM information_schema.REFERENTIAL_CONSTRAINTS WHERE CONSTRAINT_SCHEMA = DATABASE() AND TABLE_NAME = 'fk_children'"), ["{\"name\":\"fk_children_parent_link\"}"]),
	])
}

# ------------------------------------------------------------- SQL Server

ms_schema : List(Sql.Defined(Ms))
ms_schema = [parent_def({}), child_def({}), note_def({}), line_def(NotDeferrable)]

ms_v1 : List(Sql.Defined(Ms))
ms_v1 = [parent_def({}), child_plain_def({})]

ms_v2 : List(Sql.Defined(Ms))
ms_v2 = [parent_def({}), child_def({})]

ms_v3 : List(Sql.Defined(Ms))
ms_v3 = [parent_def({}), child_named_def({})]

sq : Str -> Str
sq = |n| "[${n}]"

## SQL Server renames the key (`sp_rename`).
ms_cases : List(FkCases.Case)
ms_cases = {
	setup = created(ms_schema)
	s = sqls(sq)
	updates("mssql", sq, setup, created(ms_v1), planned(ms_v1, ms_v2)).concat([
		refused("fk_update_no_action", "mssql", setup, [s.parents, "INSERT INTO [fk_lines] ([parent]) VALUES (1)", s.update]),
		case("fk_plan_name", "mssql", created(ms_v2), planned(ms_v2, ms_v3).append("SELECT [name] FROM sys.foreign_keys WHERE parent_object_id = OBJECT_ID(N'fk_children')"), ["{\"name\":\"fk_children_parent_link\"}"]),
		case("fk_paths_delete", "mssql", created(ms_paths), ms_paths_rows.append("DELETE FROM [paths_users] WHERE [id] = 1").append("SELECT (SELECT COUNT(*) FROM [paths_teams]) AS [teams], (SELECT COUNT(*) FROM [paths_posts]) AS [posts]"), ["{\"teams\":0,\"posts\":0}"]),
		case("fk_paths_update", "mssql", created(ms_paths), ms_paths_rows.append("UPDATE [paths_users] SET [id] = 5 WHERE [id] = 1").append("SELECT [author] FROM [paths_posts]"), ["{\"author\":5}"]),
	])
}

# What SQL Server takes at the edge of error 1785 (27 K7, 03 R542): `paths_posts`
# is reached from `paths_users` by a path of delete actions (through
# `paths_teams`) and by update actions (directly, and by `paths_teams`'
# owner), which the schema list check takes and the engine creates.
PathsUser : { id : I64, name : Str }

PathsTeam : { id : I64, owner : I64 }

PathsPost : { id : I64, author : I64, team : I64 }

paths_users : {} -> Sql.Table(db, PathsUser)
paths_users = |{}| Sql.table("paths_users")

paths_teams : {} -> Sql.Table(db, PathsTeam)
paths_teams = |{}| Sql.table("paths_teams")

paths_posts : {} -> Sql.Table(db, PathsPost)
paths_posts = |{}| Sql.table("paths_posts")

ms_paths : List(Sql.Defined(Ms))
ms_paths = [
	paths_users({}).define().primary_key(|u| u.id).done(),
	paths_teams({}).define().primary_key(|t| t.id).references_with(|t| t.owner, paths_users({}), |u| u.id, { on_delete: Cascade, on_update: Cascade }).done(),
	paths_posts({}).define().identity(|p| p.id).references_with(|p| p.author, paths_users({}), |u| u.id, { on_delete: NoAction, on_update: Cascade }).references_with(|p| p.team, paths_teams({}), |t| t.id, { on_delete: Cascade }).done(),
]

ms_paths_rows : List(Str)
ms_paths_rows = ["INSERT INTO [paths_users] ([id], [name]) VALUES (1, 'a')", "INSERT INTO [paths_teams] ([id], [owner]) VALUES (1, 1)", "INSERT INTO [paths_posts] ([author], [team]) VALUES (1, 1)"]
