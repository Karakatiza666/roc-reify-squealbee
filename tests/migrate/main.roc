# Migrations with no server (05 §13 "Migration logic", ported from
# roc-reify-surrealdb's tests/MigrateTest.roc): what a plan writes for each
# dialect across a sequence of schema versions (the golden file
# tests/expected/migrate_plans.txt holds every file and snapshot), the snapshot
# check, the file format, and what the runner decides from a history.
#
# The versions are the ones that tests/e2e/Migrations.roc applies to
# PostgreSQL 15 and SQLite: v1 two tables; v2 a new table, a column with a
# default and a nullable column; v3 a dropped column and a renamed one; v4 a
# type change (a SQLite rebuild); v5 an index added and one dropped; v6
# foreign keys changed; v7 a NOT NULL column with no default (an edit); v8 a
# dropped table; v9 two tables renamed, a parent and its child (03 R46); v10 a
# NOT NULL column with no default dropped from the schema and kept (03 R47).
# DuckDB (12.2) plans the same versions with `NO ACTION` for the foreign key
# actions it does not have: most of its changes copy a table (03 R132), and a
# referenced table's copy asks for the section by hand. Its own versions, which
# it applies, are those of `Migrations.run_duck!`.
# MySQL (12.3) plans the same versions: one statement per section (03 R117),
# one MODIFY COLUMN per changed column (03 R141), backtick identifiers (03 R140).
# SQL Server (12.4) plans the same versions in place: ALTER COLUMN, sp_rename,
# named defaults, identity as a sequence (19 G36, G49).
# Run: roc tests/migrate/main.roc
app [] { sql: "../../src/internal.roc" }

import sql.Dialect
import sql.Sql
import sql.Postgres
import sql.Sqlite
import sql.Duckdb
import sql.Mysql
import sql.Mssql
import sql.Migrate
import sql.Schema
import ForeignKeys
import CascadePaths

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Duck : Duckdb.Db({})

My : Mysql.Db({})

Ms : Mssql.Db({})

User1 : { id : I64, name : Str, email : Str }

User2 : { id : I64, name : Str, email : Str, active : Bool }

User7 : { id : I64, name : Str, email : Str, active : Bool, rank : I64 }

## v11 and v12: a nullable column with a `unique_index` (03 R192).
Member11 : { id : I64, name : Str, email : Str, active : Bool, phone ?: Str }

Post1 : { id : I64, author : I64, title : Str, score : I32 }

Post2 : { id : I64, author : I64, title : Str, score : I32, note ?: Str }

Post3 : { id : I64, author : I64, headline : Str, score : I32 }

Post4 : { id : I64, author : I64, headline : Str, score : I64 }

Post6 : { id : I64, author : I64, headline : Str, score : I64, reviewer ?: I64 }

Tag : { post : I64, label : Str }

users1 : {} -> Sql.Table(db, User1)
users1 = |{}| Sql.table("users")

users2 : {} -> Sql.Table(db, User2)
users2 = |{}| Sql.table("users")

users7 : {} -> Sql.Table(db, User7)
users7 = |{}| Sql.table("users")

posts1 : {} -> Sql.Table(db, Post1)
posts1 = |{}| Sql.table("posts")

posts2 : {} -> Sql.Table(db, Post2)
posts2 = |{}| Sql.table("posts")

posts3 : {} -> Sql.Table(db, Post3)
posts3 = |{}| Sql.table("posts")

posts4 : {} -> Sql.Table(db, Post4)
posts4 = |{}| Sql.table("posts")

posts6 : {} -> Sql.Table(db, Post6)
posts6 = |{}| Sql.table("posts")

tags : {} -> Sql.Table(db, Tag)
tags = |{}| Sql.table("tags")

members9 : {} -> Sql.Table(db, User7)
members9 = |{}| Sql.table("members")

members10 : {} -> Sql.Table(db, User2)
members10 = |{}| Sql.table("members")

members11 : {} -> Sql.Table(db, Member11)
members11 = |{}| Sql.table("members")

articles9 : {} -> Sql.Table(db, Post6)
articles9 = |{}| Sql.table("articles")

## The foreign key actions of the versions. DuckDB has only `NO ACTION` and
## `RESTRICT` (19 G38), so its versions write `NoAction` for the others.
Fk : { cascade : [NoAction, Restrict, Cascade, SetNull, SetDefault], set_null : [NoAction, Restrict, Cascade, SetNull, SetDefault], restrict : [NoAction, Restrict, Cascade, SetNull, SetDefault] }

full_fk : Fk
full_fk = { cascade: Cascade, set_null: SetNull, restrict: Restrict }

duck_fk : Fk
duck_fk = { cascade: NoAction, set_null: NoAction, restrict: Restrict }

user1_def = |{}| users1({}).define().identity(|u| u.id).unique(|u| u.email).done()

user2_def = |{}| users2({}).define().identity(|u| u.id).unique(|u| u.email).default(|u| u.active, Bool.True).done()

user5_def = |{}| users2({}).define().identity(|u| u.id).unique(|u| u.email).default(|u| u.active, Bool.True).index(|u| u.name).done()

user7_def = |{}| users7({}).define().identity(|u| u.id).unique(|u| u.email).default(|u| u.active, Bool.True).index(|u| u.name).done()

post1_def = |fk| posts1({}).define().identity(|p| p.id).references(|p| p.author, users1({}), |u| u.id, fk.cascade).check("posts_score_positive", |p| p.score >= 0).index(|p| p.author).done()

post2_def = |fk| posts2({}).define().identity(|p| p.id).references(|p| p.author, users2({}), |u| u.id, fk.cascade).check("posts_score_positive", |p| p.score >= 0).index(|p| p.author).done()

post3_def = |fk| posts3({}).define().identity(|p| p.id).references(|p| p.author, users2({}), |u| u.id, fk.cascade).check("posts_score_positive", |p| p.score >= 0).index(|p| p.author).done()

post4_def = |fk| posts4({}).define().identity(|p| p.id).references(|p| p.author, users2({}), |u| u.id, fk.cascade).check("posts_score_positive", |p| p.score >= 0).index(|p| p.author).done()

post5_def = |fk| posts4({}).define().identity(|p| p.id).references(|p| p.author, users2({}), |u| u.id, fk.cascade).check("posts_score_positive", |p| p.score >= 0).done()

post6_def = |fk| posts6({}).define().identity(|p| p.id).references(|p| p.author, users2({}), |u| u.id, fk.restrict).references(|p| p.?reviewer, users2({}), |u| u.id, fk.set_null).check("posts_score_positive", |p| p.score >= 0).done()

post7_def = |fk| posts6({}).define().identity(|p| p.id).references(|p| p.author, users7({}), |u| u.id, fk.restrict).references(|p| p.?reviewer, users7({}), |u| u.id, fk.set_null).check("posts_score_positive", |p| p.score >= 0).done()

member9_def = |{}| members9({}).define().identity(|u| u.id).unique(|u| u.email).default(|u| u.active, Bool.True).index(|u| u.name).done()

member10_def = |{}| members10({}).define().identity(|u| u.id).unique(|u| u.email).default(|u| u.active, Bool.True).index(|u| u.name).done()

article9_def = |fk| articles9({}).define().identity(|p| p.id).references(|p| p.author, members9({}), |u| u.id, fk.restrict).references(|p| p.?reviewer, members9({}), |u| u.id, fk.set_null).check("articles_score_positive", |p| p.score >= 0).done()

article10_def = |fk| articles9({}).define().identity(|p| p.id).references(|p| p.author, members10({}), |u| u.id, fk.restrict).references(|p| p.?reviewer, members10({}), |u| u.id, fk.set_null).check("articles_score_positive", |p| p.score >= 0).done()

## v11: a new nullable column with a `unique_index` (03 R192): on SQL Server
## a filtered index.
member11_def = |{}| members11({}).define().identity(|u| u.id).unique(|u| u.email).default(|u| u.active, Bool.True).index(|u| u.name).unique_index(|u| u.?phone).done()

## v12: the `unique_index` of `phone` becomes a plain index, and the unique
## key `email` a `unique_index` of the same name: the constraint is dropped
## before the index is made.
member12_def = |{}| members11({}).define().identity(|u| u.id).unique_index(|u| u.email).default(|u| u.active, Bool.True).index(|u| u.name).index(|u| u.?phone).done()

