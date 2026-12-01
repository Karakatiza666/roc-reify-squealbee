import sql.Sql
import sql.Postgres
import sql.Sqlite
import sql.Duckdb
import sql.Mysql
import sql.Mssql

## The migration server tests of Phase 8 (05 §13, §15), shared by the apps:
## basic-cli on its own SQLite, basic-cli's app in pipe mode on SQLite
## 3.37.2 without JSON1 and 3.46 (tests/e2e.py), and on PostgreSQL 15
## (`pg`, the PostgreSQL driver of postgres-wire/). The same generic checks run on each.
##
## Ten schema versions, each planned from the snapshot of the one before
## (`Sql.plan`), written as a file (`to_file`), read (`Sql.migration`),
## applied with every file before it (`conn.migrate!`), compared with the
## live catalog (`conn.verify!`), and checked (`Sql.check`):
##
## | Version | Change | SQLite |
## | --- | --- | --- |
## | v1 | two tables, a foreign key, a CHECK, an index | |
## | v2 | a new table; a NOT NULL column with a default; a nullable column | `ADD COLUMN` |
## | v3 | a dropped column (`DropData`); a renamed column (`renaming`) | `DROP COLUMN`, `RENAME COLUMN` |
## | v4 | `I32` to `I64` | rebuild of a parent table: its children stay |
## | v5 | an index added, one dropped | |
## | v6 | a foreign key changed, one added with a new column | rebuild |
## | v7 | a NOT NULL column with no default: the file needs an edit | rebuild of the root table |
## | v8 | a dropped table (`DropData`) | |
## | v9 | two tables renamed, a parent and its child (`renaming_table`, 03 R46) | `RENAME TO`; the index dropped and made again |
## | v10 | a NOT NULL column with no default dropped from the schema, kept (03 R47) | rebuild of the root table |
##
## Then: the data each version must keep, the history and its checksums, an
## idempotent rerun, an applied file whose text changed, a drift that
## `verify!` reports, and on SQLite a rebuild whose `foreign_key_check`
## fails and rolls back.
##
## DuckDB (`run_duck!`, 03 R132) has its own eight versions: on DuckDB a table
## with an explicit index, or one that another table's foreign key references,
## takes no `ALTER` but `SET`/`DROP DEFAULT` and a nullable `ADD COLUMN`, and
## has no foreign key action but `NO ACTION`. The versions run each in-place
## form on a table that is neither, and a copy on each kind of table:
##
## | Version | Change | DuckDB |
## | --- | --- | --- |
## | d1 | users (referenced by posts), posts, tags with an index | sequences for identity |
## | d2 | a nullable column on the referenced table and on posts | `ADD COLUMN` |
## | d3 | a dropped column (`DropData`), a renamed column | `DROP COLUMN`, `RENAME COLUMN` |
## | d4 | `I32` to `I64` | `ALTER COLUMN .. TYPE` |
## | d5 | a NOT NULL column with no default: the file needs an edit | `ADD COLUMN .. DEFAULT`, `DROP DEFAULT` |
## | d6 | a NOT NULL column with a default on the indexed table | copy of `tags` |
## | d7 | an index on posts | `CREATE INDEX` |
## | d8 | a changed CHECK on the indexed posts | copy of `posts`: ids and the sequence go on |
##
## Then the plan of a NOT NULL column on the referenced table: its file asks
## for the section by hand (no copy of a referenced table).
##
## MySQL (`run_my!`, 12.3) runs v1 to v8 of the generic versions. Its DDL is
## not transactional (03 R117): each statement is a section of its own, on
## the no-transaction path. Then:
##
## | Check | MySQL |
## | --- | --- |
## | v4 changes the type of a column that a CHECK reads (03 R153) | `MODIFY COLUMN`; the CHECK holds after |
## | v5 changes `LONGTEXT` to `VARCHAR(255)` for an index | the file asks for a check of the values |
## | v5 drops the index on `posts.author`, which a foreign key has | the key has its own index (03 R156): no error 1553 |
## | v6 changes a foreign key; v8 also drops the key of `posts.reviewer` | `DROP FOREIGN KEY` and `DROP INDEX` in one statement; `verify!` finds no index left |
## | v9 renames tables with constraints | the file asks for the constraint renames by hand |
## | a file whose second section fails | the error says that it may be applied in part (03 R130); a rerun skips the first section |
##
## SQL Server (`run_ms!`, 12.4) runs all ten generic versions, in place
## (`ALTER TABLE`, `sp_rename`, identity as a sequence), each section in a
## transaction under the application lock `sp_getapplock`. Then:
##
## | Check | SQL Server |
## | --- | --- |
## | v4 changes the type of a column that a CHECK reads (03 R153) | `ALTER COLUMN`; the CHECK holds after |
## | v11 adds a nullable column with a `unique_index` (03 R192) | a filtered index: many rows without the key; a repeated key is `Unique` with the index's name (2601) |
## | v12 makes the `unique` key `email` a `unique_index` of the same name, and the `unique_index` a plain index | the constraint is dropped before the index is made; a repeated email is `Unique` with its name |
## | a file whose second statement fails | the whole section rolls back: no table, no history row |
Migrations :: [].{

	Pg : Postgres.Db({})

	Lite : Sqlite.Db({})

	Duck : Duckdb.Db({})

	My : Mysql.Db({})

	Ms : Mssql.Db({})

	Outcome : { name : Str, problem : Try({}, Str) }

	pg_versions : List(List(Sql.Defined(Migrations.Pg)))
	pg_versions = [
		[user1_def({}), post1_def({})],
		[user2_def({}), post2_def({}), tag_def({})],
		[user2_def({}), post3_def({}), tag_def({})],
		[user2_def({}), post4_def({}), tag_def({})],
		[user5_def({}), post5_def({}), tag_def({})],
		[user5_def({}), post6_def({}), tag_def({})],
		[user7_def({}), post7_def({}), tag_def({})],
		[user7_def({}), post7_def({})],
		[member9_def({}), article9_def({})],
		[member10_def({}), article10_def({})],
	]

	lite_versions : List(List(Sql.Defined(Migrations.Lite)))
	lite_versions = [
		[user1_def({}), post1_def({})],
		[user2_def({}), post2_def({}), tag_def({})],
		[user2_def({}), post3_def({}), tag_def({})],
		[user2_def({}), post4_def({}), tag_def({})],
		[user5_def({}), post5_def({}), tag_def({})],
		[user5_def({}), post6_def({}), tag_def({})],
		[user7_def({}), post7_def({}), tag_def({})],
		[user7_def({}), post7_def({})],
		[member9_def({}), article9_def({})],
		[member10_def({}), article10_def({})],
	]

	## The statements the checks run, for one database. The reads are
	## generic functions; each dialect's record instantiates them in a
	## top-level constant, where they are translated.
	Queries(db) : {
		seed_users_posts : List(Sql.Prepared(db, Sql.Written)),
		seed_tags : List(Sql.Prepared(db, Sql.Written)),
		actives : Sql.Prepared(db, List((Str, Bool))),
		headlines : Sql.Prepared(db, List(Str)),
		scores : Sql.Prepared(db, List(I64)),
		tag_labels : Sql.Prepared(db, List(Str)),
		reviewers : Sql.Prepared(db, List(Try(I64, [Null]))),
		ranks : Sql.Prepared(db, List(I64)),
		delete_ann : Sql.Prepared(db, Sql.Written),
		delete_post_2 : Sql.Prepared(db, Sql.Written),
		history : Sql.Prepared(db, List({ name : Str, checksum : Str, sections : I64, done : I64 })),
		article_headlines : Sql.Prepared(db, List(Str)),
		delete_member_ann : Sql.Prepared(db, Sql.Written),
		add_member_cy : Sql.Prepared(db, Sql.Written),
		member_names : Sql.Prepared(db, List(Str)),
	}

	pg_queries : Migrations.Queries(Migrations.Pg)
	pg_queries = {
		seed_users_posts: [add_user("ann", "ann@x"), add_user("bob", "bob@x"), add_post(1, "hello", 5), add_post(2, "world", 7)],
		seed_tags: [add_tag(1, "x"), add_tag(2, "y")],
		actives: actives({}),
		headlines: headlines({}),
		scores: scores({}),
		tag_labels: tag_labels({}),
		reviewers: reviewers({}),
		ranks: ranks({}),
		delete_ann: delete_user("ann"),
		delete_post_2: delete_post(2),
		history: history_rows({}),
		article_headlines: article_headlines({}),
		delete_member_ann: delete_member("ann"),
		add_member_cy: add_member("cy", "cy@x"),
		member_names: member_names({}),
	}

	lite_queries : Migrations.Queries(Migrations.Lite)
	lite_queries = {
		seed_users_posts: [add_user("ann", "ann@x"), add_user("bob", "bob@x"), add_post(1, "hello", 5), add_post(2, "world", 7)],
		seed_tags: [add_tag(1, "x"), add_tag(2, "y")],
		actives: actives({}),
		headlines: headlines({}),
		scores: scores({}),
		tag_labels: tag_labels({}),
		reviewers: reviewers({}),
		ranks: ranks({}),
		delete_ann: delete_user("ann"),
		delete_post_2: delete_post(2),
		history: history_rows({}),
		article_headlines: article_headlines({}),
		delete_member_ann: delete_member("ann"),
		add_member_cy: add_member("cy", "cy@x"),
		member_names: member_names({}),
	}

	my_versions : List(List(Sql.Defined(Migrations.My)))
	my_versions = [
		[user1_def({}), post1_def({})],
		[user2_def({}), post2_def({}), tag_def({})],
		[user2_def({}), post3_def({}), tag_def({})],
		[user2_def({}), post4_def({}), tag_def({})],
		[user5_def({}), post5_def({}), tag_def({})],
		[user5_def({}), post6_def({}), tag_def({})],
		[user7_def({}), post7_def({}), tag_def({})],
		[user7_def({}), my_post8_def({})],
		[member9_def({}), article9_def({})],
	]

	my_queries : Migrations.Queries(Migrations.My)
	my_queries = {
		seed_users_posts: [add_user("ann", "ann@x"), add_user("bob", "bob@x"), add_post(1, "hello", 5), add_post(2, "world", 7)],
		seed_tags: [add_tag(1, "x"), add_tag(2, "y")],
		actives: actives({}),
		headlines: headlines({}),
		scores: scores({}),
		tag_labels: tag_labels({}),
		reviewers: reviewers({}),
		ranks: ranks({}),
		delete_ann: delete_user("ann"),
		delete_post_2: delete_post(2),
		history: history_rows({}),
		article_headlines: article_headlines({}),
		delete_member_ann: delete_member("ann"),
		add_member_cy: add_member("cy", "cy@x"),
		member_names: member_names({}),
	}

	ms_versions : List(List(Sql.Defined(Migrations.Ms)))
	ms_versions = [
		[user1_def({}), post1_def({})],
		[user2_def({}), post2_def({}), tag_def({})],
		[user2_def({}), post3_def({}), tag_def({})],
		[user2_def({}), post4_def({}), tag_def({})],
		[user5_def({}), post5_def({}), tag_def({})],
		[user5_def({}), post6_def({}), tag_def({})],
		[user7_def({}), post7_def({}), tag_def({})],
		[user7_def({}), post7_def({})],
		[member9_def({}), article9_def({})],
		[member10_def({}), article10_def({})],
		[member11_def({}), article11_def({})],
		[member12_def({}), article11_def({})],
	]

	ms_queries : Migrations.Queries(Migrations.Ms)
	ms_queries = {
		seed_users_posts: [add_user("ann", "ann@x"), add_user("bob", "bob@x"), add_post(1, "hello", 5), add_post(2, "world", 7)],
		seed_tags: [add_tag(1, "x"), add_tag(2, "y")],
		actives: actives({}),
		headlines: headlines({}),
		scores: scores({}),
		tag_labels: tag_labels({}),
		reviewers: reviewers({}),
		ranks: ranks({}),
		delete_ann: delete_user("ann"),
		delete_post_2: delete_post(2),
		history: history_rows({}),
		article_headlines: article_headlines({}),
		delete_member_ann: delete_member("ann"),
		add_member_cy: add_member("cy", "cy@x"),
		member_names: member_names({}),
	}

	## Runs the SQL Server checks on `conn`, a fresh database (12.4). The
	## result is the number of checks that failed.
	run_ms! : Sql.Conn(Migrations.Ms), (Migrations.Outcome => {}) => Try(U64, Str)
	run_ms! = |conn, report!| {
		q = Migrations.ms_queries
		var $failed = 0
		var $state = { snapshot: "", files: [] }
		v = |i| Migrations.ms_versions.get(i) ?? []
		for i in 0.U64..<ms_steps.len() {
			s = ms_steps.get(i) ?? { name: "?", mode: KeepData, renames: [], tables: [], edit: Bool.False }
			x = advance!(conn, $state, v(i), s)?
			$state = { snapshot: x.snapshot, files: x.files }
			more = after_step!(conn, q, i, Bool.False, $state.files)?
			# 03 R153: the CHECK on the column whose type changed still holds.
			checked = if (i == 3) [equal("v4: the CHECK on the changed column holds", conn.run!(add_headline(1, "neg", -1)).map_ok(|_| {}), Err(Server(Check)))] else []
			keyed = ms_unique_index!(conn, i)
			for o in x.outcomes.concat(more).concat(checked).concat(keyed) {
				report!(o)
				if o.problem.is_err() {
					$failed = $failed + 1
				}
			}
		}
		again = conn.migrate!($state.files)
		history = conn.run!(q.history)
		want = $state.files.map(|m| { name: m.name(), checksum: m.checksum(), sections: m.sections().to_i64_wrap(), done: m.sections().to_i64_wrap() })
		drift = conn.verify!(v(0)).map_ok(|ds| !ds.is_empty())
		# DDL in a transaction: a section whose second statement fails keeps nothing.
		broken = Sql.migration(
			"0099_broken",
			\\-- reify-sql migration 0099_broken dialect mssql from x
			\\CREATE TABLE [broken_first] ([id] BIGINT NOT NULL, PRIMARY KEY ([id]));
			\\ALTER TABLE [no_such_table] ADD [x] BIGINT;
			\\
		).map_err(Str.inspect)?
		failed_once = conn.migrate!($state.files.append(broken))
		kept = conn.run!(q.history).map_ok(|rows| rows.keep_if(|r| r.name == "0099_broken").len())
		last = [
			equal("a second run applies nothing", again, Ok({ ran: [], adopted: [], ahead: [] })),
			equal("the history has each file, complete, with its checksum", history, Ok(want)),
			equal("verify! reports a schema the database does not have", drift, Ok(Bool.True)),
			named("a failed section is an error", failed_once.is_err(), failed_once),
			equal("a failed section keeps no history row", kept, Ok(0)),
			# Had the table stayed, the rerun would fail on `CREATE TABLE` (2714), not on the same statement.
			equal("a failed section keeps no table: a rerun fails at the same statement", conn.migrate!($state.files.append(broken)).map_err(Str.inspect), failed_once.map_err(Str.inspect)),
		]
		for o in last {
			report!(o)
			if o.problem.is_err() {
				$failed = $failed + 1
			}
		}
		Ok($failed)
	}

	## Runs the MySQL checks on `conn`, a fresh database (12.3). The result is
	## the number of checks that failed.
	run_my! : Sql.Conn(Migrations.My), (Migrations.Outcome => {}) => Try(U64, Str)
	run_my! = |conn, report!| {
		q = Migrations.my_queries
		var $failed = 0
		var $state = { snapshot: "", files: [] }
		v = |i| Migrations.my_versions.get(i) ?? []
		for i in 0.U64..<my_steps.len() {
			s = my_steps.get(i) ?? { name: "?", mode: KeepData, renames: [], tables: [], edit: Bool.False }
			x = advance!(conn, $state, v(i), s)?
			$state = { snapshot: x.snapshot, files: x.files }
			more = after_step!(conn, q, i, Bool.False, $state.files)?
			# 03 R153: the CHECK on the column whose type changed still holds.
			checked = if (i == 3) [equal("v4: the CHECK on the changed column holds", conn.run!(add_headline(1, "neg", -1)).map_ok(|_| {}), Err(Server(Check)))] else []
			for o in x.outcomes.concat(more).concat(checked) {
				report!(o)
				if o.problem.is_err() {
					$failed = $failed + 1
				}
			}
		}
		# v9: MySQL cannot rename a constraint; the file asks for it by hand.
		planned9 = Sql.plan($state.snapshot, v(8)).map_err(Str.inspect)?
		members9 = planned9.renaming_table("users", "members").map_err(Str.inspect)?
		articles9 = members9.renaming_table("posts", "articles").map_err(Str.inspect)?
		text9 = articles9.to_file("0009_rename_tables", KeepData)
		renames = (text9.contains("a rename of a constraint (drop it and add it with its new name) has no form on mysql"), Sql.migration("0009_rename_tables", text9).is_err())
		again = conn.migrate!($state.files)
		history = conn.run!(q.history)
		want = $state.files.map(|m| { name: m.name(), checksum: m.checksum(), sections: m.sections().to_i64_wrap(), done: m.sections().to_i64_wrap() })
		drift = conn.verify!(v(0)).map_ok(|ds| !ds.is_empty())
		# 03 R130: the second section fails after the first committed.
		broken = Sql.migration(
			"0099_broken",
			\\-- reify-sql migration 0099_broken dialect mysql from x
			\\CREATE TABLE `broken_first` (`id` BIGINT NOT NULL, PRIMARY KEY (`id`));
			\\-- reify: commit
			\\ALTER TABLE `no_such_table` ADD COLUMN `x` BIGINT;
			\\
		).map_err(Str.inspect)?
		failed_once = conn.migrate!($state.files.append(broken))
		failed_again = conn.migrate!($state.files.append(broken))
		in_part = |r| match r {
			Err(Migration({ name: "0099_broken", problem: Text(why) })) => why.starts_with("mysql DDL is not transactional: section 2 of `0099_broken` may be applied in part")
			_ => Bool.False
		}
		partial = conn.run!(q.history).map_ok(|rows| rows.keep_if(|r| r.name == "0099_broken").map(|r| (r.sections, r.done)))
		last = [
			equal("v9: the constraint renames are asked for by hand, and the file is refused until written", renames, (Bool.True, Bool.True)),
			equal("a second run applies nothing", again, Ok({ ran: [], adopted: [], ahead: [] })),
			equal("the history has each file, complete, with its checksum", history, Ok(want)),
			equal("verify! reports a schema the database does not have", drift, Ok(Bool.True)),
			named("a failed section: the error says the file may be applied in part", in_part(failed_once), failed_once),
			equal("a failed section: the history has the first section done", partial, Ok([(2, 1)])),
			named("a rerun skips the done section and fails at the same one", in_part(failed_again), failed_again),
		]
		for o in last {
			report!(o)
			if o.problem.is_err() {
				$failed = $failed + 1
			}
		}
		Ok($failed)
	}

	## Runs every check on `conn`, a fresh database, and reports each one with
	## `report!`. `sqlite` adds the rebuild whose key check fails. The result
	## is the number of checks that failed.
	run_all! : Sql.Conn(Sql.Db(d, c)), List(List(Sql.Defined(Sql.Db(d, c)))), Migrations.Queries(Sql.Db(d, c)), Bool, (Migrations.Outcome => {}) => Try(U64, Str) where [d.Sql.Dialect]
	run_all! = |conn, versions, q, sqlite, report!| {
		var $out = []
		var $failed = 0
		var $state = { snapshot: "", files: [] }
		v = |i| versions.get(i) ?? []
		for i in 0.U64..<steps.len() {
			s = steps.get(i) ?? { name: "?", mode: KeepData, renames: [], tables: [], edit: Bool.False }
			x = advance!(conn, $state, v(i), s)?
			$state = { snapshot: x.snapshot, files: x.files }
			# Reported at once, so that a step that cannot go on shows why.
			for o in x.outcomes {
				report!(o)
			}
			$failed = $failed + x.outcomes.keep_if(|o| o.problem.is_err()).len()
			$out = $out.concat(after_step!(conn, q, i, sqlite, $state.files)?)
		}

		# The whole list again: nothing runs.
		again = conn.migrate!($state.files)
		$out = $out.append(equal("a second run applies nothing", again, Ok({ ran: [], adopted: [], ahead: [] })))
		# The history: one row per file, complete, with the file's checksum.
		history = conn.run!(q.history)
		want = $state.files.map(|m| { name: m.name(), checksum: m.checksum(), sections: m.sections().to_i64_wrap(), done: m.sections().to_i64_wrap() })
		$out = $out.append(equal("the history has each file, complete, with its checksum", history, Ok(want)))
		# A file the database applied, whose text changed, is refused.
		edited = $state.files.map_try(|m| if (m.name() == "0001_init") Sql.migration("0001_init", "-- reify-sql migration 0001_init dialect ${m.dialect_name()} from x\nSELECT 1;\n") else Ok(m))
		changed = match edited {
			Ok(list) => conn.migrate!(list)
			Err(e) => Err(e)
		}
		$out = $out.append(equal("an applied file whose text changed is refused", changed, Err(Migration({ name: "0001_init", problem: Changed }))))
		# A file of the list missing before an applied one is refused.
		gap = conn.migrate!($state.files.drop_first(1))
		$out = $out.append(equal("a history row that no file has is ahead", gap.map_ok(|a| a.ahead), Ok(["0001_init"])))
		# The live schema against an older schema: verify! reports the drift.
		drift = conn.verify!(v(0)).map_ok(|ds| !ds.is_empty())
		$out = $out.append(equal("verify! reports a schema the database does not have", drift, Ok(Bool.True)))
		# 03 R76: drift that no KeepData file kept is not accepted.
		other = conn.verify!(v(0)).map_ok(|ds| Sql.kept_drift(ds, ["members.rank"]).other.is_empty())
		$out = $out.append(equal("kept_drift does not accept drift that no KeepData file kept", other, Ok(Bool.False)))
		# The snapshot check fails when the schema changes without a file.
		$out = $out.append(equal("the snapshot check fails for a schema with no file", Sql.check($state.snapshot, v(6)).is_err(), Bool.True))

		for o in $out {
			report!(o)
			if o.problem.is_err() {
				$failed = $failed + 1
			}
		}
		Ok($failed)
	}

	## The DuckDB versions (`run_duck!`).
	duck_versions : List(List(Sql.Defined(Migrations.Duck)))
	duck_versions = [
		[duser1_def({}), dpost1_def({}), dtag1_def({})],
		[duser2_def({}), dpost2_def({}), dtag1_def({})],
		[duser2_def({}), dpost3_def({}), dtag1_def({})],
		[duser2_def({}), dpost4_def({}), dtag1_def({})],
		[duser2_def({}), dpost5_def({}), dtag1_def({})],
		[duser2_def({}), dpost5_def({}), dtag6_def({})],
		[duser2_def({}), dpost7_def({}), dtag6_def({})],
		[duser2_def({}), dpost8_def({}), dtag6_def({})],
	]

	## A NOT NULL column on the referenced `users`: DuckDB cannot make it.
	duck_rank : List(Sql.Defined(Migrations.Duck))
	duck_rank = [duser9_def({}), dpost8_def({}), dtag6_def({})]

	## Runs the DuckDB checks on `conn`, a fresh database (03 R132). The
	## result is the number of checks that failed.
	run_duck! : Sql.Conn(Migrations.Duck), (Migrations.Outcome => {}) => Try(U64, Str)
	run_duck! = |conn, report!| {
		var $failed = 0
		var $state = { snapshot: "", files: [] }
		v = |i| Migrations.duck_versions.get(i) ?? []
		for i in 0.U64..<duck_steps.len() {
			s = duck_steps.get(i) ?? { name: "?", mode: KeepData, renames: [], tables: [], edit: Bool.False }
			x = advance!(conn, $state, v(i), s)?
			$state = { snapshot: x.snapshot, files: x.files }
			checks = x.outcomes.concat(duck_after!(conn, i)?)
			for o in checks {
				report!(o)
				if o.problem.is_err() {
					$failed = $failed + 1
				}
			}
		}
		# A change that DuckDB cannot make on a referenced table: the file asks
		# for the section by hand, and is refused until a person writes it.
		refused = match Sql.plan($state.snapshot, Migrations.duck_rank) {
			Ok(p) => {
				text = p.to_file("0009_users_rank", KeepData)
				(text.contains("reference \"users\" with a foreign key, and DuckDB cannot drop a referenced table"), Sql.migration("0009_users_rank", text).is_err())
			}
			Err(_) => (Bool.False, Bool.False)
		}
		again = conn.migrate!($state.files)
		history = conn.run!(duck_history)
		want = $state.files.map(|m| { name: m.name(), checksum: m.checksum(), sections: m.sections().to_i64_wrap(), done: m.sections().to_i64_wrap() })
		drift = conn.verify!(v(0)).map_ok(|ds| !ds.is_empty())
		last = [
			equal("a referenced table's change asks for the section by hand, and the file is refused until written", refused, (Bool.True, Bool.True)),
			equal("a second run applies nothing", again, Ok({ ran: [], adopted: [], ahead: [] })),
			equal("the history has each file, complete, with its checksum", history, Ok(want)),
			equal("verify! reports a schema the database does not have", drift, Ok(Bool.True)),
		]
		for o in last {
			report!(o)
			if o.problem.is_err() {
				$failed = $failed + 1
			}
		}
		Ok($failed)
	}

	# ------------------------------------------------------------------
	# Defaults and checks in `verify!` (03 R220 to R223).

	pg_shapes : List(Sql.Defined(Migrations.Pg))
	pg_shapes = [shape_team_def({}), shape_kinds_def({}), gauge_def({}), shape_doc_def({})]

	pg_shapes_create : Sql.Prepared(Migrations.Pg, {})
	pg_shapes_create = Sql.create(Migrations.pg_shapes)

	lite_shapes : List(Sql.Defined(Migrations.Lite))
	lite_shapes = [shape_team_def({}), shape_kinds_def({}), gauge_def({})]

	lite_shapes_create : Sql.Prepared(Migrations.Lite, {})
	lite_shapes_create = Sql.create(Migrations.lite_shapes)

	duck_shapes : List(Sql.Defined(Migrations.Duck))
	duck_shapes = [shape_team_def({}), shape_kinds_def({}), gauge_def({}), shape_doc_def({})]

	duck_shapes_create : Sql.Prepared(Migrations.Duck, {})
	duck_shapes_create = Sql.create(Migrations.duck_shapes)

	my_shapes : List(Sql.Defined(Migrations.My))
	my_shapes = [shape_team_def({}), shape_kinds_def({}), gauge_def({}), shape_doc_def({})]

	my_shapes_create : Sql.Prepared(Migrations.My, {})
	my_shapes_create = Sql.create(Migrations.my_shapes)

	ms_shapes : List(Sql.Defined(Migrations.Ms))
	ms_shapes = [shape_team_def({}), shape_kinds_def({}), gauge_def({}), shape_doc_def({})]

	ms_shapes_create : Sql.Prepared(Migrations.Ms, {})
	ms_shapes_create = Sql.create(Migrations.ms_shapes)

	## What `verify!` reports on `gauges` after `drift_file`: the changed
	## default, the changed check and the dropped one. DuckDB names a check
	## after its column, not as the schema does, so its changed check is a
	## missing one and an extra one.
	named_drift : List(Str)
	named_drift = ["DefaultChanged level", "CheckChanged gauges_level_range", "CheckMissing gauges_label_named"]

	duck_drift : List(Str)
	duck_drift = ["DefaultChanged level", "CheckMissing gauges_level_range", "CheckMissing gauges_label_named", "ExtraCheck"]

	## The checks of 03 R220 to R223 on `conn`: the shapes' tables (each kind
	## of default and check the package writes), made with `Sql.create`, have
	## no drift; then a file remakes `gauges` with another default for
	## `level`, another range in `gauges_level_range` and no
	## `gauges_label_named`, and `shape_teams` with a `LIKE` check, which
	## `verify!` reports as `want` and as one check not compared. The result
	## is the number of checks that failed.
	exprs! : Sql.Conn(Sql.Db(d, c)), Sql.Prepared(Sql.Db(d, c), {}), List(Sql.Defined(Sql.Db(d, c))), Str, List(Str), (Migrations.Outcome => {}) => U64 where [d.Sql.Dialect]
	exprs! = |conn, create, shapes, dialect, want, report!| {
		made = conn.run!(create).map_ok(|_| {}).map_err(Str.inspect)
		fresh = conn.verify!(shapes).map_ok(|ds| shape_drift(ds).map(Sql.drift_text)).map_err(Str.inspect)
		applied = apply_drift!(conn, create, dialect)
		after = conn.verify!(shapes).map_ok(shape_drift).map_err(Str.inspect)
		outcomes = [
			equal("defaults and checks: the shapes are made with Sql.create", made, Ok({})),
			equal("defaults and checks: verify! finds no drift and nothing it cannot read on a fresh database", fresh, Ok([])),
			equal("defaults and checks: the file that changes them is applied", applied, Ok({})),
			equal("defaults and checks: verify! reports the changed default, the changed check and the dropped one", after.map_ok(|ds| ds.keep_oks(kind_of)), Ok(want)),
			equal("defaults and checks: a check verify! cannot read is not compared, and is not drift", after.map_ok(|ds| Sql.kept_drift(ds, []).not_compared.map(Sql.drift_text).map(|t| t.contains("on `shape_teams` is not compared"))), Ok([Bool.True])),
		]
		var $failed = 0
		for o in outcomes {
			report!(o)
			if o.problem.is_err() {
				$failed = $failed + 1
			}
		}
		$failed
	}

	# ------------------------------------------------------------------
	# Which key a unique violation names (03 R270, R271).

	pg_uniques : List(Sql.Defined(Migrations.Pg))
	pg_uniques = [uq_person_def({}), uq_pair_def({})]

	lite_uniques : List(Sql.Defined(Migrations.Lite))
	lite_uniques = [uq_person_def({}), uq_pair_def({})]

	duck_uniques : List(Sql.Defined(Migrations.Duck))
	duck_uniques = [uq_person_def({}), uq_pair_def({})]

	my_uniques : List(Sql.Defined(Migrations.My))
	my_uniques = [uq_person_def({}), uq_pair_def({})]

	ms_uniques : List(Sql.Defined(Migrations.Ms))
	ms_uniques = [uq_person_def({}), uq_pair_def({})]

	pg_uniques_create : Sql.Prepared(Migrations.Pg, {})
	pg_uniques_create = Sql.create(Migrations.pg_uniques)

	lite_uniques_create : Sql.Prepared(Migrations.Lite, {})
	lite_uniques_create = Sql.create(Migrations.lite_uniques)

	duck_uniques_create : Sql.Prepared(Migrations.Duck, {})
	duck_uniques_create = Sql.create(Migrations.duck_uniques)

	my_uniques_create : Sql.Prepared(Migrations.My, {})
	my_uniques_create = Sql.create(Migrations.my_uniques)

	ms_uniques_create : Sql.Prepared(Migrations.Ms, {})
	ms_uniques_create = Sql.create(Migrations.ms_uniques)

	## The checks of 03 R270 on `conn`: a write that repeats a `unique`, a
	## `unique_index`, a composite primary key and a composite `unique` (its
	## columns in another order than the table's) fails with a `Unique`
	## error that `Sql.unique_columns` maps to that key's table and columns;
	## on an engine that names no key (`keyed` false: DuckDB, 03 R137) each
	## is `Unnamed`. The result is the number of checks that failed.
	uniques! : Sql.Conn(Sql.Db(d, c)), Sql.Prepared(Sql.Db(d, c), {}), List(Sql.Defined(Sql.Db(d, c))), Bool, (Migrations.Outcome => {}) => U64 where [d.Sql.Dialect]
	uniques! = |conn, create, schema, keyed, report!| {
		key! = |write| match conn.run!(write) {
			Ok(_) => Err(NotInSchema("the write did not fail"))
			Err(e) => Sql.unique_columns(schema, e)
		}
		want = |table, columns| if (keyed) Ok({ table, columns }) else Err(Unnamed)
		made = conn.run!(create).map_ok(|_| {}).map_err(Str.inspect)
		first = conn.run!(uq_add_person("ann@example.com", "B-1")).map_ok(|_| {}).map_err(Str.inspect)
		pair = conn.run!(uq_add_pair(1, 2, "p", "q")).map_ok(|_| {}).map_err(Str.inspect)
		outcomes = [
			equal("unique keys: the tables are made, and the first rows written", (made, first, pair), (Ok({}), Ok({}), Ok({}))),
			equal("unique keys: a repeated email names uq_people (email), a `unique`", key!(uq_add_person("ann@example.com", "B-2")), want("uq_people", ["email"])),
			equal("unique keys: a repeated badge names uq_people (badge), a `unique_index`", key!(uq_add_person("bob@example.com", "B-1")), want("uq_people", ["badge"])),
			equal("unique keys: a repeated (a, b) names uq_pairs (a, b), the primary key", key!(uq_add_pair(1, 2, "r", "s")), want("uq_pairs", ["a", "b"])),
			equal("unique keys: a repeated (y, x) names uq_pairs (y, x), a composite `unique`", key!(uq_add_pair(3, 4, "p", "q")), want("uq_pairs", ["y", "x"])),
		]
		var $failed = 0
		for o in outcomes {
			report!(o)
			if o.problem.is_err() {
				$failed = $failed + 1
			}
		}
		$failed
	}
}

