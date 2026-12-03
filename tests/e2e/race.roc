# Two migration runners in two processes at once (03 R56, 05 §15 Phase 10):
# scripts/race.sh starts this app twice with the same mode, at the same time,
# on one database, then runs it once more with `check`. Each section of the
# files below writes a row to "race_log" and then waits, so the runners meet.
# The check passes when each section wrote its row exactly once and the
# history has both files complete. The last section of 0001_race is a
# `-- reify: no-transaction` section (05 §9.4): `CREATE INDEX CONCURRENTLY`
# on PostgreSQL, `VACUUM` on SQLite.
#
#   race pg-reset          drop and create the database sqlb_race
#   race pg                apply the files on sqlb_race (the PostgreSQL driver)
#   race pg-interleave     as `pg`, but the runner waits 400 ms after it
#                          gives the runners' lock back when it wrote the
#                          newest section, so that the other runner takes it
#                          and the two interleave sections
#   race pg-check          the checks
#   race pg-check-interleaved   the checks, and both runners wrote sections
#   race lite FILE         apply the files on the SQLite database FILE
#   race lite-check FILE   the checks
#   race my                apply the files on MySQL 8.4 in pipe mode
#                          (tests/relay_mysql.py, connection 0): the runners'
#                          lock is GET_LOCK, polled every 50 ms
#   race my-check          the checks, in pipe mode
#   race my-interleave     as `my`, but the runner waits 400 ms after it
#                          gives the lock back (`RELEASE_LOCK`) when it wrote
#                          the newest section, so the runners interleave
#                          sections (03 R165)
#   race my-check-interleaved   the checks, and both runners wrote sections
#   race ms                apply the files on SQL Server 2022 in pipe mode
#                          (tests/relay_mssql.py, connection 0): the runners'
#                          lock is the application lock sp_getapplock, polled
#   race ms-check          the checks, in pipe mode
#
# Server: PGHOST (default 127.0.0.1), PGPORT (5432), PGUSER (postgres),
# PGPASSWORD (empty). Prints what this runner applied, or the checks.
app [main!] {
	cli_sql: "../../adapters/basic-cli/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	sql: "../../src/main.roc",
}

import pf.Stdout
import pf.Stderr
import pf.Env
import pf.OsStr
import pf.Sqlite
import pf.Duration
import pf.Path
import pf.Stdin
import pf.Sleep
import sql.Dialect
import sql.Sql
import sql.Postgres
import sql.Sqlite as LiteDialect
import sql.Mysql
import sql.Mssql
import cli_sql.PgCli
import cli_sql.SqliteCli

Pg : Postgres.Db({})

Lite : LiteDialect.Db({})

My : Mysql.Db({})

Ms : Mssql.Db({})

## The labels that the sections write, in order.
labels : List(Str)
labels = ["0001/1", "0001/2", "0002/1", "0002/2"]

pg_files : List(Try(Sql.Migration, [Db(Sql.Error)]))
pg_files = [
	Sql.migration(
		"0001_race",
		\\-- reify-sql migration 0001_race dialect postgres from race
		\\CREATE TABLE "race_log" ("section" TEXT NOT NULL, "pid" BIGINT NOT NULL);
		\\CREATE TABLE "race_t" ("id" BIGINT PRIMARY KEY, "v" BIGINT);
		\\INSERT INTO "race_log" VALUES ('0001/1', pg_backend_pid());
		\\SELECT pg_sleep(0.3);
		\\-- reify: commit
		\\INSERT INTO "race_log" VALUES ('0001/2', pg_backend_pid());
		\\SELECT pg_sleep(0.3);
		\\-- reify: commit
		\\-- reify: no-transaction
		\\DROP INDEX CONCURRENTLY IF EXISTS "race_t_v";
		\\CREATE INDEX CONCURRENTLY "race_t_v" ON "race_t" ("v");
		\\
	),
	Sql.migration(
		"0002_race",
		\\-- reify-sql migration 0002_race dialect postgres from race
		\\INSERT INTO "race_log" VALUES ('0002/1', pg_backend_pid());
		\\SELECT pg_sleep(0.3);
		\\-- reify: commit
		\\INSERT INTO "race_log" VALUES ('0002/2', pg_backend_pid());
		\\SELECT pg_sleep(0.3);
		\\
	),
]