article11_def = |fk| articles9({}).define().identity(|p| p.id).references(|p| p.author, members11({}), |u| u.id, fk.restrict).references(|p| p.?reviewer, members11({}), |u| u.id, fk.set_null).check("articles_score_positive", |p| p.score >= 0).done()

tag_def = |fk| tags({}).define().primary_key(|t| (t.post, t.label)).references(|t| t.post, posts2({}), |p| p.id, fk.cascade).done()

pg_versions : List(List(Sql.Defined(Pg)))
pg_versions = [
	[user1_def({}), post1_def(full_fk)],
	[user2_def({}), post2_def(full_fk), tag_def(full_fk)],
	[user2_def({}), post3_def(full_fk), tag_def(full_fk)],
	[user2_def({}), post4_def(full_fk), tag_def(full_fk)],
	[user5_def({}), post5_def(full_fk), tag_def(full_fk)],
	[user5_def({}), post6_def(full_fk), tag_def(full_fk)],
	[user7_def({}), post7_def(full_fk), tag_def(full_fk)],
	[user7_def({}), post7_def(full_fk)],
	[member9_def({}), article9_def(full_fk)],
	[member10_def({}), article10_def(full_fk)],
	[member11_def({}), article11_def(full_fk)],
	[member12_def({}), article11_def(full_fk)],
]

lite_versions : List(List(Sql.Defined(Lite)))
lite_versions = [
	[user1_def({}), post1_def(full_fk)],
	[user2_def({}), post2_def(full_fk), tag_def(full_fk)],
	[user2_def({}), post3_def(full_fk), tag_def(full_fk)],
	[user2_def({}), post4_def(full_fk), tag_def(full_fk)],
	[user5_def({}), post5_def(full_fk), tag_def(full_fk)],
	[user5_def({}), post6_def(full_fk), tag_def(full_fk)],
	[user7_def({}), post7_def(full_fk), tag_def(full_fk)],
	[user7_def({}), post7_def(full_fk)],
	[member9_def({}), article9_def(full_fk)],
	[member10_def({}), article10_def(full_fk)],
	[member11_def({}), article11_def(full_fk)],
	[member12_def({}), article11_def(full_fk)],
]

duck_versions : List(List(Sql.Defined(Duck)))
duck_versions = [
	[user1_def({}), post1_def(duck_fk)],
	[user2_def({}), post2_def(duck_fk), tag_def(duck_fk)],
	[user2_def({}), post3_def(duck_fk), tag_def(duck_fk)],
	[user2_def({}), post4_def(duck_fk), tag_def(duck_fk)],
	[user5_def({}), post5_def(duck_fk), tag_def(duck_fk)],
	[user5_def({}), post6_def(duck_fk), tag_def(duck_fk)],
	[user7_def({}), post7_def(duck_fk), tag_def(duck_fk)],
	[user7_def({}), post7_def(duck_fk)],
	[member9_def({}), article9_def(duck_fk)],
	[member10_def({}), article10_def(duck_fk)],
	[member11_def({}), article11_def(duck_fk)],
	[member12_def({}), article11_def(duck_fk)],
]

my_versions : List(List(Sql.Defined(My)))
my_versions = [
	[user1_def({}), post1_def(full_fk)],
	[user2_def({}), post2_def(full_fk), tag_def(full_fk)],
	[user2_def({}), post3_def(full_fk), tag_def(full_fk)],
	[user2_def({}), post4_def(full_fk), tag_def(full_fk)],
	[user5_def({}), post5_def(full_fk), tag_def(full_fk)],
	[user5_def({}), post6_def(full_fk), tag_def(full_fk)],
	[user7_def({}), post7_def(full_fk), tag_def(full_fk)],
	[user7_def({}), post7_def(full_fk)],
	[member9_def({}), article9_def(full_fk)],
	[member10_def({}), article10_def(full_fk)],
	[member11_def({}), article11_def(full_fk)],
	[member12_def({}), article11_def(full_fk)],
]

ms_versions : List(List(Sql.Defined(Ms)))
ms_versions = [
	[user1_def({}), post1_def(full_fk)],
	[user2_def({}), post2_def(full_fk), tag_def(full_fk)],
	[user2_def({}), post3_def(full_fk), tag_def(full_fk)],
	[user2_def({}), post4_def(full_fk), tag_def(full_fk)],
	[user5_def({}), post5_def(full_fk), tag_def(full_fk)],
	[user5_def({}), post6_def(full_fk), tag_def(full_fk)],
	[user7_def({}), post7_def(full_fk), tag_def(full_fk)],
	[user7_def({}), post7_def(full_fk)],
	[member9_def({}), article9_def(full_fk)],
	[member10_def({}), article10_def(full_fk)],
	[member11_def({}), article11_def(full_fk)],
	[member12_def({}), article11_def(full_fk)],
]

## The mode and the renames of the plan to each version.
Step : { name : Str, mode : [KeepData, DropData], renames : List((Str, Str, Str)), tables : List((Str, Str)) }

steps : List(Step)
steps = [
	{ name: "0001_init", mode: KeepData, renames: [], tables: [] },
	{ name: "0002_tags_active_note", mode: KeepData, renames: [], tables: [] },
	{ name: "0003_drop_note_rename_title", mode: DropData, renames: [("posts", "title", "headline")], tables: [] },
	{ name: "0004_score_i64", mode: KeepData, renames: [], tables: [] },
	{ name: "0005_indexes", mode: KeepData, renames: [], tables: [] },
	{ name: "0006_foreign_keys", mode: KeepData, renames: [], tables: [] },
	{ name: "0007_rank", mode: KeepData, renames: [], tables: [] },
	{ name: "0008_drop_tags", mode: DropData, renames: [], tables: [] },
	{ name: "0009_rename_tables", mode: KeepData, renames: [], tables: [("users", "members"), ("posts", "articles")] },
	{ name: "0010_keep_rank", mode: KeepData, renames: [], tables: [] },
	{ name: "0011_unique_index", mode: KeepData, renames: [], tables: [] },
	{ name: "0012_unique_to_index", mode: KeepData, renames: [], tables: [] },
]

## Each file and snapshot of the sequence, as text.
sequence : Str, List(List(Sql.Defined(Sql.Db(d, c)))) -> Try(Str, Str) where [d.Sql.Dialect]
sequence = |title, versions| sequence_of(title, steps, versions)

## As `sequence`, with the steps given.
sequence_of : Str, List(Step), List(List(Sql.Defined(Sql.Db(d, c)))) -> Try(Str, Str) where [d.Sql.Dialect]
sequence_of = |title, the_steps, versions| sequence_from(title, "", the_steps, versions)

## As `sequence_of`, from the snapshot `start`.
sequence_from : Str, Str, List(Step), List(List(Sql.Defined(Sql.Db(d, c)))) -> Try(Str, Str) where [d.Sql.Dialect]
sequence_from = |title, start, the_steps, versions| {
	var $snapshot = start
	var $out = "######## ${title}\n"
	for (schema, i) in versions.map_with_index(|v, i| (v, i)) {
		step = the_steps.get(i) ?? { name: "?", mode: KeepData, renames: [], tables: [] }
		planned = Sql.plan($snapshot, schema).map_err(|Db(e)| Str.inspect(e))?
		first = step.tables.fold_try(planned, |acc, (a, b)| acc.renaming_table(a, b)).map_err(|Db(e)| Str.inspect(e))?
		p = step.renames.fold_try(first, |acc, (t, a, b)| acc.renaming(t, a, b)).map_err(|Db(e)| Str.inspect(e))?
		text = p.to_file(step.name, step.mode)
		$snapshot = p.snapshot(step.mode)
		checked = match Sql.check($snapshot, schema) {
			Ok(r) => "ok, kept: ${Str.join_with(r.pending_drops, ", ")}"
			Err(Db(e)) => "FAIL ${Str.inspect(e)}"
		}
		parsed = match Sql.migration(step.name, text) {
			Ok(m) => "parsed, ${m.sections().to_str()} sections"
			Err(Db(Migration({ problem: Edit, .. }))) => "refused until edited"
			Err(Db(e)) => "FAIL ${Str.inspect(e)}"
		}
		$out = $out.concat("# ${step.name} (${Str.inspect(step.mode)}): ${parsed}; check after: ${checked}\n${text}# snapshot\n${$snapshot}")
	}
	Ok($out)
}

# ------------------------------------------------------------- the clock