# ---------------------------------------------------------------------------
# The steps.

Step : { name : Str, mode : [KeepData, DropData], renames : List((Str, Str, Str)), tables : List((Str, Str)), edit : Bool }

steps : List(Step)
steps = [
	{ name: "0001_init", mode: KeepData, renames: [], tables: [], edit: Bool.False },
	{ name: "0002_tags_active_note", mode: KeepData, renames: [], tables: [], edit: Bool.False },
	{ name: "0003_drop_note_rename_title", mode: DropData, renames: [("posts", "title", "headline")], tables: [], edit: Bool.False },
	{ name: "0004_score_i64", mode: KeepData, renames: [], tables: [], edit: Bool.False },
	{ name: "0005_indexes", mode: KeepData, renames: [], tables: [], edit: Bool.False },
	{ name: "0006_foreign_keys", mode: KeepData, renames: [], tables: [], edit: Bool.False },
	{ name: "0007_rank", mode: KeepData, renames: [], tables: [], edit: Bool.True },
	{ name: "0008_drop_tags", mode: DropData, renames: [], tables: [], edit: Bool.False },
	{ name: "0009_rename_tables", mode: KeepData, renames: [], tables: [("users", "members"), ("posts", "articles")], edit: Bool.False },
	{ name: "0010_keep_rank", mode: KeepData, renames: [], tables: [], edit: Bool.False },
]

