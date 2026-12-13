# A to-do list on the command line: SQLite on basic-cli, through the driver
# `SqliteCli`. The schema and the statements are in Tasks.roc; the migration
# files, which the app applies at start, are in db/ (Migrations.roc).
#
#   roc examples/tasks/cli.roc -- add "Write the report" --project work --priority 2 --due 2026-12-01 --tag writing
#   roc examples/tasks/cli.roc -- add "Review PR 7" --project work --ref GH-7   (again: the same task, a new title)
#   roc examples/tasks/cli.roc -- list --open --sort urgent --page 1
#   roc examples/tasks/cli.roc -- done 3
#   roc examples/tasks/cli.roc -- tagged writing
#   roc examples/tasks/cli.roc -- next                 the most urgent open task of each project
#   roc examples/tasks/cli.roc -- stats                open and done tasks of each project
#   roc examples/tasks/cli.roc -- --db FILE check      the app's checks on a database with no projects:
#                                                      one `ok` or `FAIL` line each, exit 1 on a FAIL
#
# The database is tasks.sqlite in the current folder, or the file of `--db FILE`.
app [main!] {
	cli_sql: "../../adapters/basic-cli/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	roc: "nightly-reify-2026-12-08-2ceefc5",
	sql: "../../src/main.roc",
}

import pf.OsStr
import pf.Path
import pf.Sqlite
import pf.Stdout
import sql.Sql
import cli_sql.SqliteCli
import Tasks
import Migrations

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| {
	# `roc cli.roc -- add ..` passes `--` first; a built binary does not.
	words = match args.map(|a| a.to_str_try() ?? "") {
		["--", .. as rest] => rest
		texts => texts
	}
	(file, command) = match words {
		["--db", f, .. as rest] => (f, rest)
		_ => ("tasks.sqlite", words)
	}
	match run!(file, command) {
		Ok({}) => Ok({})
		Err(problem) => {
			_ = Stdout.line!("error: ${problem}")
			Err(Exit(1))
		}
	}
}

run! : Str, List(Str) => Try({}, Str)
run! = |file, command| {
	conn = open!(file)?
	done = match command {
		["add", title, .. as rest] => add_command!(conn, title, rest)
		["done", id] => done!(conn, id)
		["list", .. as rest] => list!(conn, rest)
		["tagged", label] => tagged!(conn, label)
		["next"] => next!(conn)
		["stats"] => stats!(conn)
		["check"] => check!(conn)
		_ => Err(usage)
	}
	conn.close!()
	done
}

usage : Str
usage = "usage: [--db FILE] add TITLE [--project P] [--priority 0-3] [--due YYYY-MM-DD] [--tag LABEL].. [--ref KEY] | done ID | list [--project P] [--open] [--due-by YYYY-MM-DD] [--title TEXT] [--sort urgent|due|newest] [--page N] | tagged LABEL | next | stats | check"

## Opens the database, applies the migration files that it does not have,
## and checks that it is the schema. On basic-cli, with one connection, the
## app can apply its own migrations at start (a server on SQLite cannot: see
## the migrations guide).
open! : Str => Try(Sql.Conn(Tasks.Lite), Str)
open! = |file| {
	db = Sqlite.open!(Path.unix(file), {}).map_err(|e| "cannot open ${file}: ${Str.inspect(e)}")?
	conn : Sql.Conn(Tasks.Lite)
	conn = Sql.connect!(SqliteCli.driver(db)).map_err(db_text)?
	files = Migrations.all.map_err(db_text)?
	_ = conn.migrate!(files).map_err(db_text)?
	# A default or check that `verify!` cannot read is not drift (`kept_drift`).
	drift = conn.verify!(Tasks.schema).map_ok(|ds| Sql.kept_drift(ds, []).other).map_err(db_text)?
	if drift.is_empty() {
		Ok(conn)
	} else {
		Err("the database differs from the schema: ${Str.join_with(drift.map(Sql.drift_text), "; ")}")
	}
}

# ------------------------------------------------------------- add

## What `add` was given.
Adding : { title : Str, project : Str, priority : I32, due : Try(Sql.Date, [None]), tags : List(Str), ref : Try(Str, [None]) }

## The new task, its project made when it is new, and its labels, in one
## transaction: when a step fails, nothing of it is written.
add! : Sql.Conn(Tasks.Lite), Adding => Try(Sql.Key(Tasks.Task), [Db(Sql.Error), App([NoProject]), TooManyRetries(Sql.Error)])
add! = |conn, a| conn.transaction!(
	{},
	|tx| {
		(_, found) = tx.run!(Tasks.ensure_project(a.project))?
		project = found ? |_| App(NoProject)
		task = new_task(project, a)
		written = match a.ref {
			# A task with a ref is an upsert on the ref.
			Ok(_) => tx.run!(Tasks.import_task(task))
			Err(_) => tx.run!(Tasks.add_task(task))
		}
		id = written?
		if !a.tags.is_empty() {
			_ = tx.run!(Tasks.tag(id, a.tags))?
			{}
		}
		Ok(id)
	},
)