# SQLite has no sleep: a recursive count of 300,000 keeps the write lock a while.
lite_files : List(Try(Sql.Migration, [Db(Sql.Error)]))
lite_files = [
	Sql.migration(
		"0001_race",
		\\-- reify-sql migration 0001_race dialect sqlite from race
		\\CREATE TABLE "race_log" ("section" TEXT NOT NULL, "pid" INTEGER NOT NULL) STRICT;
		\\CREATE TABLE "race_pad" ("x" INTEGER NOT NULL) STRICT;
		\\INSERT INTO "race_log" VALUES ('0001/1', 0);
		\\INSERT INTO "race_pad" ("x") WITH RECURSIVE "c"("x") AS (SELECT 1 UNION ALL SELECT "x" + 1 FROM "c" WHERE "x" < 300000) SELECT "x" FROM "c";
		\\-- reify: commit
		\\INSERT INTO "race_log" VALUES ('0001/2', 0);
		\\DELETE FROM "race_pad";
		\\-- reify: commit
		\\-- reify: no-transaction
		\\VACUUM;
		\\
	),
	Sql.migration(
		"0002_race",
		\\-- reify-sql migration 0002_race dialect sqlite from race
		\\INSERT INTO "race_log" VALUES ('0002/1', 0);
		\\INSERT INTO "race_pad" ("x") WITH RECURSIVE "c"("x") AS (SELECT 1 UNION ALL SELECT "x" + 1 FROM "c" WHERE "x" < 300000) SELECT "x" FROM "c";
		\\-- reify: commit
		\\INSERT INTO "race_log" VALUES ('0002/2', 0);
		\\DELETE FROM "race_pad";
		\\
	),
]

# MySQL: each statement of a section runs on its own, with no transaction;
# the runners' lock (GET_LOCK) is held around the whole section.
my_files : List(Try(Sql.Migration, [Db(Sql.Error)]))
my_files = [
	Sql.migration(
		"0001_race",
		\\-- reify-sql migration 0001_race dialect mysql from race
		\\CREATE TABLE `race_log` (`section` VARCHAR(16) NOT NULL, `pid` BIGINT NOT NULL);
		\\CREATE TABLE `race_t` (`id` BIGINT PRIMARY KEY, `v` BIGINT);
		\\INSERT INTO `race_log` VALUES ('0001/1', CONNECTION_ID());
		\\DO SLEEP(0.3);
		\\-- reify: commit
		\\INSERT INTO `race_log` VALUES ('0001/2', CONNECTION_ID());
		\\DO SLEEP(0.3);
		\\-- reify: commit
		\\CREATE INDEX `race_t_v` ON `race_t` (`v`);
		\\
	),
	Sql.migration(
		"0002_race",
		\\-- reify-sql migration 0002_race dialect mysql from race
		\\INSERT INTO `race_log` VALUES ('0002/1', CONNECTION_ID());
		\\DO SLEEP(0.3);
		\\-- reify: commit
		\\INSERT INTO `race_log` VALUES ('0002/2', CONNECTION_ID());
		\\DO SLEEP(0.3);
		\\
	),
]

# SQL Server: each section in a transaction, under the application lock.
ms_files : List(Try(Sql.Migration, [Db(Sql.Error)]))
ms_files = [
	Sql.migration(
		"0001_race",
		\\-- reify-sql migration 0001_race dialect mssql from race
		\\CREATE TABLE [race_log] ([section] NVARCHAR(16) NOT NULL, [pid] BIGINT NOT NULL);
		\\CREATE TABLE [race_t] ([id] BIGINT PRIMARY KEY, [v] BIGINT);
		\\INSERT INTO [race_log] VALUES (N'0001/1', @@SPID);
		\\WAITFOR DELAY '00:00:00.300';
		\\-- reify: commit
		\\INSERT INTO [race_log] VALUES (N'0001/2', @@SPID);
		\\WAITFOR DELAY '00:00:00.300';
		\\-- reify: commit
		\\CREATE INDEX [race_t_v] ON [race_t] ([v]);
		\\
	),
	Sql.migration(
		"0002_race",
		\\-- reify-sql migration 0002_race dialect mssql from race
		\\INSERT INTO [race_log] VALUES (N'0002/1', @@SPID);
		\\WAITFOR DELAY '00:00:00.300';
		\\-- reify: commit
		\\INSERT INTO [race_log] VALUES (N'0002/2', @@SPID);
		\\WAITFOR DELAY '00:00:00.300';
		\\
	),
]

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| match run!(args) {
	Ok({}) => Ok({})
	Err(why) => {
		_ = Stderr.line!(why)
		Err(Exit(1))
	}
}