## Plans one version from the snapshot, writes and reads its file (filling
## the edit a person would write), applies the whole list, and checks the
## live schema and the snapshot.
advance! : Sql.Conn(Sql.Db(d, c)), { snapshot : Str, files : List(Sql.Migration) }, List(Sql.Defined(Sql.Db(d, c))), Step => Try({ snapshot : Str, files : List(Sql.Migration), outcomes : List(Migrations.Outcome) }, Str) where [d.Sql.Dialect]
advance! = |conn, state, schema, step| {
	planned = Sql.plan(state.snapshot, schema).map_err(Str.inspect)?
	first = step.tables.fold_try(planned, |acc, (a, b)| acc.renaming_table(a, b)).map_err(Str.inspect)?
	p = step.renames.fold_try(first, |acc, (t, a, b)| acc.renaming(t, a, b)).map_err(Str.inspect)?
	written = p.to_file(step.name, step.mode)
	refused = Sql.migration(step.name, written)
	# What a person does with a `-- reify: edit` line: write the value, remove the line.
	text = if (step.edit) filled(written) else written
	file = Sql.migration(step.name, text).map_err(Str.inspect)?
	snapshot = p.snapshot(step.mode)
	files = state.files.append(file)
	applied = conn.migrate!(files)
	drift = conn.verify!(schema).map_ok(|ds| ds.map(Sql.drift_text))
	# What `KeepData` kept is in the database and not in the schema.
	pending = (Sql.check(snapshot, schema) ?? { pending_drops: [] }).pending_drops
	kept = pending.map(
		|d| match d.split_first(".") {
			Ok(_) => "the column `${d}` is not in the schema"
			Err(_) => "the table `${d}` is not in the schema"
		},
	)
	# The deploy step of 03 R76: the kept drift passes, nothing else is left.
	split = conn.verify!(schema).map_ok(|ds| Sql.kept_drift(ds, pending)).map_ok(|x| (x.kept.map(Sql.drift_text), x.other.len()))
	outcomes = [
		equal("${step.name}: the edit is refused until written", refused.is_err(), step.edit),
		equal("${step.name}: applied", applied, Ok({ ran: [step.name], adopted: [], ahead: [] })),
		equal("${step.name}: verify! finds no drift but what KeepData kept", drift, Ok(kept)),
		equal("${step.name}: kept_drift accepts what KeepData kept, and finds no other drift", split, Ok((kept, 0))),
		equal("${step.name}: the snapshot check passes", Sql.check(snapshot, schema).is_ok(), Bool.True),
	]
	Ok({ snapshot, files, outcomes })
}