## A `?:` field is there or not: one record for each case.
new_task : Sql.Key(Tasks.Project), Adding -> Tasks.NewTask
new_task = |project, a| match (a.due, a.ref) {
	(Ok(due), Ok(ref)) => { project, title: a.title, priority: a.priority, due, ref }
	(Ok(due), Err(_)) => { project, title: a.title, priority: a.priority, due }
	(Err(_), Ok(ref)) => { project, title: a.title, priority: a.priority, ref }
	(Err(_), Err(_)) => { project, title: a.title, priority: a.priority }
}

add_command! : Sql.Conn(Tasks.Lite), Str, List(Str) => Try({}, Str)
add_command! = |conn, title, rest| {
	a = adding(title, rest)?
	id = add!(conn, a).map_err(add_text)?
	say!("task #${id.value().to_str()}")
}

## The options of `add`.
adding : Str, List(Str) -> Try(Adding, Str)
adding = |title, rest| {
	var $a = { title, project: "inbox", priority: 0, due: Err(None), tags: [], ref: Err(None) }
	var $rest = rest
	while !$rest.is_empty() {
		match $rest {
			["--project", p, .. as more] => {
				$a = { ..$a, project: p }
				$rest = more
			}
			["--priority", p, .. as more] => {
				$a = { ..$a, priority: I32.from_str(p) ? |_| "a priority is a number: ${p}" }
				$rest = more
			}
			["--due", d, .. as more] => {
				$a = { ..$a, due: Ok(Sql.Date.from_str(d) ? |_| "a date is YYYY-MM-DD: ${d}") }
				$rest = more
			}
			["--tag", t, .. as more] => {
				$a = { ..$a, tags: $a.tags.append(t) }
				$rest = more
			}
			["--ref", r, .. as more] => {
				$a = { ..$a, ref: Ok(r) }
				$rest = more
			}
			_ => return Err(usage)
		}
	}
	Ok($a)
}

# ------------------------------------------------------------- the others

done! : Sql.Conn(Tasks.Lite), Str => Try({}, Str)
done! = |conn, text| {
	# A key from outside the program: `Sql.Key.of` says whose it is.
	id = I64.from_str(text) ? |_| "a task id is a number: ${text}"
	match conn.run!(Tasks.finish(Sql.Key.of(id))).map_err(db_text)? {
		[title] => say!("done: ${title}")
		_ => Err("no open task #${text}")
	}
}

list! : Sql.Conn(Tasks.Lite), List(Str) => Try({}, Str)
list! = |conn, rest| {
	(project_name, f) = filter_of(rest)?
	project = match project_name {
		Ok(name) =>
			match conn.run!(Tasks.project_id(name)).map_err(db_text)? {
				Ok(id) => Ok(id)
				Err(NotFound) => return Err("no project ${name}")
			}
		Err(_) => Err(None)
	}
	page = conn.run!(Tasks.list({ ..f, project })).map_err(db_text)?
	for t in page.rows {
		say!(line(t))?
	}
	shown = page.rows.len()
	say!("${shown.to_str()} of ${page.total.to_str()} tasks, page ${(f.page + 1).to_str()}")
}

## The options of `list`: the project's name, and the other filters.
filter_of : List(Str) -> Try((Try(Str, [None]), Tasks.Filter), Str)
filter_of = |rest| {
	var $project = Err(None)
	var $f = { project: Err(None), open: Bool.False, due_by: Err(None), title_has: Err(None), sort: Urgent, page: 0 }
	var $rest = rest
	while !$rest.is_empty() {
		match $rest {
			["--project", p, .. as more] => {
				$project = Ok(p)
				$rest = more
			}
			["--open", .. as more] => {
				$f = { ..$f, open: Bool.True }
				$rest = more
			}
			["--due-by", d, .. as more] => {
				$f = { ..$f, due_by: Ok(Sql.Date.from_str(d) ? |_| "a date is YYYY-MM-DD: ${d}") }
				$rest = more
			}
			["--title", s, .. as more] => {
				$f = { ..$f, title_has: Ok(s) }
				$rest = more
			}
			["--sort", s, .. as more] => {
				sort = match s {
					"urgent" => Urgent
					"due" => Due
					"newest" => Newest
					_ => return Err("a sort is urgent, due or newest: ${s}")
				}
				$f = { ..$f, sort }
				$rest = more
			}
			["--page", n, .. as more] => {
				page = U64.from_str(n) ? |_| "a page is a number from 1: ${n}"
				$f = { ..$f, page: if (page > 0) page - 1 else 0 }
				$rest = more
			}
			_ => return Err(usage)
		}
	}
	Ok(($project, $f))
}