# `Def.default_now` (G4): a NOT NULL column with the clock as its default,
# added to a table that has rows. It is `ADD COLUMN .. DEFAULT (<clock>)` in
# place, but on SQLite, whose `ADD COLUMN` takes a constant default only: a
# rebuild, which copies the rows and lets the new column take its default.
Stamp0 : { id : I64, note : Str }

Stamp : { id : I64, note : Str, at : Sql.Timestamp }

stamps0 : {} -> Sql.Table(db, Stamp0)
stamps0 = |{}| Sql.table("stamps")

stamps : {} -> Sql.Table(db, Stamp)
stamps = |{}| Sql.table("stamps")

clock_versions = |{}| [[stamps0({}).define().identity(|x| x.id).done()], [stamps({}).define().identity(|x| x.id).default_now(|x| x.at).done()]]

clock_steps : List(Step)
clock_steps = [
	{ name: "0001_stamps", mode: KeepData, renames: [], tables: [] },
	{ name: "0002_stamped_at", mode: KeepData, renames: [], tables: [] },
]

pg_clock : List(List(Sql.Defined(Pg)))
pg_clock = clock_versions({})

lite_clock : List(List(Sql.Defined(Lite)))
lite_clock = clock_versions({})

duck_clock : List(List(Sql.Defined(Duck)))
duck_clock = clock_versions({})

my_clock : List(List(Sql.Defined(My)))
my_clock = clock_versions({})

ms_clock : List(List(Sql.Defined(Ms)))
ms_clock = clock_versions({})

## The clock column's plan on every dialect, after the generic versions.
clock_plans : {} -> Try(Str, Str)
clock_plans = |{}| {
	a = sequence_of("postgres clock", clock_steps, pg_clock)?
	b = sequence_of("sqlite clock", clock_steps, lite_clock)?
	c = sequence_of("duckdb clock", clock_steps, duck_clock)?
	d = sequence_of("mysql clock", clock_steps, my_clock)?
	e = sequence_of("mssql clock", clock_steps, ms_clock)?
	f = sequence_of("postgres varchar", varchar_steps, pg_varchar)?
	g = sequence_of("sqlite varchar", varchar_steps, lite_varchar)?
	h = sequence_of("duckdb varchar", varchar_steps, duck_varchar)?
	i = sequence_of("mysql varchar", varchar_steps, my_varchar)?
	j = sequence_of("mssql varchar", varchar_steps, ms_varchar)?
	Ok(Str.join_with([a, b, c, d, e, f, g, h, i, j, generated_plans({})?, key_type_plans({})?], ""))
}

# ------------------------------------------------------------- generated values

# `Def.default_uuid` (K3), `Def.identity_never_reused` and an `I32` identity
# (K4): a new column with a new UUID as its default, the identity made
# `AUTOINCREMENT` (a rebuild on SQLite, nothing elsewhere), and the identity
# narrowed from `I64` to `I32`.
Gen0 : { id : I64, n : I32 }

Gen1 : { id : I64, n : I32, secret : Sql.Uuid }

Gen2 : { id : I32, n : I32, secret : Sql.Uuid }

gens0 : {} -> Sql.Table(db, Gen0)
gens0 = |{}| Sql.table("gens")

gens1 : {} -> Sql.Table(db, Gen1)
gens1 = |{}| Sql.table("gens")

gens2 : {} -> Sql.Table(db, Gen2)
gens2 = |{}| Sql.table("gens")

generated_versions = |{}| [
	[gens0({}).define().identity(|x| x.id).done()],
	[gens1({}).define().identity(|x| x.id).default_uuid(|x| x.secret).done()],
	[gens1({}).define().identity_never_reused(|x| x.id).default_uuid(|x| x.secret).done()],
	[gens2({}).define().identity_never_reused(|x| x.id).default_uuid(|x| x.secret).done()],
]

generated_steps : List(Step)
generated_steps = [
	{ name: "0001_gens", mode: KeepData, renames: [], tables: [] },
	{ name: "0002_secret_new_uuid", mode: KeepData, renames: [], tables: [] },
	{ name: "0003_id_never_reused", mode: KeepData, renames: [], tables: [] },
	{ name: "0004_id_i32", mode: KeepData, renames: [], tables: [] },
]

pg_generated : List(List(Sql.Defined(Pg)))
pg_generated = generated_versions({})

lite_generated : List(List(Sql.Defined(Lite)))
lite_generated = generated_versions({})

duck_generated : List(List(Sql.Defined(Duck)))
duck_generated = generated_versions({})

my_generated : List(List(Sql.Defined(My)))
my_generated = generated_versions({})

ms_generated : List(List(Sql.Defined(Ms)))
ms_generated = generated_versions({})

generated_plans : {} -> Try(Str, Str)
generated_plans = |{}| {
	a = sequence_of("postgres generated", generated_steps, pg_generated)?
	b = sequence_of("sqlite generated", generated_steps, lite_generated)?
	c = sequence_of("duckdb generated", generated_steps, duck_generated)?
	d = sequence_of("mysql generated", generated_steps, my_generated)?
	e = sequence_of("mssql generated", generated_steps, ms_generated)?
	Ok(Str.join_with([a, b, c, d, e], ""))
}

# ------------------------------------------------------------- keys that change type

# The type of a primary key, a unique key and a foreign key column changes from
# `I64` to `I32` (27 F-27.W6.8): SQL Server refuses to alter a column that a key
# or an index reads (error 5074), and MySQL one that a foreign key reads (3780).
# Their plans drop the keys and the foreign keys on the columns first and make
# them again after the columns changed.
Owner0 : { id : I64, code : I64, note : Str }

Owner1 : { id : I32, code : I32, note : Str }

Item0 : { id : I64, owner : I64 }

Item1 : { id : I64, owner : I32 }

owners0 : {} -> Sql.Table(db, Owner0)
owners0 = |{}| Sql.table("owners")

owners1 : {} -> Sql.Table(db, Owner1)
owners1 = |{}| Sql.table("owners")

items0 : {} -> Sql.Table(db, Item0)
items0 = |{}| Sql.table("items")

items1 : {} -> Sql.Table(db, Item1)
items1 = |{}| Sql.table("items")

key_type_versions = |fk| [
	[
		owners0({}).define().primary_key(|x| x.id).unique(|x| x.code).done(),
		items0({}).define().identity(|x| x.id).references(|x| x.owner, owners0({}), |o| o.id, fk.cascade).done(),
	],
	[
		owners1({}).define().primary_key(|x| x.id).unique(|x| x.code).done(),
		items1({}).define().identity(|x| x.id).references(|x| x.owner, owners1({}), |o| o.id, fk.cascade).done(),
	],
]

key_type_steps : List(Step)
key_type_steps = [
	{ name: "0001_owners_items", mode: KeepData, renames: [], tables: [] },
	{ name: "0002_keys_i32", mode: KeepData, renames: [], tables: [] },
]

pg_key_types : List(List(Sql.Defined(Pg)))
pg_key_types = key_type_versions(full_fk)

lite_key_types : List(List(Sql.Defined(Lite)))
lite_key_types = key_type_versions(full_fk)

duck_key_types : List(List(Sql.Defined(Duck)))
duck_key_types = key_type_versions(duck_fk)

my_key_types : List(List(Sql.Defined(My)))
my_key_types = key_type_versions(full_fk)

ms_key_types : List(List(Sql.Defined(Ms)))
ms_key_types = key_type_versions(full_fk)

key_type_plans : {} -> Try(Str, Str)
key_type_plans = |{}| {
	a = sequence_of("postgres key types", key_type_steps, pg_key_types)?
	b = sequence_of("sqlite key types", key_type_steps, lite_key_types)?
	c = sequence_of("duckdb key types", key_type_steps, duck_key_types)?
	d = sequence_of("mysql key types", key_type_steps, my_key_types)?
	e = sequence_of("mssql key types", key_type_steps, ms_key_types)?
	Ok(Str.join_with([a, b, c, d, e], ""))
}

# ------------------------------------------------------------- varchar

# `Def.varchar` (K2): a text column bounded, widened, and unbounded again. The
# length is the column type on PostgreSQL, MySQL and SQL Server, and a
# `CHECK` on SQLite (a rebuild) and DuckDB.
Code0 : { id : I64, code : Str }

codes : {} -> Sql.Table(db, Code0)
codes = |{}| Sql.table("codes")