# The MySQL steps (`run_my!`): v5 changes the type of an indexed text, which
# the file asks to check by hand.
my_steps : List(Step)
my_steps = steps.take_first(8).map(|s| if (s.name == "0005_indexes") { ..s, edit: Bool.True } else s)

# The SQL Server steps (`run_ms!`): v5 changes `NVARCHAR(MAX)` to `NVARCHAR(450)`
# for an index, which the file asks to check by hand. v11 and v12: a
# `unique_index` (03 R192).
ms_steps : List(Step)
ms_steps = steps.map(|s| if (s.name == "0005_indexes") { ..s, edit: Bool.True } else s).concat([
	{ name: "0011_unique_index", mode: KeepData, renames: [], tables: [], edit: Bool.False },
	{ name: "0012_unique_to_index", mode: KeepData, renames: [], tables: [], edit: Bool.False },
])

## The checks of v11 and v12 on SQL Server (03 R192): the filtered index lets
## many rows leave the key absent, refuses a repeated key with the index's
## name (2601), and the `unique` key made a `unique_index` keeps its name.
ms_unique_index! : Sql.Conn(Migrations.Ms), U64 => List(Migrations.Outcome)
ms_unique_index! = |conn, i| match i {
	10 => {
		dee = conn.run!(add_member("dee", "dee@x")).map_ok(|_| {})
		eve = conn.run!(add_member("eve", "eve@x")).map_ok(|_| {})
		first = conn.run!(add_member_phone("fay", "fay@x", "555")).map_ok(|_| {})
		again = conn.run!(add_member_phone("gus", "gus@x", "555")).map_ok(|_| {})
		[
			equal("v11: two rows without the unique_index key", (dee, eve), (Ok({}), Ok({}))),
			equal("v11: a row with the key", first, Ok({})),
			equal("v11: a repeated key is refused with the index's name", again, Err(Server(Unique({ constraint: "members_phone_unique" })))),
		]
	}
	11 => {
		email = conn.run!(add_member("ann2", "ann@x")).map_ok(|_| {})
		phone = conn.run!(add_member_phone("hal", "hal@x", "555")).map_ok(|_| {})
		[
			equal("v12: a repeated email is refused with the key's name", email, Err(Server(Unique({ constraint: "members_email_unique" })))),
			equal("v12: the plain index of phone takes a repeated phone", phone, Ok({})),
		]
	}
	_ => []
}