## One task, as a line of text.
line : Tasks.Task -> Str
line = |t| {
	mark = if (t.done) "x" else " "
	due = match t.?due {
		Ok(d) => ", due ${d.to_str()}"
		Err(_) => ""
	}
	ref = match t.?ref {
		Ok(r) => ", ${r}"
		Err(_) => ""
	}
	"#${t.id.value().to_str()} [${mark}] ${t.title} (priority ${t.priority.to_str()}${due}${ref})"
}

tagged! : Sql.Conn(Tasks.Lite), Str => Try({}, Str)
tagged! = |conn, label| {
	for t in conn.run!(Tasks.tagged(label)).map_err(db_text)? {
		say!(line(t))?
	}
	Ok({})
}

next! : Sql.Conn(Tasks.Lite) => Try({}, Str)
next! = |conn| {
	for r in conn.run!(Tasks.next_per_project({})).map_err(db_text)? {
		say!("${r.project}: ${r.title} (priority ${r.priority.to_str()})")?
	}
	Ok({})
}

stats! : Sql.Conn(Tasks.Lite) => Try({}, Str)
stats! = |conn| {
	for r in conn.run!(Tasks.stats({})).map_err(db_text)? {
		say!("${r.project}: ${r.open.to_str()} open, ${r.done.to_str()} done")?
	}
	Ok({})
}

say! : Str => Try({}, Str)
say! = |text| Stdout.line!(text).map_err(Str.inspect)

# ------------------------------------------------------------- check

## The app's checks, on a database with no projects (a new file after
## `migrate.roc -- up`): each step's result against the value that it must
## be. One line each; an error when one fails.
check! : Sql.Conn(Tasks.Lite) => Try({}, Str)
check! = |conn| {
	if conn.run!(Tasks.project_count).map_err(db_text)? != 0 {
		return Err("check needs a database with no projects")
	}
	task = |title, project, priority| { title, project, priority, due: Err(None), tags: [], ref: Err(None) }
	added = [
		add!(conn, { ..task("Write the report", "work", 2), due: Ok(date("2026-12-01")), tags: ["writing"] }),
		add!(conn, task("Buy milk", "home", 1)),
		add!(conn, { ..task("Fix the bike", "home", 3), due: Ok(date("2026-11-30")) }),
		add!(conn, task("Plan the trip", "home", 0)),
		add!(conn, { ..task("Review PR 7", "work", 3), tags: ["code", "review"], ref: Ok("GH-7") }),
	]
	again = add!(conn, { ..task("Review PR 7 again", "work", 3), ref: Ok("GH-7") })
	twice = conn.run!(Tasks.add_task({ project: Sql.Key.of(1), title: "Another GH-7", ref: "GH-7" }))
	bad = add!(conn, task("Dig the garden", "garden", 9))
	projects = conn.run!(Tasks.project_count)
	home_id = (conn.run!(Tasks.project_id("home")) ?? Err(NotFound)) ?? Sql.Key.of(0)
	all = { project: Err(None), open: Bool.False, due_by: Err(None), title_has: Err(None), sort: Newest, page: 0 }
	urgent_home = conn.run!(Tasks.list({ ..all, project: Ok(home_id), open: Bool.True, sort: Urgent }))
	newest = conn.run!(Tasks.list(all))
	second = conn.run!(Tasks.list({ ..all, page: 1 }))
	finished = conn.run!(Tasks.finish(Sql.Key.of(3)))
	finished_again = conn.run!(Tasks.finish(Sql.Key.of(3)))
	due_soon = conn.run!(Tasks.list({ ..all, open: Bool.True, due_by: Ok(date("2026-12-01")), sort: Due }))
	starting = conn.run!(Tasks.list({ ..all, title_has: Ok("PR") }))
	lower_the = conn.run!(Tasks.list({ ..all, title_has: Ok("the") }))
	more_tags = conn.run!(Tasks.tag(Sql.Key.of(5), ["code", "urgent"]))
	reviews = conn.run!(Tasks.tagged("review"))
	next = conn.run!(Tasks.next_per_project({}))
	counts = conn.run!(Tasks.stats({}))
	results = [
		equal("add: five tasks in two new projects, one transaction each", added.map(|r| r.map_ok(|k| k.value()).map_err(add_text)), [Ok(1), Ok(2), Ok(3), Ok(4), Ok(5)]),
		equal("add with a ref again: an upsert, the same task", again.map_ok(|k| k.value()).map_err(add_text), Ok(5)),
		equal("a ref is unique (unique_index)", twice.map_ok(|k| k.value()).map_err(|Db(e)| class_of(e)), Err("Unique tasks.ref")),
		equal(
			"a failed step rolls the transaction back",
			bad.map_err(
				|e| match e {
					Db(d) => "Db ${class_of(d)}"
					_ => add_text(e)
				},
			),
			Err("Db Check tasks_priority_range"),
		),
		equal("the rolled back project is not there", projects.map_err(db_text), Ok(2)),
		equal("list: open tasks of a project, most urgent first", ids(urgent_home), Ok(([3, 2, 4], 3))),
		equal("list: the first page of all tasks, newest first", ids(newest), Ok(([5, 4, 3], 5))),
		equal("list: the second page", ids(second), Ok(([2, 1], 5))),
		equal("done: RETURNING the title", finished.map_err(db_text), Ok(["Fix the bike"])),
		equal("done again: no open task", finished_again.map_err(db_text), Ok([])),
		equal("list: open tasks due by a day", ids(due_soon), Ok(([1], 1))),
		equal("list: titles that contain a text", ids(starting), Ok(([5], 1))),
		equal("list: a text in the middle of titles", ids(lower_the), Ok(([4, 3, 1], 3))),
		equal("the upsert changed the title", starting.map_ok(|p| p.rows.map(|t| t.title)).map_err(db_text), Ok(["Review PR 7 again"])),
		equal("tag: a label that the task has is skipped", more_tags.map_ok(|w| w.affected).map_err(db_text), Ok(1)),
		equal("tagged: a subquery on the labels", reviews.map_ok(|ts| ts.map(|t| t.id.value())).map_err(db_text), Ok([5])),
		equal("next: a window function, one task per project", next.map_err(db_text), Ok([{ project: "home", title: "Buy milk", priority: 1 }, { project: "work", title: "Review PR 7 again", priority: 3 }])),
		equal("stats: a group with two counts", counts.map_err(db_text), Ok([{ project: "home", open: 2, done: 1 }, { project: "work", open: 2, done: 0 }])),
	]
	var $failed = 0
	for r in results {
		match r {
			Ok(name) => say!("ok    ${name}")?
			Err(why) => {
				say!("FAIL  ${why}")?
				$failed = $failed + 1
			}
		}
	}
	if $failed == 0 {
		say!("all ${results.len().to_str()} checks passed")
	} else {
		Err("${$failed.to_str()} checks failed")
	}
}