varchar_versions = |{}| [
	[codes({}).define().identity(|x| x.id).done()],
	[codes({}).define().identity(|x| x.id).varchar(|x| x.code, 12).done()],
	[codes({}).define().identity(|x| x.id).varchar(|x| x.code, 40).done()],
	[codes({}).define().identity(|x| x.id).done()],
]

varchar_steps : List(Step)
varchar_steps = [
	{ name: "0001_codes", mode: KeepData, renames: [], tables: [] },
	{ name: "0002_code_varchar_12", mode: KeepData, renames: [], tables: [] },
	{ name: "0003_code_varchar_40", mode: KeepData, renames: [], tables: [] },
	{ name: "0004_code_unbounded", mode: KeepData, renames: [], tables: [] },
]

pg_varchar : List(List(Sql.Defined(Pg)))
pg_varchar = varchar_versions({})

lite_varchar : List(List(Sql.Defined(Lite)))
lite_varchar = varchar_versions({})

duck_varchar : List(List(Sql.Defined(Duck)))
duck_varchar = varchar_versions({})

my_varchar : List(List(Sql.Defined(My)))
my_varchar = varchar_versions({})

ms_varchar : List(List(Sql.Defined(Ms)))
ms_varchar = varchar_versions({})

expect
	match Sql.plan(Sql.schema_text(lite_clock.get(0) ?? []), lite_clock.get(1) ?? []) {
		Ok(p) => p.to_file("x", KeepData).contains("-- reify: sqlite-rebuild \"stamps\"")
		Err(_) => Bool.False
	}

expect
	match Sql.plan(Sql.schema_text(pg_clock.get(0) ?? []), pg_clock.get(1) ?? []) {
		Ok(p) => p.statements(KeepData) == [["ALTER TABLE \"stamps\" ADD COLUMN \"at\" TIMESTAMP NOT NULL DEFAULT ((CURRENT_TIMESTAMP AT TIME ZONE 'UTC'))"]]
		Err(_) => Bool.False
	}

# ------------------------------------------------------------- setup statements

# A plugin's setup statements (27 R543): `-- setup:` lines first in the
# snapshot, and the ones that the snapshot lacks in the first section of the
# plan, written as they are. A snapshot of 0.0.5 has no setup lines, so its
# next plan writes them again; a setup statement that the schema dropped is
# an edit.
setup_texts : List(Str)
setup_texts = [
	"CREATE EXTENSION IF NOT EXISTS citext",
	"DO $$ BEGIN CREATE DOMAIN positive AS BIGINT CHECK (VALUE > 0); EXCEPTION WHEN duplicate_object THEN NULL; END $$",
]

SetupPgApp :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| Postgres.config([Postgres.native_types([], setup_texts)])
}

SetupPg : Sql.Db(SetupPgApp, Postgres.Caps({ native_types : {} }))

SetupMyApp :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| Mysql.config([{ ..Dialect.plugin("audit", "audit"), dialects: ["mysql"], ddl: [Setup({ text: "CREATE TABLE IF NOT EXISTS audit (id BIGINT)" }), Setup({ text: "CREATE TABLE IF NOT EXISTS audit_old (id BIGINT)" })] }])
}

SetupMy : Sql.Db(SetupMyApp, Mysql.Caps({ audit : {} }))

setup_steps : List(Step)
setup_steps = [
	{ name: "0001_init", mode: KeepData, renames: [], tables: [] },
	{ name: "0002_nothing", mode: KeepData, renames: [], tables: [] },
]

setup_pg : List(List(Sql.Defined(SetupPg)))
setup_pg = [[stamps0({}).define().identity(|x| x.id).done()], [stamps0({}).define().identity(|x| x.id).done()]]

setup_my : List(List(Sql.Defined(SetupMy)))
setup_my = [[stamps0({}).define().identity(|x| x.id).done()]]

## The snapshot of `setup_pg` with its first setup line and without the
## second, and a setup line that the schema does not have.
setup_old : Str
setup_old = Sql.schema_text(setup_pg.get(0) ?? []).replace_first("-- setup: DO", "-- setup: CREATE EXTENSION IF NOT EXISTS hstore;\n-- removed: DO")

## The setup statements' plans: from an empty database, then the same schema
## again; from a snapshot of 0.0.5 (no setup lines); from a snapshot with one
## setup statement more and one less; and on MySQL, one statement per section.
setup_plans : {} -> Try(Str, Str)
setup_plans = |{}| {
	pg_snapshot = Sql.schema_text(setup_pg.get(0) ?? [])
	old_snapshot = Str.join_with(pg_snapshot.split_on("\n").drop_if(|l| l.starts_with("-- setup: ")), "\n")
	a = sequence_of("postgres setup", setup_steps, setup_pg)?
	b = sequence_from("postgres setup from 0.0.5", old_snapshot, setup_steps, setup_pg)?
	c = sequence_from("postgres setup changed", setup_old, setup_steps, setup_pg)?
	d = sequence_of("mysql setup", setup_steps, setup_my)?
	Ok(Str.join_with([a, b, c, d], ""))
}

expect Sql.schema_text(setup_pg.get(0) ?? []).starts_with("-- setup: CREATE EXTENSION IF NOT EXISTS citext;\n-- setup: DO $$ BEGIN CREATE DOMAIN positive")

# `Sql.create` runs the setup statements first, each once.
expect
	match Sql.create(setup_pg.get(0) ?? []).to_sql() {
		Ok(made) => made.map(|s| s.sql).take_first(2) == setup_texts and made.len() == 3
		Err(_) => Bool.False
	}

main! = |_args| {
	pg = sequence("postgres", pg_versions)
	lite = sequence("sqlite", lite_versions)
	duck = sequence("duckdb", duck_versions)
	my = sequence("mysql", my_versions)
	ms = sequence("mssql", ms_versions)
	clock = match (clock_plans({}), setup_plans({})) {
		(Ok(a), Ok(b)) => Ok(a.concat(b))
		(Err(e), _) | (_, Err(e)) => Err(e)
	}
	match (pg, lite, duck, my, ms) {
		(Ok(a), Ok(b), Ok(c), Ok(d), Ok(f)) => {
			echo!(a)
			echo!(b)
			echo!(c)
			echo!(d)
			echo!(f)
			match (clock, fk_plans({})) {
				(Ok(text), Ok(fk_text)) => {
					echo!(text)
					echo!(fk_text)
					Ok({})
				}
				(_, Err(e)) => {
					echo!("FAIL ${e}\n")
					Err(Exit(1))
				}
				(Err(e), _) => {
					echo!("FAIL ${e}\n")
					Err(Exit(1))
				}
			}
		}
		(Err(e), _, _, _, _) | (_, Err(e), _, _, _) | (_, _, Err(e), _, _) | (_, _, _, Err(e), _) | (_, _, _, _, Err(e)) => {
			echo!("FAIL ${e}\n")
			Err(Exit(1))
		}
	}
}

# ---------------------------------------------- a foreign key's options

## The plans of tests/migrate/ForeignKeys.roc on every dialect (27 K6).
fk_plans : {} -> Try(Str, Str)
fk_plans = |{}| {
	fk_steps = ForeignKeys.names.map(|name| { name, mode: KeepData, renames: [], tables: [] })
	a = sequence_of("postgres foreign key options", fk_steps, ForeignKeys.pg)?
	b = sequence_of("sqlite foreign key options", fk_steps, ForeignKeys.lite)?
	c = sequence_of("duckdb foreign key options", fk_steps, ForeignKeys.duck)?
	d = sequence_of("mysql foreign key options", fk_steps, ForeignKeys.my)?
	e = sequence_of("mssql foreign key options", fk_steps, ForeignKeys.ms)?
	Ok(Str.join_with([a, b, c, d, e], ""))
}

# ------------------------------------------------------------- the check

# 03 R192: a foreign key cannot reference the key of a `unique_index`, on any
# dialect; `Sql.create` runs the checks of `schema_text`, so it refuses too.
Handle : { id : I64, phone : Str }

handles : {} -> Sql.Table(db, Handle)
handles = |{}| Sql.table("handles")

handle_def = |{}| handles({}).define().identity(|h| h.id).references(|h| h.phone, members11({}), |u| u.?phone, Restrict).done()

fk_to_index_ms : List(Sql.Defined(Ms))
fk_to_index_ms = [member11_def({}), handle_def({})]