run! : List(OsStr) => Try({}, Str)
run! = |args| {
	words = args.map(|a| a.display())
	match words {
		["pg-reset"] => {
			admin = connection!(PgCli.driver(pg_config!("postgres")))?
			for text in ["DROP DATABASE IF EXISTS sqlb_race", "CREATE DATABASE sqlb_race"] {
				_ = (admin.execute!)(plain(text)) ? |e| ("${text}: ${Str.inspect(e)}")
			}
			(admin.release!)({})
			Ok({})
		}
		["pg"] | ["pg-interleave"] => {
			base = PgCli.driver(pg_config!("sqlb_race"))
			driver = if (words == ["pg"]) base else pausing(base)
			conn : Sql.Conn(Pg)
			conn = Sql.connect!(driver) ? |e| ("cannot connect: ${Str.inspect(e)}")
			files = pg_files.map_try(|f| f) ? |e| "a file: ${Str.inspect(e)}"
			applied = conn.migrate!(files) ? |e| ("migrate!: ${Str.inspect(e)}")
			say!("ran ${Str.join_with(applied.ran, " ")}")
		}
		["lite", file] => {
			db = Sqlite.open!(Path.utf8(file), { busy_timeout: Duration.seconds(30) }) ? |e| ("cannot open ${file}: ${Str.inspect(e)}")
			conn : Sql.Conn(Lite)
			conn = Sql.connect!(SqliteCli.driver(db)) ? |e| ("cannot connect: ${Str.inspect(e)}")
			files = lite_files.map_try(|f| f) ? |e| "a file: ${Str.inspect(e)}"
			applied = conn.migrate!(files) ? |e| ("migrate!: ${Str.inspect(e)}")
			say!("ran ${Str.join_with(applied.ran, " ")}")
		}
		["pg-check"] => {
			c = connection!(PgCli.driver(pg_config!("sqlb_race")))?
			valid = rows!(c, "SELECT i.indisvalid FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid WHERE c.relname = 'race_t_v'")?
			index_ok = if (valid == [[Bool(Bool.True)]]) Ok({}) else Err("the index race_t_v is not one valid index: ${Str.inspect(valid)}")
			checks!(c, [("the concurrently built index is valid", index_ok)])
		}
		["pg-check-interleaved"] => {
			c = connection!(PgCli.driver(pg_config!("sqlb_race")))?
			valid = rows!(c, "SELECT i.indisvalid FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid WHERE c.relname = 'race_t_v'")?
			index_ok = if (valid == [[Bool(Bool.True)]]) Ok({}) else Err("the index race_t_v is not one valid index: ${Str.inspect(valid)}")
			pids = rows!(c, "SELECT count(DISTINCT \"pid\") FROM \"race_log\"")?
			both = if (pids == [[Int(2)]]) Ok({}) else Err("the sections were written by ${Str.inspect(pids)} sessions, not 2")
			checks!(c, [("the concurrently built index is valid", index_ok), ("the two runners interleaved: both wrote sections", both)])
		}
		["my"] | ["my-interleave"] => {
			driver = if (words == ["my"]) pipe_driver else pausing_my(pipe_driver)
			conn : Sql.Conn(My)
			conn = Sql.connect!(driver) ? |e| ("cannot connect: ${Str.inspect(e)}")
			files = my_files.map_try(|f| f) ? |e| "a file: ${Str.inspect(e)}"
			applied = conn.migrate!(files) ? |e| ("migrate!: ${Str.inspect(e)}")
			Stderr.line!("ran ${Str.join_with(applied.ran, " ")}") ? |_| "cannot write to stderr"
			Ok({})
		}
		["my-check"] => {
			c = connection!(pipe_driver)?
			index = rows!(c, "SELECT COUNT(*) FROM information_schema.statistics WHERE table_schema = DATABASE() AND index_name = 'race_t_v'")?
			index_ok = if (index == [[Int(1)]]) Ok({}) else Err("the index race_t_v is not there once: ${Str.inspect(index)}")
			checks_with!(c, Backtick, |text| Stderr.line!(text).map_err(|_| "cannot write to stderr"), [("the index of the last section is there", index_ok)])
		}
		["my-check-interleaved"] => {
			c = connection!(pipe_driver)?
			index = rows!(c, "SELECT COUNT(*) FROM information_schema.statistics WHERE table_schema = DATABASE() AND index_name = 'race_t_v'")?
			index_ok = if (index == [[Int(1)]]) Ok({}) else Err("the index race_t_v is not there once: ${Str.inspect(index)}")
			pids = rows!(c, "SELECT COUNT(DISTINCT `pid`) FROM `race_log`")?
			both = if (pids == [[Int(2)]]) Ok({}) else Err("the sections were written by ${Str.inspect(pids)} sessions, not 2")
			checks_with!(c, Backtick, |text| Stderr.line!(text).map_err(|_| "cannot write to stderr"), [("the index of the last section is there", index_ok), ("the two runners interleaved: both wrote sections", both)])
		}
		["ms"] => {
			conn : Sql.Conn(Ms)
			conn = Sql.connect!(pipe_driver) ? |e| ("cannot connect: ${Str.inspect(e)}")
			files = ms_files.map_try(|f| f) ? |e| "a file: ${Str.inspect(e)}"
			applied = conn.migrate!(files) ? |e| ("migrate!: ${Str.inspect(e)}")
			Stderr.line!("ran ${Str.join_with(applied.ran, " ")}") ? |_| "cannot write to stderr"
			Ok({})
		}
		["ms-check"] => {
			c = connection!(pipe_driver)?
			index = rows!(c, "SELECT COUNT(*) AS [n] FROM sys.indexes WHERE name = N'race_t_v'")?
			index_ok = if (index == [[Int(1)]]) Ok({}) else Err("the index race_t_v is not there once: ${Str.inspect(index)}")
			checks_with!(c, Bracket, |text| Stderr.line!(text).map_err(|_| "cannot write to stderr"), [("the index of the last section is there", index_ok)])
		}
		["lite-check", file] => {
			db = Sqlite.open!(Path.utf8(file), { busy_timeout: Duration.seconds(30) }) ? |e| ("cannot open ${file}: ${Str.inspect(e)}")
			c = connection!(SqliteCli.driver(db))?
			checks!(c, [])
		}
		_ => Err("usage: race pg-reset | pg | pg-interleave | pg-check | pg-check-interleaved | lite FILE | lite-check FILE | my | my-check | my-interleave | my-check-interleaved | ms | ms-check")
	}
}