equal : Str, a, a -> Try(Str, Str) where [a.is_eq : a, a -> Bool]
equal = |name, got, want| if (got == want) Ok(name) else Err("${name}: got ${Str.inspect(got)}, want ${Str.inspect(want)}")

## The ids of a page and its total.
ids : Try(Sql.Page(Tasks.Task), [Db(Sql.Error)]) -> Try((List(I64), U64), Str)
ids = |page| page.map_ok(|p| (p.rows.map(|t| t.id.value()), p.total)).map_err(db_text)

## A date of the checks: a constant, so a bad one stops at the first run.
date : Str -> Sql.Date
date = |text| match Sql.Date.from_str(text) {
	Ok(d) => d
	Err(_) => crash "not a date: ${text}"
}

expect adding("x", ["--project", "work", "--priority", "2", "--tag", "a", "--tag", "b"]) == Ok({ title: "x", project: "work", priority: 2, due: Err(None), tags: ["a", "b"], ref: Err(None) })
expect adding("x", ["--priority", "high"]).is_err()
expect filter_of(["--open", "--page", "2", "--sort", "due"]).map_ok(|(_, f)| (f.open, f.page, f.sort == Due)) == Ok((Bool.True, 1, Bool.True))

## A server error's class and the name it carries; another error as text.
class_of : Sql.Error -> Str
class_of = |e| match e {
	Server(Unique({ constraint, .. })) => "Unique ${constraint}"
	Server(Check({ constraint, .. })) => "Check ${constraint}"
	_ => Sql.error_text(e)
}

## A database error as text, without its tag (03 R488).
db_text : [Db(Sql.Error)] -> Str
db_text = |Db(e)| Sql.error_text(e)

## An error of `add!` as text.
add_text : [Db(Sql.Error), App([NoProject]), TooManyRetries(Sql.Error)] -> Str
add_text = |e| match e {
	Db(d) => Sql.error_text(d)
	App(NoProject) => "the project was not written"
	TooManyRetries(d) => "too many retries; the last error: ${Sql.error_text(d)}"
}