fk_to_index_pg : List(Sql.Defined(Pg))
fk_to_index_pg = [member11_def({}), handle_def({})]

refuses_fk_to_index : Try(List(Sql.Step), [Db(Sql.Error)]) -> Bool
refuses_fk_to_index = |t| match t {
	Err(Db(Unsupported(why))) => why.contains("references `phone` of `members`, which is a `unique_index`")
	_ => Bool.False
}

expect refuses_fk_to_index(Sql.create(fk_to_index_ms).to_sql())
expect refuses_fk_to_index(Sql.create(fk_to_index_pg).to_sql())

# On SQL Server the `unique_index` of a nullable column is filtered; elsewhere not.
ms_v11 : List(Sql.Defined(Ms))
ms_v11 = [member11_def({})]

expect Sql.schema_text(ms_v11).contains("CREATE UNIQUE INDEX \"members_phone_unique\" ON \"members\" (\"phone\") WHERE \"phone\" IS NOT NULL;")

snap : List(Sql.Defined(Pg)) -> Str
snap = |schema| Sql.schema_text(schema)

pg_v : U64 -> List(Sql.Defined(Pg))
pg_v = |i| pg_versions.get(i) ?? []

# The snapshot check fails when the schema has a change that no file has,
# and names the statements a new file needs.
expect Sql.check(snap(pg_v(0)), pg_v(0)) == Ok({ pending_drops: [] })
expect
	match Sql.check(snap(pg_v(0)), pg_v(1)) {
		Err(Db(Migration({ name: "", problem: Unplanned(lines) }))) => lines.contains("ALTER TABLE \"posts\" ADD COLUMN \"note\" TEXT")
		_ => Bool.False
	}

# A rename that a plan was not told about is a drop and an add: the check
# fails, and the plan warns that it may be a rename.
expect Sql.check(snap(pg_v(1)), pg_v(2)).is_err()
expect
	match Sql.plan(snap(pg_v(1)), pg_v(2)) {
		Ok(p) => p.warnings(KeepData).contains(MaybeRenamed({ table: "posts", from: "title", to: "headline" }))
		Err(_) => Bool.False
	}

# KeepData: the dropped column stays in the snapshot, nullable when it was
# NOT NULL with no default (03 R47), and the check passes with it pending.
expect
	match Sql.plan(snap(pg_v(1)), pg_v(2)) {
		Ok(p) => {
			after = p.snapshot(KeepData)
			after.contains("\"note\" TEXT") and after.contains("\"title\" TEXT, ") and !after.contains("\"title\" TEXT NOT NULL") and Sql.check(after, pg_v(2)) == Ok({ pending_drops: ["posts.note", "posts.title"] })
		}
		Err(_) => Bool.False
	}

# A rename of a column that is not there is an error.
expect
	match Sql.plan(snap(pg_v(1)), pg_v(2)) {
		Ok(p) => p.renaming("posts", "nope", "headline").is_err() and p.renaming("posts", "title", "nope").is_err()
		Err(_) => Bool.False
	}

renames_of : Sql.Plan, List((Str, Str)) -> Try(Sql.Plan, [Db(Sql.Error)])
renames_of = |p, pairs| pairs.fold_try(p, |acc, (a, b)| acc.renaming_table(a, b))

# A table rename that a plan was not told about is a drop and a create: the
# plan warns that it may be a rename (03 R46).
expect
	match Sql.plan(snap(pg_v(7)), pg_v(8)) {
		Ok(p) => {
			w = p.warnings(KeepData)
			w.contains(MaybeRenamedTable({ from: "users", to: "members" })) and w.contains(MaybeRenamedTable({ from: "posts", to: "articles" }))
		}
		Err(_) => Bool.False
	}

# With the renames: no drop, no create, no warning, and the check passes.
expect
	match Sql.plan(snap(pg_v(7)), pg_v(8)) {
		Ok(first) =>
			match renames_of(first, [("users", "members"), ("posts", "articles")]) {
				Ok(p) => {
					lines = p.statements(KeepData).join()
					lines.contains("ALTER TABLE \"users\" RENAME TO \"members\"") and !lines.any(|l| l.starts_with("CREATE TABLE") or l.starts_with("DROP TABLE")) and p.warnings(KeepData).is_empty() and Sql.check(p.snapshot(KeepData), pg_v(8)).is_ok()
				}
				Err(_) => Bool.False
			}
		Err(_) => Bool.False
	}

# A table rename of a table that is not there, or that the schema keeps, is an error.
expect
	match Sql.plan(snap(pg_v(7)), pg_v(8)) {
		Ok(p) => p.renaming_table("nope", "members").is_err() and p.renaming_table("users", "nope").is_err() and p.renaming_table("users", "articles").is_ok() and renames_of(p, [("users", "members"), ("users", "articles")]).is_err()
		Err(_) => Bool.False
	}

One : { id : I64, n : I8 }

Two : { id : I64, m : I8 }

ones : {} -> Sql.Table(db, One)
ones = |{}| Sql.table("ones")

twos : {} -> Sql.Table(db, Two)
twos = |{}| Sql.table("twos")

# PostgreSQL: a table rename renames the column checks after the table
# (`<t>_<c>_check`), and a column rename in the same plan then renames the
# check with the table's new name.
expect {
	one : List(Sql.Defined(Pg))
	one = [ones({}).define().identity(|o| o.id).done()]
	two : List(Sql.Defined(Pg))
	two = [twos({}).define().identity(|o| o.id).done()]
	match Sql.plan(snap(one), two) {
		Ok(first) =>
			match renames_of(first, [("ones", "twos")]).map_ok(|p| p.renaming("twos", "n", "m")) {
				Ok(Ok(p)) =>
					p.statements(KeepData)
						== [
							[
								"ALTER TABLE \"ones\" RENAME TO \"twos\"",
								"ALTER TABLE \"twos\" RENAME CONSTRAINT \"ones_pkey\" TO \"twos_pkey\"",
								"ALTER TABLE \"twos\" RENAME CONSTRAINT \"ones_n_check\" TO \"twos_n_check\"",
								"ALTER TABLE \"twos\" RENAME COLUMN \"n\" TO \"m\"",
								"ALTER TABLE \"twos\" RENAME CONSTRAINT \"twos_n_check\" TO \"twos_m_check\"",
							],
						]
				_ => Bool.False
			}
		Err(_) => Bool.False
	}
}

# KeepData makes a kept NOT NULL column with no default nullable, in the file
# and in the snapshot; DropData drops it (03 R47).
expect
	match Sql.plan(snap(pg_v(8)), pg_v(9)) {
		Ok(p) => {
			kept = p.snapshot(KeepData)
			p.statements(KeepData) == [["ALTER TABLE \"members\" ALTER COLUMN \"rank\" DROP NOT NULL"]] and kept.contains("\"rank\" BIGINT, ") and !kept.contains("\"rank\" BIGINT NOT NULL") and Sql.check(kept, pg_v(9)) == Ok({ pending_drops: ["members.rank"] }) and p.statements(DropData) == [["ALTER TABLE \"members\" DROP COLUMN \"rank\""]]
		}
		Err(_) => Bool.False
	}

# A kept column that is nullable or has a default stays as it is: no statement.
expect
	match Sql.plan(snap(pg_v(1)), pg_v(2)) {
		Ok(p) => !p.statements(KeepData).join().any(|l| l.contains("\"note\""))
		Err(_) => Bool.False
	}

# A snapshot line the plan cannot read is an error that names it.
expect
	match Sql.check("CREATE VIEW \"v\" AS SELECT 1;\n", pg_v(0)) {
		Err(Db(Migration({ problem: Text(why), .. }))) => why.contains("CREATE VIEW")
		_ => Bool.False
	}

# ------------------------------------------------------------- files

header : Str -> Str
header = |name| "-- reify-sql migration ${name} dialect sqlite from abc\n"

expect
	match Migrate.parse("0001_a", "${header("0001_a")}CREATE TABLE \"a\" (\"x\" INTEGER);\nINSERT INTO \"a\" (\"x\")\nVALUES (1);\n-- reify: commit\n-- reify: sqlite-rebuild \"a\"\nCREATE TABLE \"a_reify_new\" (\"x\" INTEGER);\nINSERT INTO \"a_reify_new\" SELECT * FROM \"a\"\n") {
		Ok(f) => f.dialect == "sqlite" and f.sections == [{ rebuild: "", statements: ["CREATE TABLE \"a\" (\"x\" INTEGER)", "INSERT INTO \"a\" (\"x\")\nVALUES (1)"], outside: Bool.False }, { rebuild: "a", statements: ["CREATE TABLE \"a_reify_new\" (\"x\" INTEGER)", "INSERT INTO \"a_reify_new\" SELECT * FROM \"a\""], outside: Bool.False }]
		Err(_) => Bool.False
	}