named : Str, Bool, a -> Migrations.Outcome
named = |name, ok, got| { name, problem: if (ok) Ok({}) else Err("got ${Str.inspect(got)}") }

# ---------------------------------------------------------------------------
# The DuckDB versions (`run_duck!`).

duck_steps : List(Step)
duck_steps = [
	{ name: "0001_init", mode: KeepData, renames: [], tables: [], edit: Bool.False },
	{ name: "0002_nullable_columns", mode: KeepData, renames: [], tables: [], edit: Bool.False },
	{ name: "0003_drop_note_rename_title", mode: DropData, renames: [("posts", "title", "headline")], tables: [], edit: Bool.False },
	{ name: "0004_score_i64", mode: KeepData, renames: [], tables: [], edit: Bool.False },
	{ name: "0005_rank", mode: KeepData, renames: [], tables: [], edit: Bool.True },
	{ name: "0006_copy_tags", mode: KeepData, renames: [], tables: [], edit: Bool.False },
	{ name: "0007_posts_index", mode: KeepData, renames: [], tables: [], edit: Bool.False },
	{ name: "0008_copy_posts", mode: KeepData, renames: [], tables: [], edit: Bool.False },
]

DUser2 : { id : I64, name : Str, email : Str, nick : Try(Str, [Null]) }

NewDUser2 : { name : Str, email : Str, nick : Try(Str, [Null]) }

DUser9 : { id : I64, name : Str, email : Str, nick : Try(Str, [Null]), rank : I64 }

NewDUser9 : { name : Str, email : Str, nick : Try(Str, [Null]), rank : I64 }

DPost5 : { id : I64, author : I64, headline : Str, score : I64, rank : I64 }

NewDPost5 : { author : I64, headline : Str, score : I64, rank : I64 }

DTag6 : { post : I64, label : Str, weight : I64 }

NewDTag6 : { post : I64, label : Str, weight ?: I64 }

dusers2 : {} -> Sql.Table(db, DUser2, NewDUser2)
dusers2 = |{}| Sql.table("users")

dusers9 : {} -> Sql.Table(db, DUser9, NewDUser9)
dusers9 = |{}| Sql.table("users")

dposts5 : {} -> Sql.Table(db, DPost5, NewDPost5)
dposts5 = |{}| Sql.table("posts")

dtags1 : {} -> Sql.Table(db, Tag, Tag)
dtags1 = |{}| Sql.table("tags")

dtags6 : {} -> Sql.Table(db, DTag6, NewDTag6)
dtags6 = |{}| Sql.table("tags")

duser1_def = |{}| users1({}).define().identity(|u| u.id).unique(|u| u.email).done()

duser2_def = |{}| dusers2({}).define().identity(|u| u.id).unique(|u| u.email).done()

duser9_def = |{}| dusers9({}).define().identity(|u| u.id).unique(|u| u.email).done()

dpost1_def = |{}| posts1({}).define().identity(|p| p.id).references(|p| p.author, users1({}), |u| u.id, NoAction).check("posts_score_positive", |p| p.score >= 0).done()

dpost2_def = |{}| posts2({}).define().identity(|p| p.id).references(|p| p.author, dusers2({}), |u| u.id, NoAction).check("posts_score_positive", |p| p.score >= 0).done()

dpost3_def = |{}| posts3({}).define().identity(|p| p.id).references(|p| p.author, dusers2({}), |u| u.id, NoAction).check("posts_score_positive", |p| p.score >= 0).done()

dpost4_def = |{}| posts4({}).define().identity(|p| p.id).references(|p| p.author, dusers2({}), |u| u.id, NoAction).check("posts_score_positive", |p| p.score >= 0).done()

dpost5_def = |{}| dposts5({}).define().identity(|p| p.id).references(|p| p.author, dusers2({}), |u| u.id, NoAction).check("posts_score_positive", |p| p.score >= 0).done()

dpost7_def = |{}| dposts5({}).define().identity(|p| p.id).references(|p| p.author, dusers2({}), |u| u.id, NoAction).check("posts_score_positive", |p| p.score >= 0).index(|p| p.author).done()

dpost8_def = |{}| dposts5({}).define().identity(|p| p.id).references(|p| p.author, dusers2({}), |u| u.id, NoAction).check("posts_score_positive", |p| p.score >= 0).check("posts_score_small", |p| p.score <= 1000000).index(|p| p.author).done()

dtag1_def = |{}| dtags1({}).define().primary_key(|t| (t.post, t.label)).index(|t| t.label).done()

dtag6_def = |{}| dtags6({}).define().primary_key(|t| (t.post, t.label)).default(|t| t.weight, 1).index(|t| t.label).done()

## The statements of the DuckDB checks, translated here for DuckDB.
duck_seed : List(Sql.Prepared(Migrations.Duck, Sql.Written))
duck_seed = [add_user("ann", "ann@x"), add_user("bob", "bob@x"), add_post(1, "hello", 5), add_post(2, "world", 7), Sql.insert(dtags1({}), { post: 1, label: "x" }).ready(), Sql.insert(dtags1({}), { post: 2, label: "y" }).ready()]

duck_ids : Sql.Prepared(Migrations.Duck, List(I64))
duck_ids = Sql.from(posts1({})).select(|p| { id: p.id }).order_by(|r| r.id, Asc).ready().map(|rows| rows.map(|r| r.id))

duck_nicks : Sql.Prepared(Migrations.Duck, List(Try(Str, [Null])))
duck_nicks = Sql.from(dusers2({})).select(|u| { name: u.name, nick: u.nick }).order_by(|r| r.name, Asc).ready().map(|rows| rows.map(|r| r.nick))

duck_headlines : Sql.Prepared(Migrations.Duck, List(Str))
duck_headlines = headlines({})

duck_scores : Sql.Prepared(Migrations.Duck, List(I64))
duck_scores = scores({})

duck_ranks : Sql.Prepared(Migrations.Duck, List(I64))
duck_ranks = Sql.from(dposts5({})).select(|p| { id: p.id, rank: p.rank }).order_by(|r| r.id, Asc).ready().map(|rows| rows.map(|r| r.rank))

duck_add_tag : Sql.Prepared(Migrations.Duck, Sql.Written)
duck_add_tag = Sql.insert(dtags6({}), { post: 2, label: "z" }).ready()

duck_weights : Sql.Prepared(Migrations.Duck, List((Str, I64)))
duck_weights = Sql.from(dtags6({})).select(|t| { label: t.label, weight: t.weight }).order_by(|r| r.label, Asc).ready().map(|rows| rows.map(|r| (r.label, r.weight)))