## The driver with a wait of 400 ms after a release of the runners' session
## lock (`pg_advisory_unlock`) when this session wrote the newest section of
## "race_log". The other runner, which tries every 50 ms, then takes the lock
## and the next section, so the runners interleave sections (17 F-10.8). A
## runner that only skipped does not wait, so it does not lose every race.
pausing : Dialect.Driver -> Dialect.Driver
pausing = |driver| {
	..driver,
	acquire!: |{}| {
		c = (driver.acquire!)({})?
		Ok({
			..c,
			execute!: |request| {
				reply = (c.execute!)(request)
				if request.sql.starts_with("SELECT pg_advisory_unlock") {
					newest = (c.execute!)({ ..plain("SELECT EXISTS (SELECT 1 FROM \"race_log\" WHERE \"pid\" = pg_backend_pid() AND \"section\" = (SELECT max(\"section\") FROM \"race_log\"))"), returns_rows: Bool.True })
					match (newest.map_ok(|r| r.rows.map(|x| x.map(|y| y.cell))), driver.?sleep!) {
						(Ok([[Bool(Bool.True)]]), Ok(sleep!)) => sleep!(400)
						_ => {}
					}
				}
				reply
			},
		})
	},
}

## `pausing` for MySQL (03 R165): the wait comes after `RELEASE_LOCK`, and the
## session is `CONNECTION_ID()`.
pausing_my : Dialect.Driver -> Dialect.Driver
pausing_my = |driver| {
	..driver,
	acquire!: |{}| {
		c = (driver.acquire!)({})?
		Ok({
			..c,
			execute!: |request| {
				reply = (c.execute!)(request)
				if request.sql.starts_with("DO RELEASE_LOCK") {
					newest = (c.execute!)({ ..plain("SELECT EXISTS (SELECT 1 FROM `race_log` WHERE `pid` = CONNECTION_ID() AND `section` = (SELECT MAX(`section`) FROM `race_log`)) AS `newest`"), returns_rows: Bool.True })
					match (newest.map_ok(|r| r.rows.map(|x| x.map(|y| y.cell))), driver.?sleep!) {
						(Ok([[Int(1)]]), Ok(sleep!)) => sleep!(400)
						(Ok([[Bool(Bool.True)]]), Ok(sleep!)) => sleep!(400)
						_ => {}
					}
				}
				reply
			},
		})
	},
}

## The checks shared by the engines, then `more`.
checks! : Dialect.Connection, List((Str, Try({}, Str))) => Try({}, Str)
checks! = |c, more| checks_with!(c, Double, say!, more)