# A `;` inside a string does not end a statement.
expect
	match Migrate.parse("0001_a", "${header("0001_a")}INSERT INTO \"a\" VALUES ('x;\ny');\n") {
		Ok(f) => f.sections == [{ rebuild: "", statements: ["INSERT INTO \"a\" VALUES ('x;\ny')"], outside: Bool.False }]
		Err(_) => Bool.False
	}

expect Migrate.parse("0001_a", "${header("0001_a")}-- reify: edit write it; then remove this line\nSELECT 1;\n").map_err(|e| e.problem) == Err(Edit)

# A `-- reify: no-transaction` section (05 §9.4): its statements run with no transaction.
expect
	match Migrate.parse("0001_a", "${header("0001_a")}CREATE TABLE \"a\" (\"x\" INTEGER);\n-- reify: commit\n-- reify: no-transaction\nDROP INDEX CONCURRENTLY IF EXISTS \"a_x\";\nCREATE INDEX CONCURRENTLY \"a_x\" ON \"a\" (\"x\");\n") {
		Ok(f) => f.sections == [{ rebuild: "", statements: ["CREATE TABLE \"a\" (\"x\" INTEGER)"], outside: Bool.False }, { rebuild: "", statements: ["DROP INDEX CONCURRENTLY IF EXISTS \"a_x\"", "CREATE INDEX CONCURRENTLY \"a_x\" ON \"a\" (\"x\")"], outside: Bool.True }]
		Err(_) => Bool.False
	}

# A rebuild needs its transaction.
expect Migrate.parse("0001_a", "${header("0001_a")}-- reify: no-transaction\n-- reify: sqlite-rebuild \"a\"\nCREATE TABLE \"a_reify_new\" (\"x\" INTEGER);\n").is_err()

# The runners' locks (03 R110): PostgreSQL polls its session advisory lock and
# takes the transaction lock on the same key; SQLite has neither.
expect Postgres.migration_lock.poll.map_ok(|l| (l.take().sql, l.give())) == Ok(("SELECT pg_try_advisory_lock(7239431266073416525) AS \"locked\"", "SELECT pg_advisory_unlock(7239431266073416525)"))
expect Postgres.migration_lock.in_tx == ["SELECT pg_advisory_xact_lock(7239431266073416525)"]
expect Postgres.migration_lock.poll.map_ok(|l| (l.granted({ rows: [[{ name: "locked", cell: Bool(Bool.True) }]], affected: 0, tag: "" }), l.granted({ rows: [[{ name: "locked", cell: Bool(Bool.False) }]], affected: 0, tag: "" }))) == Ok((Bool.True, Bool.False))
expect Sqlite.spec.migrations.lock.poll.is_err() and Sqlite.spec.migrations.lock.in_tx.is_empty()
expect Migrate.parse("0001_a", "${header("0001_a")}BEGIN;\nSELECT 1;\nCOMMIT;\n").is_err()
expect Migrate.parse("0001_a", "${header("0002_b")}SELECT 1;\n").is_err()
expect Migrate.parse("0001 a", "${header("0001 a")}SELECT 1;\n").is_err()
expect Migrate.parse("0001_a", "-- reify-sql migration 0001_a from abc\nSELECT 1;\n").is_err()

# ------------------------------------------------------------- decide

file : Str, U64, List(Str) -> Migrate.File
file = |name, n, replaces| { name, dialect: "sqlite", replaces, sections: List.repeat({ rebuild: "", statements: ["SELECT 1"], outside: Bool.False }, n), checksum: "c_${name}" }

row : Str, U64, U64 -> Migrate.Row
row = |name, sections, done| { name, checksum: "c_${name}", sections, done }

decide = |rows, files| Migrate.decide(rows, files, "sqlite", Bool.True)

# An empty database runs every file; a database with history only the rest.
expect decide([], [file("a", 1, []), file("b", 2, [])]) == Ok({ actions: [Run({ name: "a", from: 1 }), Run({ name: "b", from: 1 })], ahead: [] })
expect decide([row("a", 1, 1)], [file("a", 1, []), file("b", 2, [])]) == Ok({ actions: [Run({ name: "b", from: 1 })], ahead: [] })

# A partly applied file goes on at its next section.
expect decide([row("a", 1, 1), row("b", 2, 1)], [file("a", 1, []), file("b", 2, [])]) == Ok({ actions: [Run({ name: "b", from: 2 })], ahead: [] })

# Idempotent: nothing runs twice.
expect decide([row("a", 1, 1), row("b", 2, 2)], [file("a", 1, []), file("b", 2, [])]) == Ok({ actions: [], ahead: [] })

# An applied file whose text changed is refused.
expect decide([{ ..row("a", 1, 1), checksum: "other" }], [file("a", 1, [])]).map_err(|e| e.problem) == Err(Changed)

# A file before an applied one is out of order.
expect decide([row("b", 1, 1)], [file("a", 1, []), file("b", 1, [])]).map_err(|e| e.problem) == Err(OutOfOrder)

# A file with no section has no history row; a later applied file does not
# make it out of order.
expect decide([row("b", 1, 1)], [file("a", 0, []), file("b", 1, [])]) == Ok({ actions: [], ahead: [] })

# History rows that no file has are ahead, not an error.
expect decide([row("a", 1, 1), row("z", 1, 1)], [file("a", 1, [])]) == Ok({ actions: [], ahead: ["z"] })

# A squashed file over applied files is recorded; over a part of them, refused.
expect decide([row("a", 1, 1), row("b", 1, 1)], [file("s", 1, ["a", "b"])]) == Ok({ actions: [Adopt("s")], ahead: [] })
expect decide([row("a", 1, 1)], [file("s", 1, ["a", "b"])]).is_err()
expect decide([row("a", 1, 1), row("b", 2, 1)], [file("s", 1, ["a", "b"])]).is_err()

# A file of another dialect, and a rebuild on a dialect that does not rebuild, are refused.
expect Migrate.decide([], [file("a", 1, [])], "postgres", Bool.False).is_err()
expect Migrate.decide([], [{ ..file("a", 1, []), dialect: "postgres", sections: [{ rebuild: "t", statements: [], outside: Bool.False }] }], "postgres", Bool.False).is_err()

# The history statement of each section.
expect Migrate.mark(file("a", 2, []), 1, Err(None)) == Write("INSERT INTO \"_reify_sql_migration\" (\"name\", \"checksum\", \"sections\", \"done\", \"kind\", \"applied_at\") VALUES ('a', 'c_a', 2, 1, 'run', NULL)")
expect Migrate.mark(file("a", 2, []), 2, Ok(1)) == Write("UPDATE \"_reify_sql_migration\" SET \"done\" = 2, \"applied_at\" = CURRENT_TIMESTAMP WHERE \"name\" = 'a'")
expect Migrate.mark(file("a", 2, []), 1, Ok(1)) == Skip
expect Migrate.mark(file("a", 3, []), 3, Ok(1)) != Skip

# ------------------------------------------------------------- keyed columns

# `ColumnDef.keyed` (03 R112): a column of the primary key, a unique key, a
# foreign key or an index is keyed; the others are not.
KeyedRow : { id : I64, email : Str, team : I64, note : Str }

keyed_row : Code.Proxy(KeyedRow)
keyed_row = Code.proxy()

expect {
	draft = { ..Schema.draft("", "k", Code.ty_of(keyed_row)), identity: ["id"], uniques: [["email"]], indexes: [[Column({ source: "", name: "team" })]] }
	keyed = match Schema.table(draft, [], Postgres.spec, []) {
		Ok({ create: CreateTable(x), .. }) => x.columns.keep_if(|c| c.keyed).map(|c| c.name)
		_ => []
	}
	keyed.len() == 3 and ["id", "email", "team"].all(|n| keyed.contains(n))
}

# Which key of the schema a unique violation names (03 R270, R271): the
# engines' names for the package's keys map to the table and its columns.
UqPerson : { id : I64, email : Str, badge ?: Str }

UqPair : { a : I64, b : I64, x : Str, y : Str }