duck_add_post : Sql.Prepared(Migrations.Duck, Sql.Written)
duck_add_post = Sql.insert(dposts5({}), { author: 1, headline: "again", score: 3, rank: 1 }).ready()

duck_add_big : Sql.Prepared(Migrations.Duck, Sql.Written)
duck_add_big = Sql.insert(dposts5({}), { author: 1, headline: "big", score: 2000000, rank: 1 }).ready()

duck_posts : Sql.Prepared(Migrations.Duck, List((I64, Str)))
duck_posts = Sql.from(dposts5({})).select(|p| { id: p.id, headline: p.headline }).order_by(|r| r.id, Asc).ready().map(|rows| rows.map(|r| (r.id, r.headline)))

duck_history : Sql.Prepared(Migrations.Duck, List({ name : Str, checksum : Str, sections : I64, done : I64 }))
duck_history = history_rows({})

## The data each DuckDB version must keep, after its file is applied.
duck_after! : Sql.Conn(Migrations.Duck), U64 => Try(List(Migrations.Outcome), Str)
duck_after! = |conn, i| match i {
	0 => {
		for p in duck_seed {
			_ = conn.run!(p).map_err(Str.inspect)?
		}
		Ok([equal("d1: identity columns are sequences", conn.run!(duck_ids), Ok([1, 2]))])
	}
	1 => Ok([equal("d2: the new nullable column of the referenced table is absent", conn.run!(duck_nicks), Ok([Err(Null), Err(Null)]))])
	2 => Ok([equal("d3: the renamed column keeps its values", conn.run!(duck_headlines), Ok(["hello", "world"]))])
	3 => Ok([equal("d4: the converted column keeps its values", conn.run!(duck_scores), Ok([5, 7]))])
	4 => Ok([equal("d5: the rows have the edited value of the new column", conn.run!(duck_ranks), Ok([0, 0]))])
	5 => {
		_ = conn.run!(duck_add_tag).map_err(Str.inspect)?
		Ok([equal("d6: the copied table keeps its rows and has the new default", conn.run!(duck_weights), Ok([("x", 1), ("y", 1), ("z", 1)]))])
	}
	6 => Ok([equal("d7: the rows stay", conn.run!(duck_headlines), Ok(["hello", "world"]))])
	7 => {
		_ = conn.run!(duck_add_post).map_err(Str.inspect)?
		Ok([
			equal("d8: the copied table keeps its ids, and its sequence goes on", conn.run!(duck_posts), Ok([(1, "hello"), (2, "world"), (3, "again")])),
			equal("d8: the new CHECK of the copy holds", conn.run!(duck_add_big).map_ok(|_| {}), Err(Server(Check))),
		])
	}
	_ => Ok([])
}

## The file with its edits written: `0` for the new column's rows.
filled : Str -> Str
filled = |text| Str.join_with(text.split_on("\n").drop_if(|l| l.starts_with("-- reify: edit")).map(|l| l.replace_each("DEFAULT (NULL)", "DEFAULT (0)").replace_each(", NULL FROM", ", 0 FROM")), "\n")

## The data each version must keep, after its file is applied.
after_step! : Sql.Conn(db), Migrations.Queries(db), U64, Bool, List(Sql.Migration) => Try(List(Migrations.Outcome), Str)
after_step! = |conn, q, i, sqlite, files| match i {
	0 => {
		# Rows to keep.
		for p in q.seed_users_posts {
			_ = conn.run!(p).map_err(Str.inspect)?
		}
		Ok([])
	}
	1 => {
		out = [equal("v2: the rows have the default of the new column", conn.run!(q.actives), Ok([("ann", Bool.True), ("bob", Bool.True)]))]
		for p in q.seed_tags {
			_ = conn.run!(p).map_err(Str.inspect)?
		}
		Ok(out)
	}
	2 => Ok([equal("v3: the renamed column keeps its values", conn.run!(q.headlines), Ok(["hello", "world"]))])
	3 =>
		Ok([
			equal("v4: the converted column keeps its values", conn.run!(q.scores), Ok([5, 7])),
			equal("v4: the rows that reference the changed table stay", conn.run!(q.tag_labels), Ok(["x", "y"])),
		])
	5 => {
		refused = conn.run!(q.delete_ann)
		Ok([
			equal("v6: the changed foreign key refuses a delete", refused.map_ok(|_| {}), Err(Server(ForeignKey))),
			equal("v6: the new nullable key column is absent", conn.run!(q.reviewers), Ok([Err(Null), Err(Null)])),
		])
	}
	6 => {
		kept = [
			equal("v7: the rows have the edited value of the new column", conn.run!(q.ranks), Ok([0, 0])),
			equal("v7: the rows of the child and grandchild tables stay", (conn.run!(q.headlines), conn.run!(q.tag_labels)), (Ok(["hello", "world"]), Ok(["x", "y"]))),
		]
		# Foreign keys are on after the rebuilds: a delete cascades.
		_ = conn.run!(q.delete_post_2).map_err(Str.inspect)?
		cascade = [equal("after the rebuilds, a delete cascades (foreign keys are on)", conn.run!(q.tag_labels), Ok(["x"]))]
		broken = if (sqlite) broken_rebuild!(conn, q, files) else []
		Ok(kept.concat(cascade).concat(broken))
	}
	7 => Ok([equal("v8: the dropped table is gone, the others stay", conn.run!(q.headlines), Ok(["hello"]))])
	8 =>
		Ok([
			equal("v9: the renamed tables keep their rows", (conn.run!(q.article_headlines), conn.run!(q.member_names)), (Ok(["hello"]), Ok(["ann", "bob"]))),
			equal("v9: the foreign key follows the renamed parent", conn.run!(q.delete_member_ann).map_ok(|_| {}), Err(Server(ForeignKey))),
		])
	9 =>
		Ok([
			equal("v10: a row without the kept NOT NULL column is written", conn.run!(q.add_member_cy).map_ok(|_| {}), Ok({})),
			equal("v10: the rows stay", conn.run!(q.member_names), Ok(["ann", "bob", "cy"])),
		])
	_ => Ok([])
}

## SQLite: a rebuild section whose copy breaks a foreign key. `PRAGMA
## foreign_key_check` finds it, the section rolls back, and foreign keys are
## on again afterwards.
broken_rebuild! : Sql.Conn(db), Migrations.Queries(db), List(Sql.Migration) => List(Migrations.Outcome)
broken_rebuild! = |conn, q, files| {
	text =
		\\-- reify-sql migration 0099_broken dialect sqlite from x
		\\-- reify: sqlite-rebuild "tags"
		\\CREATE TABLE "tags_reify_new" ("post" INTEGER NOT NULL, "label" TEXT NOT NULL, PRIMARY KEY ("post", "label"), CONSTRAINT "tags_post_fkey" FOREIGN KEY ("post") REFERENCES "posts" ("id") ON DELETE CASCADE ON UPDATE NO ACTION) STRICT;
		\\INSERT INTO "tags_reify_new" ("post", "label") SELECT "post" + 1000, "label" FROM "tags";
		\\
	result = match Sql.migration("0099_broken", text) {
		Ok(m) => conn.migrate!(files.append(m))
		Err(e) => Err(e)
	}
	[
		equal("SQLite: a rebuild that breaks a foreign key rolls back", result, Err(Migration({ name: "0099_broken", problem: ForeignKeyCheck("tags") }))),
		equal("SQLite: after it, the table is as it was", conn.run!(q.tag_labels), Ok(["x"])),
	]
}

equal : Str, a, a -> Migrations.Outcome where [a.is_eq : a, a -> Bool]
equal = |name, got, want| { name, problem: if (got == want) Ok({}) else Err("got ${Str.inspect(got)}, want ${Str.inspect(want)}") }

# ---------------------------------------------------------------------------
# The versions' row types, handles and definitions, generic over the database.

User1 : { id : I64, name : Str, email : Str }

NewUser1 : { name : Str, email : Str }

User2 : { id : I64, name : Str, email : Str, active : Bool }

NewUser2 : { name : Str, email : Str, active ?: Bool }

User7 : { id : I64, name : Str, email : Str, active : Bool, rank : I64 }

Member11 : { id : I64, name : Str, email : Str, active : Bool, phone ?: Str }

NewMember11 : { name : Str, email : Str, active ?: Bool, phone ?: Str }

NewUser7 : { name : Str, email : Str, active ?: Bool, rank : I64 }

Post1 : { id : I64, author : I64, title : Str, score : I32 }

NewPost1 : { author : I64, title : Str, score : I32 }

Post2 : { id : I64, author : I64, title : Str, score : I32, note ?: Str }

NewPost2 : { author : I64, title : Str, score : I32, note ?: Str }

Post3 : { id : I64, author : I64, headline : Str, score : I32 }

NewPost3 : { author : I64, headline : Str, score : I32 }

Post4 : { id : I64, author : I64, headline : Str, score : I64 }

NewPost4 : { author : I64, headline : Str, score : I64 }

Post6 : { id : I64, author : I64, headline : Str, score : I64, reviewer ?: I64 }

NewPost6 : { author : I64, headline : Str, score : I64, reviewer ?: I64 }

Tag : { post : I64, label : Str }