## The checks with the engine's identifier quotes, reported with `out!`.
checks_with! : Dialect.Connection, [Double, Backtick, Bracket], (Str => Try({}, Str)), List((Str, Try({}, Str))) => Try({}, Str)
checks_with! = |c, quotes, out!, more| {
	q = |name| match quotes {
		Double => "\"${name}\""
		Backtick => "`${name}`"
		Bracket => "[${name}]"
	}
	logged = rows!(c, "SELECT ${q("section")}, count(*) AS ${q("n")} FROM ${q("race_log")} GROUP BY ${q("section")} ORDER BY ${q("section")}")?
	once = logged == labels.map(|l| [Text(l), Int(1)])
	history = rows!(c, "SELECT ${q("name")}, ${q("sections")}, ${q("done")} FROM ${q("_reify_sql_migration")} ORDER BY ${q("name")}")?
	complete = history == [[Text("0001_race"), Int(3), Int(3)], [Text("0002_race"), Int(2), Int(2)]]
	all = [
		("each section ran once", if (once) Ok({}) else Err(Str.inspect(logged))),
		("the history has both files, complete", if (complete) Ok({}) else Err(Str.inspect(history))),
	].concat(more)
	var $failed = 0
	for (name, result) in all {
		match result {
			Ok({}) => out!("ok    ${name}")?
			Err(why) => {
				$failed = $failed + 1
				out!("FAIL  ${name}: ${why}")?
			}
		}
	}
	if ($failed == 0) Ok({}) else Err("${$failed.to_str()} checks failed")
}

## Pipe mode (tests/relay_mysql.py): each request is one JSON line on stdout,
## each reply one JSON line from stdin; connection 0; waits with `Sleep`.
pipe_driver : Dialect.Driver
pipe_driver = {
	acquire!: |{}| Ok(pipe_connection),
	shutdown!: |{}| {},
	sleep!: |ms| {
		_ = Sleep.millis!(ms)
		{}
	},
}

pipe_connection : Dialect.Connection
pipe_connection = {
	execute!: |request| exchange!({ conn: 0, pinned: Bool.False, request }),
	begin!: |text| {
		_ = exchange!({ conn: 0, pinned: Bool.False, request: plain(text) })?
		Ok({ execute!: |request| exchange!({ conn: 0, pinned: Bool.True, request }) })
	},
	release!: |{}| {},
}

Answer : [Reply(Dialect.Reply), Server(Dialect.ServerFailure), InTransaction]

exchange! : { conn : U64, pinned : Bool, request : Dialect.Request } => Try(Dialect.Reply, Dialect.DriverError)
exchange! = |line_out| {
	text = Json.to_str_try(line_out) ? |_| Protocol("a parameter is a float with no JSON form")
	Stdout.line!(text) ? |_| Connection("cannot write the request")
	line = Stdin.line!() ? |_| Connection("the engine closed the pipe")
	answer : Try(Answer, _)
	answer = Json.parse(line)
	match answer {
		Ok(Reply(r)) => Ok(r)
		Ok(Server(f)) => Err(Server(f))
		Ok(InTransaction) => Err(InTransaction)
		Err(_) => Err(Protocol("the engine's reply is not JSON of a reply: ${line}"))
	}
}

rows! : Dialect.Connection, Str => Try(List(List(Dialect.Cell)), Str)
rows! = |c, text| {
	reply = (c.execute!)({ ..plain(text), returns_rows: Bool.True }) ? |e| ("${text}: ${Str.inspect(e)}")
	Ok(reply.rows.map(|r| r.map(|x| x.cell)))
}

plain : Str -> Dialect.Request
plain = |text| { sql: text, params: [], columns: [], returns_rows: Bool.False }

connection! : Dialect.Driver => Try(Dialect.Connection, Str)
connection! = |driver| (driver.acquire!)({}).map_err(|e| "cannot connect: ${Str.inspect(e)}")

pg_config! : Str => PgCli.Config
pg_config! = |database| {
	env! = |name, default| Env.var_str!(OsStr.from_str(name)) ?? default
	{
		host: env!("PGHOST", "127.0.0.1"),
		port: U16.from_str(env!("PGPORT", "5432")) ?? 5432,
		user: env!("PGUSER", "postgres"),
		database,
		password: env!("PGPASSWORD", ""),
	}
}

say! : Str => Try({}, Str)
say! = |text| Stdout.line!(text).map_err(|_| "cannot write to stdout")