uq_people : {} -> Sql.Table(db, UqPerson)
uq_people = |{}| Sql.table("uq_people")

uq_pairs : {} -> Sql.Table(db, UqPair)
uq_pairs = |{}| Sql.table("uq_pairs")

uq_person_def = |{}| uq_people({}).define().identity(|p| p.id).unique(|p| p.email).unique_index(|p| p.?badge).done()

uq_pair_def = |{}| uq_pairs({}).define().primary_key(|p| (p.a, p.b)).unique(|p| (p.y, p.x)).done()

uq_pg : List(Sql.Defined(Pg))
uq_pg = [uq_person_def({}), uq_pair_def({})]

uq_lite : List(Sql.Defined(Lite))
uq_lite = [uq_person_def({}), uq_pair_def({})]

uq_duck : List(Sql.Defined(Duck))
uq_duck = [uq_person_def({}), uq_pair_def({})]

uq_my : List(Sql.Defined(My))
uq_my = [uq_person_def({}), uq_pair_def({})]

uq_ms : List(Sql.Defined(Ms))
uq_ms = [uq_person_def({}), uq_pair_def({})]

uq : List(Sql.Defined(db)), Str -> Try({ table : Str, columns : List(Str) }, [NotUnique, Unnamed, NotInSchema(Str)])
uq = |schema, name| Sql.unique_columns(schema, Server(Unique({ constraint: name, info: Dialect.info_of({ code: "23505", message: "m", constraint: name }) })))

key : Str, List(Str) -> Try({ table : Str, columns : List(Str) }, [NotUnique, Unnamed, NotInSchema(Str)])
key = |table, columns| Ok({ table, columns })

# PostgreSQL and SQL Server: the constraint's or the index's name.
expect uq(uq_pg, "uq_people_email_unique") == key("uq_people", ["email"])
expect uq(uq_pg, "uq_people_badge_unique") == key("uq_people", ["badge"])
expect uq(uq_pg, "uq_people_pkey") == key("uq_people", ["id"])
expect uq(uq_pg, "uq_pairs_pkey") == key("uq_pairs", ["a", "b"])
expect uq(uq_pg, "uq_pairs_y_x_unique") == key("uq_pairs", ["y", "x"])
expect uq(uq_ms, "uq_people_badge_unique") == key("uq_people", ["badge"])
expect uq(uq_ms, "uq_pairs_pkey") == key("uq_pairs", ["a", "b"])
# MySQL: the name, and the primary key with its table.
expect uq(uq_my, "uq_people_email_unique") == key("uq_people", ["email"])
expect uq(uq_my, "uq_pairs.PRIMARY") == key("uq_pairs", ["a", "b"])
expect uq(uq_my, "uq_people.PRIMARY") == key("uq_people", ["id"])
# SQLite: the columns, in the key's order or not.
expect uq(uq_lite, "uq_people.email") == key("uq_people", ["email"])
expect uq(uq_lite, "uq_people.badge") == key("uq_people", ["badge"])
expect uq(uq_lite, "uq_people.id") == key("uq_people", ["id"])
expect uq(uq_lite, "uq_pairs.a, uq_pairs.b") == key("uq_pairs", ["a", "b"])
expect uq(uq_lite, "uq_pairs.x, uq_pairs.y") == key("uq_pairs", ["y", "x"])
# DuckDB names no key (03 R137); a key the schema does not have; not a unique error.
expect uq(uq_duck, "") == Err(Unnamed)
# DuckDB names the key's columns (`info.column`, 03 R401): the one key with exactly those columns.
uq_cols : List(Sql.Defined(db)), Str -> Try({ table : Str, columns : List(Str) }, [NotUnique, Unnamed, NotInSchema(Str)])
uq_cols = |schema, columns| Sql.unique_columns(schema, Server(Unique({ constraint: "", info: { ..Dialect.info_of({ code: "Constraint Error", message: "m" }), column: columns } })))
expect uq_cols(uq_duck, "email") == key("uq_people", ["email"])
expect uq_cols(uq_duck, "badge") == key("uq_people", ["badge"])
expect uq_cols(uq_duck, "id") == key("uq_people", ["id"])
expect uq_cols(uq_duck, "a, b") == key("uq_pairs", ["a", "b"])
expect uq_cols(uq_duck, "x, y") == key("uq_pairs", ["y", "x"])
expect uq_cols(uq_duck, "a") == Err(Unnamed)
expect uq_cols(uq_duck, "email, badge") == Err(Unnamed)
expect uq(uq_pg, "uq_people_name_index") == Err(NotInSchema("uq_people_name_index"))
expect uq(uq_lite, "uq_people.email, uq_people.badge") == Err(NotInSchema("uq_people.email, uq_people.badge"))
expect uq(uq_lite, "uq_pairs.a") == Err(NotInSchema("uq_pairs.a"))
expect Sql.unique_columns(uq_pg, NotFound) == Err(NotUnique)
expect Sql.unique_columns(uq_pg, Server(ForeignKey({ constraint: "uq_people_pkey", info: Dialect.info_of({ code: "23503", message: "m" }) }))) == Err(NotUnique)
# The table that the server names is preferred (03 R311): a name of another table's key is not that table's.
expect Sql.unique_columns(uq_pg, Server(Unique({ constraint: "uq_people_pkey", info: Dialect.info_of({ code: "23505", message: "m", constraint: "uq_people_pkey", table: "uq_pairs" }) }))) == Err(NotInSchema("uq_people_pkey"))
expect Sql.unique_columns(uq_pg, Server(Unique({ constraint: "uq_people_pkey", info: Dialect.info_of({ code: "23505", message: "m", constraint: "uq_people_pkey", table: "uq_people" }) }))) == key("uq_people", ["id"])
# A table the schema does not have: every table is searched.
expect Sql.unique_columns(uq_pg, Server(Unique({ constraint: "uq_people_pkey", info: Dialect.info_of({ code: "23505", message: "m", constraint: "uq_people_pkey", table: "elsewhere" }) }))) == key("uq_people", ["id"])

# ---------------------------------------------------------------------------
# Tables of schemas (03 R304): `Sql.table_in` on PostgreSQL.

Acct : { id : I64, email : Str }

Note : { id : I64, acct : I64, text : Str }

app_accts : Sql.Table(Pg, Acct)
app_accts = Sql.table_in("app", "accts")

audit_accts : Sql.Table(Pg, Acct)
audit_accts = Sql.table_in("audit", "accts")

audit_people : Sql.Table(Pg, Acct)
audit_people = Sql.table_in("audit", "people")

plain_accts : Sql.Table(Pg, Acct)
plain_accts = Sql.table("accts")

audit_notes : Sql.Table(Pg, Note)
audit_notes = Sql.table_in("audit", "notes")

acct_def : Sql.Table(Pg, Acct) -> Sql.Defined(Pg)
acct_def = |t| t.define().identity(|a| a.id).unique(|a| a.email).done()

in_app : List(Sql.Defined(Pg))
in_app = [acct_def(app_accts)]

# `accts` in `app`, and `notes` in `audit` that references it.
with_notes : List(Sql.Defined(Pg))
with_notes = [acct_def(app_accts), audit_notes.define().identity(|n| n.id).references(|n| n.acct, app_accts, |a| a.id, Cascade).index(|n| n.acct).done()]

# A plan from an empty database makes each schema first; the snapshot reads
# back as itself, and the check passes.
expect
	match Sql.plan("", with_notes) {
		Ok(p) =>
			p.statements(KeepData)
				== [
					[
						"CREATE SCHEMA IF NOT EXISTS \"app\"",
						"CREATE SCHEMA IF NOT EXISTS \"audit\"",
						"CREATE TABLE \"app\".\"accts\" (\"id\" BIGINT GENERATED BY DEFAULT AS IDENTITY NOT NULL, \"email\" TEXT NOT NULL, PRIMARY KEY (\"id\"), CONSTRAINT \"accts_email_unique\" UNIQUE (\"email\"))",
						"CREATE TABLE \"audit\".\"notes\" (\"id\" BIGINT GENERATED BY DEFAULT AS IDENTITY NOT NULL, \"acct\" BIGINT NOT NULL, \"text\" TEXT NOT NULL, PRIMARY KEY (\"id\"), CONSTRAINT \"notes_acct_fkey\" FOREIGN KEY (\"acct\") REFERENCES \"app\".\"accts\" (\"id\") ON DELETE CASCADE ON UPDATE NO ACTION)",
					],
					["CREATE INDEX \"notes_acct_index\" ON \"audit\".\"notes\" (\"acct\")"],
				]
				and Sql.check(p.snapshot(KeepData), with_notes).is_ok()
		Err(_) => Bool.False
	}