History : { name : Str, checksum : Str, sections : I64, done : I64, kind : Str, applied_at ?: Str }

users1 : {} -> Sql.Table(db, User1, NewUser1)
users1 = |{}| Sql.table("users")

users2 : {} -> Sql.Table(db, User2, NewUser2)
users2 = |{}| Sql.table("users")

users7 : {} -> Sql.Table(db, User7, NewUser7)
users7 = |{}| Sql.table("users")

posts1 : {} -> Sql.Table(db, Post1, NewPost1)
posts1 = |{}| Sql.table("posts")

posts2 : {} -> Sql.Table(db, Post2, NewPost2)
posts2 = |{}| Sql.table("posts")

posts3 : {} -> Sql.Table(db, Post3, NewPost3)
posts3 = |{}| Sql.table("posts")

posts4 : {} -> Sql.Table(db, Post4, NewPost4)
posts4 = |{}| Sql.table("posts")

posts6 : {} -> Sql.Table(db, Post6, NewPost6)
posts6 = |{}| Sql.table("posts")

tags : {} -> Sql.Table(db, Tag, Tag)
tags = |{}| Sql.table("tags")

members9 : {} -> Sql.Table(db, User7, NewUser7)
members9 = |{}| Sql.table("members")

members10 : {} -> Sql.Table(db, User2, NewUser2)
members10 = |{}| Sql.table("members")

members11 : {} -> Sql.Table(db, Member11, NewMember11)
members11 = |{}| Sql.table("members")

articles9 : {} -> Sql.Table(db, Post6, NewPost6)
articles9 = |{}| Sql.table("articles")

history_table : {} -> Sql.Table(db, History, History)
history_table = |{}| Sql.table("_reify_sql_migration")

user1_def = |{}| users1({}).define().identity(|u| u.id).unique(|u| u.email).done()

user2_def = |{}| users2({}).define().identity(|u| u.id).unique(|u| u.email).default(|u| u.active, Bool.True).done()

user5_def = |{}| users2({}).define().identity(|u| u.id).unique(|u| u.email).default(|u| u.active, Bool.True).index(|u| u.name).done()

user7_def = |{}| users7({}).define().identity(|u| u.id).unique(|u| u.email).default(|u| u.active, Bool.True).index(|u| u.name).done()

post1_def = |{}| posts1({}).define().identity(|p| p.id).references(|p| p.author, users1({}), |u| u.id, Cascade).check("posts_score_positive", |p| p.score >= 0).index(|p| p.author).done()

post2_def = |{}| posts2({}).define().identity(|p| p.id).references(|p| p.author, users2({}), |u| u.id, Cascade).check("posts_score_positive", |p| p.score >= 0).index(|p| p.author).done()

post3_def = |{}| posts3({}).define().identity(|p| p.id).references(|p| p.author, users2({}), |u| u.id, Cascade).check("posts_score_positive", |p| p.score >= 0).index(|p| p.author).done()

post4_def = |{}| posts4({}).define().identity(|p| p.id).references(|p| p.author, users2({}), |u| u.id, Cascade).check("posts_score_positive", |p| p.score >= 0).index(|p| p.author).done()

post5_def = |{}| posts4({}).define().identity(|p| p.id).references(|p| p.author, users2({}), |u| u.id, Cascade).check("posts_score_positive", |p| p.score >= 0).done()

post6_def = |{}| posts6({}).define().identity(|p| p.id).references(|p| p.author, users2({}), |u| u.id, Restrict).references(|p| p.?reviewer, users2({}), |u| u.id, SetNull).check("posts_score_positive", |p| p.score >= 0).done()

post7_def = |{}| posts6({}).define().identity(|p| p.id).references(|p| p.author, users7({}), |u| u.id, Restrict).references(|p| p.?reviewer, users7({}), |u| u.id, SetNull).check("posts_score_positive", |p| p.score >= 0).done()

## MySQL v8: the foreign key of `reviewer` is dropped, with its index (03 R156).
my_post8_def = |{}| posts6({}).define().identity(|p| p.id).references(|p| p.author, users7({}), |u| u.id, Restrict).check("posts_score_positive", |p| p.score >= 0).done()

member9_def = |{}| members9({}).define().identity(|u| u.id).unique(|u| u.email).default(|u| u.active, Bool.True).index(|u| u.name).done()

member10_def = |{}| members10({}).define().identity(|u| u.id).unique(|u| u.email).default(|u| u.active, Bool.True).index(|u| u.name).done()

article9_def = |{}| articles9({}).define().identity(|p| p.id).references(|p| p.author, members9({}), |u| u.id, Restrict).references(|p| p.?reviewer, members9({}), |u| u.id, SetNull).check("articles_score_positive", |p| p.score >= 0).done()

article10_def = |{}| articles9({}).define().identity(|p| p.id).references(|p| p.author, members10({}), |u| u.id, Restrict).references(|p| p.?reviewer, members10({}), |u| u.id, SetNull).check("articles_score_positive", |p| p.score >= 0).done()

## v11 (SQL Server): a nullable column with a `unique_index` (03 R192).
member11_def = |{}| members11({}).define().identity(|u| u.id).unique(|u| u.email).default(|u| u.active, Bool.True).index(|u| u.name).unique_index(|u| u.?phone).done()

## v12 (SQL Server): `email` a `unique_index` of the name of its `unique` key,
## and `phone` a plain index.
member12_def = |{}| members11({}).define().identity(|u| u.id).unique_index(|u| u.email).default(|u| u.active, Bool.True).index(|u| u.name).index(|u| u.?phone).done()

article11_def = |{}| articles9({}).define().identity(|p| p.id).references(|p| p.author, members11({}), |u| u.id, Restrict).references(|p| p.?reviewer, members11({}), |u| u.id, SetNull).check("articles_score_positive", |p| p.score >= 0).done()

tag_def = |{}| tags({}).define().primary_key(|t| (t.post, t.label)).references(|t| t.post, posts2({}), |p| p.id, Cascade).done()

# ---------------------------------------------------------------------------
# The statements, generic over the database.

add_user : Str, Str -> Sql.Prepared(Sql.Db(d, c), Sql.Written) where [d.Sql.Dialect]
add_user = |name, email| Sql.insert(users1({}), { name, email }).ready()

add_post : I64, Str, I32 -> Sql.Prepared(Sql.Db(d, c), Sql.Written) where [d.Sql.Dialect]
add_post = |author, title, score| Sql.insert(posts1({}), { author, title, score }).ready()

add_headline : I64, Str, I64 -> Sql.Prepared(Sql.Db(d, c), Sql.Written) where [d.Sql.Dialect]
add_headline = |author, headline, score| Sql.insert(posts4({}), { author, headline, score }).ready()

add_tag : I64, Str -> Sql.Prepared(Sql.Db(d, c), Sql.Written) where [d.Sql.Dialect]
add_tag = |post, label| Sql.insert(tags({}), { post, label }).ready()

delete_user : Str -> Sql.Prepared(Sql.Db(d, c), Sql.Written) where [d.Sql.Dialect]
delete_user = |name| Sql.delete(users2({}), |u| u.name == name).ready()

delete_post : I64 -> Sql.Prepared(Sql.Db(d, c), Sql.Written) where [d.Sql.Dialect]
delete_post = |id| Sql.delete(posts4({}), |p| p.id == id).ready()

actives : {} -> Sql.Prepared(Sql.Db(d, c), List((Str, Bool))) where [d.Sql.Dialect]
actives = |{}| Sql.from(users2({})).select(|u| { name: u.name, active: u.active }).order_by(|r| r.name, Asc).ready().map(|rows| rows.map(|r| (r.name, r.active)))

headlines : {} -> Sql.Prepared(Sql.Db(d, c), List(Str)) where [d.Sql.Dialect]
headlines = |{}| Sql.from(posts3({})).select(|p| { headline: p.headline }).order_by(|r| r.headline, Asc).ready().map(|rows| rows.map(|r| r.headline))

scores : {} -> Sql.Prepared(Sql.Db(d, c), List(I64)) where [d.Sql.Dialect]
scores = |{}| Sql.from(posts4({})).select(|p| { score: p.score }).order_by(|r| r.score, Asc).ready().map(|rows| rows.map(|r| r.score))

tag_labels : {} -> Sql.Prepared(Sql.Db(d, c), List(Str)) where [d.Sql.Dialect]
tag_labels = |{}| Sql.from(tags({})).select(|t| { label: t.label }).order_by(|r| r.label, Asc).ready().map(|rows| rows.map(|r| r.label))

reviewers : {} -> Sql.Prepared(Sql.Db(d, c), List(Try(I64, [Null]))) where [d.Sql.Dialect]
reviewers = |{}| Sql.from(posts6({})).select(|p| { id: p.id, reviewer: Sql.null(p.?reviewer) }).order_by(|r| r.id, Asc).ready().map(|rows| rows.map(|r| r.reviewer))

ranks : {} -> Sql.Prepared(Sql.Db(d, c), List(I64)) where [d.Sql.Dialect]
ranks = |{}| Sql.from(users7({})).select(|u| { name: u.name, rank: u.rank }).order_by(|r| r.name, Asc).ready().map(|rows| rows.map(|r| r.rank))

history_rows : {} -> Sql.Prepared(Sql.Db(d, c), List({ name : Str, checksum : Str, sections : I64, done : I64 })) where [d.Sql.Dialect]
history_rows = |{}| Sql.from(history_table({})).select(|h| { name: h.name, checksum: h.checksum, sections: h.sections, done: h.done }).order_by(|r| r.name, Asc).ready()