expect Migrate.read(snap(with_notes)).map_ok(Migrate.text_of) == Ok(snap(with_notes))
expect
	match Migrate.read(snap(with_notes)) {
		Ok(m) => m.tables.map(|t| (t.schema, t.name)) == [("app", "accts"), ("audit", "notes")] and m.indexes.map(|i| (i.schema, i.table)) == [("audit", "notes")] and m.tables.join_map(|t| t.constraints).keep_if(|k| k.kind == ForeignKey).map(|k| (k.ref_schema, k.ref_table)) == [("app", "accts")]
		Err(_) => Bool.False
	}

# A table that adds to a schema the snapshot has: no CREATE SCHEMA.
expect
	match Sql.plan(snap(in_app), [acct_def(app_accts), acct_def(plain_accts)]) {
		Ok(p) => p.statements(KeepData).join().all(|l| !l.starts_with("CREATE SCHEMA"))
		Err(_) => Bool.False
	}

# Two tables of one name in two schemas are two tables, with keys of one name.
expect Sql.check(snap([acct_def(app_accts), acct_def(audit_accts)]), [acct_def(app_accts), acct_def(audit_accts)]).is_ok()

# A move between schemas is a drop and a create, with the warning; with
# `renaming_table` it is SET SCHEMA, and the rows stay.
expect
	match Sql.plan(snap(in_app), [acct_def(audit_accts)]) {
		Ok(p) =>
			p.warnings(KeepData).contains(MaybeRenamedTable({ from: "app.accts", to: "audit.accts" }))
				and (
					match p.renaming_table("app.accts", "audit.accts") {
						Ok(q) => q.statements(KeepData) == [["CREATE SCHEMA IF NOT EXISTS \"audit\"", "ALTER TABLE \"app\".\"accts\" SET SCHEMA \"audit\""]] and Sql.check(q.snapshot(KeepData), [acct_def(audit_accts)]).is_ok()
						Err(_) => Bool.False
					}
				)
		Err(_) => Bool.False
	}

# DuckDB (03 R402, R403): a plan from nothing makes the schema, the
# identity's sequence in it, and the table; a move between schemas with
# `renaming_table` fails with the renderer's text (no SET SCHEMA on DuckDB).
duck_app_accts : Sql.Table(Duck, Acct)
duck_app_accts = Sql.table_in("app", "accts")

duck_audit_accts : Sql.Table(Duck, Acct)
duck_audit_accts = Sql.table_in("audit", "accts")

duck_acct_def : Sql.Table(Duck, Acct) -> Sql.Defined(Duck)
duck_acct_def = |t| t.define().identity(|a| a.id).unique(|a| a.email).done()

duck_moved : Str
duck_moved = match Sql.plan(Sql.schema_text([duck_acct_def(duck_app_accts)]), [duck_acct_def(duck_audit_accts)]).map_ok(|p| p.renaming_table("app.accts", "audit.accts").map_ok(|q| q.statements(KeepData))) {
	Ok(r) => Str.inspect(r)
	Err(Db(e)) => Str.inspect(e)
}

expect
	match Sql.plan("", [duck_acct_def(duck_app_accts)]) {
		Ok(p) =>
			p.statements(KeepData)
				== [
					[
						"CREATE SCHEMA IF NOT EXISTS \"app\"",
						"CREATE SEQUENCE \"app\".\"accts_id_seq\"",
						"CREATE TABLE \"app\".\"accts\" (\"id\" BIGINT NOT NULL DEFAULT (nextval('app.accts_id_seq')), \"email\" VARCHAR NOT NULL, PRIMARY KEY (\"id\"), CONSTRAINT \"accts_email_unique\" UNIQUE (\"email\"))",
					],
				]
		Err(_) => Bool.False
	}
expect duck_moved.contains("moving a table to another schema (DuckDB has no ALTER TABLE .. SET SCHEMA) has no form on duckdb")

# Moved and renamed: SET SCHEMA, then RENAME TO in the new schema, and the
# names that follow the table's.
expect
	match Sql.plan(snap(in_app), [acct_def(audit_people)]).map_ok(|p| p.renaming_table("app.accts", "audit.people")) {
		Ok(Ok(q)) =>
			q.statements(KeepData)
				== [
					[
						"CREATE SCHEMA IF NOT EXISTS \"audit\"",
						"ALTER TABLE \"app\".\"accts\" SET SCHEMA \"audit\"",
						"ALTER TABLE \"audit\".\"accts\" RENAME TO \"people\"",
						"ALTER TABLE \"audit\".\"people\" RENAME CONSTRAINT \"accts_pkey\" TO \"people_pkey\"",
						"ALTER TABLE \"audit\".\"people\" RENAME CONSTRAINT \"accts_email_unique\" TO \"people_email_unique\"",
					],
				]
				and Sql.check(q.snapshot(KeepData), [acct_def(audit_people)]).is_ok()
		_ => Bool.False
	}

# A table of a schema does not move to the session's schema in a plan; a
# column of a table of a schema is renamed by its `schema.table` name.
expect
	match Sql.plan(snap(in_app), [acct_def(plain_accts)]) {
		Ok(p) => p.renaming_table("app.accts", "accts").is_err()
		Err(_) => Bool.False
	}
expect
	match Sql.plan(snap(in_app), [acct_def(app_accts)]).map_ok(|p| p.renaming("app.accts", "email", "mail")) {
		Ok(Err(_)) => Bool.True
		_ => Bool.False
	}

# `unique_columns`: two `accts` with one key name, told apart by the schema
# the server names.
expect {
	both = [acct_def(app_accts), acct_def(audit_accts)]
	err = |schema| Server(Unique({ constraint: "accts_email_unique", info: Dialect.info_of({ code: "23505", message: "m", constraint: "accts_email_unique", schema, table: "accts" }) }))
	Sql.unique_columns(both, err("audit")) == Ok({ table: "audit.accts", columns: ["email"] }) and Sql.unique_columns(both, err("app")) == Ok({ table: "app.accts", columns: ["email"] })
}

# `verify!`'s drift (03 R304): the session's schema and the schemas the
# definitions name are compared; another schema is not drift.
live_acct : Str, Bool, Str -> Dialect.LiveTable
live_acct = |schema, current, name| {
	schema,
	current,
	name,
	strict: Bool.False,
	columns: [{ name: "id", ty: "bigint", not_null: Bool.True, identity: Bool.True, default: "" }, { name: "email", ty: "text", not_null: Bool.True, identity: Bool.False, default: "" }],
	keys: [Dialect.plain_key(PrimaryKey, ["id"]), Dialect.plain_key(Unique, ["email"])],
	indexes: [],
	checks: [],
}

drift_against : List(Sql.Defined(Pg)), List(Dialect.LiveTable) -> List(Sql.Drift)
drift_against = |defs, live| {
	catalog = Dialect.Catalog.from({ requests: [], read: |_| Ok(live), column_type: |ty| Postgres.catalog.column_type(ty), reports: { identity: Bool.True, strict: Bool.False } })
	match Migrate.read(snap(defs)) {
		Ok(model) => Migrate.drift(model, catalog, []) ?? [MissingTable("no catalog")]
		Err(_) => [MissingTable("no snapshot")]
	}
}

expect drift_against([acct_def(app_accts)], [live_acct("app", Bool.False, "accts"), live_acct("other", Bool.False, "stray"), live_acct("public", Bool.True, "_reify_sql_migration")]) == []
expect drift_against([acct_def(app_accts)], [live_acct("public", Bool.True, "accts")]) == [MissingTable("app.accts"), ExtraTable("accts")]
expect drift_against([acct_def(app_accts)], [live_acct("app", Bool.False, "accts"), live_acct("app", Bool.False, "extra")]) == [ExtraTable("app.extra")]
# A definition that names the session's own schema finds its tables.
expect drift_against([acct_def(app_accts), acct_def(plain_accts)], [live_acct("app", Bool.True, "accts")]) == []
expect drift_against([acct_def(plain_accts)], [live_acct("app", Bool.False, "accts")]) == [MissingTable("accts")]