add_member : Str, Str -> Sql.Prepared(Sql.Db(d, c), Sql.Written) where [d.Sql.Dialect]
add_member = |name, email| Sql.insert(members10({}), { name, email }).ready()

add_member_phone : Str, Str, Str -> Sql.Prepared(Sql.Db(d, c), Sql.Written) where [d.Sql.Dialect]
add_member_phone = |name, email, phone| Sql.insert(members11({}), { name, email, phone }).ready()

delete_member : Str -> Sql.Prepared(Sql.Db(d, c), Sql.Written) where [d.Sql.Dialect]
delete_member = |name| Sql.delete(members10({}), |u| u.name == name).ready()

member_names : {} -> Sql.Prepared(Sql.Db(d, c), List(Str)) where [d.Sql.Dialect]
member_names = |{}| Sql.from(members10({})).select(|u| { name: u.name }).order_by(|r| r.name, Asc).ready().map(|rows| rows.map(|r| r.name))

article_headlines : {} -> Sql.Prepared(Sql.Db(d, c), List(Str)) where [d.Sql.Dialect]
article_headlines = |{}| Sql.from(articles9({})).select(|p| { headline: p.headline }).order_by(|r| r.headline, Asc).ready().map(|rows| rows.map(|r| r.headline))

# ---------------------------------------------------------------------------
# The shapes of defaults and checks (03 R220 to R223).

ShapeRank : [Gold, Silver]

ShapeTeam : { id : I64, name : Str, active : Bool, rank : ShapeRank }

NewShapeTeam : { name : Str, active ?: Bool, rank ?: ShapeRank }

ShapeKinds : { id : I64, b : Bool, i8 : I8, u8 : U8, i16 : I16, u16 : U16, i32 : I32, u32 : U32, i64 : I64, f64 : F64, s : Str }

NewShapeKinds : { b : Bool, i8 : I8, u8 : U8, i16 : I16, u16 : U16, i32 : I32, u32 : U32, i64 : I64, f64 : F64, s : Str }

Gauge : { id : I64, label : Str, level : I64, ratio : F64, on : Bool, kind : [Low, High], note ?: Str }

NewGauge : { label ?: Str, level ?: I64, ratio ?: F64, on ?: Bool, kind ?: [Low, High], note ?: Str }

ShapeDoc : { id : I64, body : Sql.JsonOf(List(I64)) }

NewShapeDoc : { body : Sql.JsonOf(List(I64)) }

shape_teams : {} -> Sql.Table(db, ShapeTeam, NewShapeTeam)
shape_teams = |{}| Sql.table("shape_teams")

shape_kinds : {} -> Sql.Table(db, ShapeKinds, NewShapeKinds)
shape_kinds = |{}| Sql.table("shape_kinds")

gauges : {} -> Sql.Table(db, Gauge, NewGauge)
gauges = |{}| Sql.table("gauges")

shape_docs : {} -> Sql.Table(db, ShapeDoc, NewShapeDoc)
shape_docs = |{}| Sql.table("shape_docs")

shape_team_def = |{}| shape_teams({}).define().identity(|t| t.id).unique(|t| t.name).default(|t| t.active, Bool.True).default(|t| t.rank, Silver).done()

shape_kinds_def = |{}| shape_kinds({}).define().identity(|k| k.id).done()

gauge_def = |{}|
	gauges({}).define()
		.identity(|g| g.id)
		.default(|g| g.label, "it's")
		.default(|g| g.level, 0)
		.default(|g| g.ratio, 1.5)
		.default(|g| g.on, Bool.True)
		.default(|g| g.kind, Low)
		.check("gauges_level_range", |g| g.level >= -100 and g.level <= 100)
		.check("gauges_label_named", |g| g.label != "")
		.check("gauges_either", |g| g.level < 10 or g.ratio > 0.5)
		.check("gauges_sum", |g| g.level * 2 + 1 > -5000)
		.check("gauges_note", |g| g.?note != Ok(""))
		.done()

shape_doc_def = |{}| shape_docs({}).define().identity(|d| d.id).done()

## The table name of a drift.
drift_table : Sql.Drift -> Str
drift_table = |d| match d {
	MissingTable(t) => t
	ExtraTable(t) => t
	MissingColumn(c) => c.table
	ExtraColumn(c) => c.table
	Column(c) => c.table
	Keys(k) => k.table
	MissingIndex(i) => i.table
	ExtraIndex(i) => i.table
	Strict(s) => s.table
	DefaultChanged(c) => c.table
	CheckChanged(k) => k.table
	CheckMissing(k) => k.table
	ExtraCheck(k) => k.table
	NotCompared(n) => n.table
}

## The drift on the shapes' tables.
shape_drift : List(Sql.Drift) -> List(Sql.Drift)
shape_drift = |ds| ds.keep_if(|d| ["shape_teams", "shape_kinds", "gauges", "shape_docs"].contains(drift_table(d)))

## A drift of defaults and checks by its kind and name; other drift as its text.
kind_of : Sql.Drift -> Try(Str, [NotDrift])
kind_of = |d| match d {
	DefaultChanged(c) => Ok("DefaultChanged ${c.column}")
	CheckChanged(k) => Ok("CheckChanged ${k.name}")
	CheckMissing(k) => Ok("CheckMissing ${k.name}")
	ExtraCheck(_) => Ok("ExtraCheck")
	NotCompared(_) => Err(NotDrift)
	other => Ok(Sql.drift_text(other))
}

## Applies a file that remakes `gauges` and `shape_teams` from their
## `Sql.create` statements, changed as `exprs!` says.
apply_drift! : Sql.Conn(Sql.Db(d, c)), Sql.Prepared(Sql.Db(d, c), {}), Str => Try({}, Str) where [d.Sql.Dialect]
apply_drift! = |conn, create, dialect| {
	statements = create.to_sql().map_err(Str.inspect)?.map(|s| s.sql)
	text = drift_file(dialect, statements)?
	file = Sql.migration("0098_expr_drift", text).map_err(Str.inspect)?
	_ = conn.migrate!([file]).map_err(Str.inspect)?
	Ok({})
}

## The file of `apply_drift!`, in the dialect's own spelling, which the
## `CREATE TABLE` statements carry.
drift_file : Str, List(Str) -> Try(Str, Str)
drift_file = |dialect, statements| {
	create_of = |table| statements.find_first(|s| s.starts_with("CREATE TABLE ") and quoted_name(s).contains(table)).map_err(|_| "no CREATE TABLE of ${table}")
	gauge = create_of("gauges")?
	team = create_of("shape_teams")?
	at = gauge.split_first("gauges_label_named").map_err(|_| "no gauges_label_named")?
	head = at.before.split_last(", CONSTRAINT ").map_err(|_| "no constraint before gauges_label_named")?
	rest = at.after.split_first(", CONSTRAINT ").map_err(|_| "no constraint after gauges_label_named")?
	changed = "${head.before}, CONSTRAINT ${rest.after}".replace_first("DEFAULT (0)", "DEFAULT (5)").replace_first("-100 ", "-50 ").replace_first("<= 100)", "<= 50)")
	end = team.split_last(")").map_err(|_| "no ) in the CREATE TABLE of shape_teams")?
	liked = "${end.before}, CONSTRAINT shape_teams_like CHECK (name LIKE 'a%'))${end.after}"
	lines = ["-- reify-sql migration 0098_expr_drift dialect ${dialect} from x", "DROP TABLE ${quoted_name(gauge)};", "${changed};", "DROP TABLE ${quoted_name(team)};", "${liked};", ""]
	Ok(Str.join_with(lines, "\n"))
}

## The quoted table name of a `CREATE TABLE` statement.
quoted_name : Str -> Str
quoted_name = |s| match s.drop_prefix("CREATE TABLE ").split_first(" (") {
	Ok(parts) => parts.before
	Err(_) => ""
}

# ---------------------------------------------------------------------------
# The keys of a unique violation (03 R270, R271).

UqPerson : { id : I64, email : Str, badge ?: Str }

NewUqPerson : { email : Str, badge ?: Str }

UqPair : { a : I64, b : I64, x : Str, y : Str }

uq_people : {} -> Sql.Table(db, UqPerson, NewUqPerson)
uq_people = |{}| Sql.table("uq_people")

uq_pairs : {} -> Sql.Table(db, UqPair, UqPair)
uq_pairs = |{}| Sql.table("uq_pairs")

uq_person_def = |{}| uq_people({}).define().identity(|p| p.id).unique(|p| p.email).unique_index(|p| p.?badge).done()

uq_pair_def = |{}| uq_pairs({}).define().primary_key(|p| (p.a, p.b)).unique(|p| (p.y, p.x)).done()

uq_add_person : Str, Str -> Sql.Prepared(Sql.Db(d, c), Sql.Written) where [d.Sql.Dialect]
uq_add_person = |email, badge| Sql.insert(uq_people({}), { email, badge }).ready()

uq_add_pair : I64, I64, Str, Str -> Sql.Prepared(Sql.Db(d, c), Sql.Written) where [d.Sql.Dialect]
uq_add_pair = |a, b, x, y| Sql.insert(uq_pairs({}), { a, b, x, y }).ready()
