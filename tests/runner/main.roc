# The runner of Phase 4 (05 §3.9, §10, §11) against a scripted driver: what
# `Sql.connect!`, `run!`, `then`, `Sql.all`, `atomic`, `map` and `with_extra`
# send, and what they return, including every error path the runner owns
# (a server error and its class, a connection failure, a decode error, a
# missing extra, a reply count the statement did not expect, a failed step
# inside `atomic`, a COMMIT answered with ROLLBACK).
#
# Then the transactions of Phase 7 (05 §6.3, 14): `conn.transaction!` with a
# commit, a rollback on the body's error (a server error and the
# application's own), a COMMIT answered with ROLLBACK, a retry then success,
# retries exhausted (at BEGIN and at COMMIT), savepoints released, rolled
# back and nested, the busy guard, `atomic()` and a split write inside a
# transaction, and the options on BEGIN of each dialect.
#
# Then the migration runner of Phase 8 (05 §9.4, §9.5): the history, the
# sections under the runners' lock, a section another runner did, a changed
# file, a file of another dialect, and the SQLite rebuild (foreign keys off
# around it, the saved indexes, a broken key, keys still on).
#
# The driver answers by the statement's text and prints each request, so the
# transcript is the golden file tests/expected/runner.txt. Each case also
# compares its result with the value it must be and prints `ok` or `FAIL`;
# a failure makes the program exit with an error.
# Run: roc tests/runner/main.roc
app [] { sql: "../../src/internal.roc" }

import sql.Ast
import sql.Dialect
import sql.Sql
import sql.Sqlite
import sql.Postgres

Lite : Sqlite.Db({})

Pg : Postgres.Db({})

Person : { id : I64, name : Str, team ?: I64, born : Sql.Date }

people : Sql.Table(Lite, Person)
people = Sql.table("people")

pg_people : Sql.Table(Pg, Person)
pg_people = Sql.table("people")

Named : { name : Str, team : Try(I64, [Null]), born : Sql.Date }

older_than : I64 -> Sql.Prepared(Lite, List(Named))
older_than = |min| Sql.from(people).filter(|p| p.id > min).select(|p| { name: p.name, team: Sql.null(p.?team), born: p.born }).ready()

count_people : {} -> Sql.Prepared(Lite, List({ n : U64 }))
count_people = |{}| Sql.from(people).totals(|rows| { n: rows.len() }).ready()

pg_delete : I64 -> Sql.Prepared(Pg, Sql.Written)
pg_delete = |id| Sql.delete(pg_people, |p| p.id == id).ready()

lite_delete : I64 -> Sql.Prepared(Lite, Sql.Written)
lite_delete = |id| Sql.delete(people, |p| p.id == id).ready()

pg_names : I64 -> Sql.Prepared(Pg, List({ name : Str }))
pg_names = |min| Sql.from(pg_people).filter(|p| p.id > min).select(|p| { name: p.name }).ready()

## A hand-built write: `DELETE FROM "people" WHERE "id" = <tenant extra>`.
delete_tenant : Sql.Prepared(Lite, Sql.Written)
delete_tenant = Sql.from_ast(Delete({ ctes: [], schema: "", table: "people", alias: "t1", using: Err(None), filter: Ok(Compare({ op: Eq, left: Column({ source: "t1", name: "id" }), right: Extra({ name: "tenant", ty: BigInt }) })), returning: [] }), Sql.read_written)

## An insert whose rows leave out different fields: two steps on SQLite
## (05 §3.7), each with its own reply.
two_shapes : Sql.Prepared(Lite, List({ id : I64 }))
two_shapes = Sql.from_ast(Insert({ ctes: [], schema: "", table: "people", alias: "t1", columns: ["id", "team"], rows: Values([[Value(Literal(Int(1))), Default], [Value(Literal(Int(2))), Value(Literal(Int(5)))]]), conflict: Err(None), returning: [{ alias: "id", value: Column({ source: "t1", name: "id" }) }] }), Sql.read_rows)

## Writes of Phase 5 whose rows the program has only when it runs: written
## out per run of a row shape (SQLite) when the statement runs (12 F-5.2).
Note : { id : I64, text : Str, tag ?: Str }

NewNote : { text : Str, tag ?: Str }

notes : Sql.Table(Lite, Note)
notes = Sql.table("notes")

note_new = notes.without(|{ id: _, ..r }| r)

add_notes : List(NewNote) -> Sql.Prepared(Lite, List({ id : I64 }))
add_notes = |ns| note_new.insert_many(ns).returning(|n| { id: n.id }).ready()

add_note : NewNote -> Sql.Prepared(Lite, Sql.Written)
add_note = |n| notes_new.insert(n).ready()

## One row and one value (03 R230 to R232): each is its own decoder given to
## the read, so a chain whose lambda captures a value is bound as `ready()`'s.
first_older : I64 -> Sql.Prepared(Lite, Try(Named, [NotFound]))
first_older = |min| Sql.from(people).filter(|p| p.id > min).select(|p| { name: p.name, team: Sql.null(p.?team), born: p.born }).ready_one()

named : Str -> Sql.Prepared(Lite, Try(Person, [NotFound]))
named = |name| Sql.from(people).filter(|p| p.name == name).ready_one()

people_count : Sql.Prepared(Lite, { n : U64 })
people_count = Sql.from(people).totals(|rows| { n: rows.len() }).ready_value()

first_dynamic : Sql.Prepared(Lite, Try(Named, [NotFound]))
first_dynamic = Sql.from(people).select(|p| { name: p.name, team: Sql.null(p.?team), born: p.born }).dynamic().ready_one()

## At most one row (03 R297): `LIMIT 2`, and the count of the reply's rows
## decides between the row, `NotFound` and `MoreThanOne`.
single_older : I64 -> Sql.Prepared(Lite, Try(Named, [NotFound, MoreThanOne]))
single_older = |min| Sql.from(people).filter(|p| p.id > min).select(|p| { name: p.name, team: Sql.null(p.?team), born: p.born }).ready_single()

single_dynamic : Sql.Prepared(Lite, Try(Named, [NotFound, MoreThanOne]))
single_dynamic = Sql.from(people).select(|p| { name: p.name, team: Sql.null(p.?team), born: p.born }).dynamic().ready_single()

## Phase 15 (03 R285 to R291): a page and its total, a script, a text with a NUL.
paged_people : Sql.Prepared(Lite, Sql.Page(Named))
paged_people = Sql.from(people).select(|p| { name: p.name, team: Sql.null(p.?team), born: p.born }).ready_paged()

seed : Sql.Prepared(Lite, {})
seed = Sql.Unchecked.script("CREATE TABLE tags (t TEXT); INSERT INTO tags VALUES ('a;b')")

seed_file : Str -> Sql.Prepared(Lite, {})
seed_file = |text| Sql.Unchecked.script(Sql.Unchecked.Script.from_text(text))

with_nul : Sql.Prepared(Lite, Sql.Written)
with_nul = Sql.Unchecked.execute(Sql.Unchecked.pieces([Text("DELETE FROM people WHERE name = 'a\u(0)b'")]))

note_id : NewNote -> Sql.Prepared(Lite, { id : I64 })
note_id = |n| notes_new.insert(n).returning_one(|x| { id: x.id }).ready()

# ---------------------------------------------------------------------------
# The scripted driver.

cell : Str, Dialect.Cell -> { name : Str, cell : Dialect.Cell }
cell = |name, c| { name, cell: c }

reply : List(Dialect.Row) -> Dialect.Reply
reply = |rows| { rows, affected: 0, tag: "" }

## The answer to each statement, by its text. The default is an empty reply.
Script : Str -> Try(Dialect.Reply, Dialect.DriverError)

normal : Script
normal = |sql|
	if sql.starts_with("SELECT \"t1\".\"born\"") {
		Ok(reply([[cell("born", Text("1990-05-17")), cell("name", Text("ann")), cell("team", Int(3))], [cell("born", Text("2001-01-31")), cell("name", Text("bob")), cell("team", Null)]]))
	} else if sql.starts_with("SELECT COUNT") or sql.starts_with("SELECT CAST(COUNT") or sql.contains("count(*)") {
		Ok(reply([[cell("n", Int(2))]]))
	} else if sql.starts_with("DELETE") {
		Ok({ rows: [], affected: 1, tag: "DELETE 1" })
	} else {
		Ok(reply([]))
	}

## A unique violation on the read, as SQLite reports it.
unique : Script
unique = |sql| if (sql.starts_with("SELECT")) Err(Server({ code: "2067", message: "UNIQUE constraint failed: people.name" })) else normal(sql)

## A text where the read needs a date.
bad_date : Script
bad_date = |sql|
	if sql.starts_with("SELECT \"t1\".\"born\"") {
		Ok(reply([[cell("born", Text("17/05/1990")), cell("name", Text("ann")), cell("team", Null)]]))
	} else {
		normal(sql)
	}

## The second step of an atomic sequence fails.
fail_second : Script
fail_second = |sql| if (sql.starts_with("DELETE")) Err(Server({ code: "787", message: "FOREIGN KEY constraint failed" })) else normal(sql)

## PostgreSQL ends an aborted transaction's COMMIT with the tag ROLLBACK.
rolled_back : Script
rolled_back = |sql| if (sql == "COMMIT") Ok({ rows: [], affected: 0, tag: "ROLLBACK" }) else Ok(reply([[cell("name", Text("ann"))]]))

## An insert returns one row per row it wrote, each holding how many rows
## its statement wrote, so a merged reply shows which statement gave a row.
counted : Script
counted = |sql|
	if sql.starts_with("INSERT") {
		n = sql.split_on("), (").len().to_i64_wrap()
		Ok({ rows: List.repeat([cell("id", Int(n))], n.to_u64_wrap()), affected: n.to_u64_wrap(), tag: "INSERT 0 ${n.to_str()}" })
	} else {
		normal(sql)
	}

## The second statement of a split insert fails.
fail_split : Script
fail_split = |sql| if (sql.starts_with("INSERT") and sql.contains("\"tag\"")) Err(Server({ code: "2067", message: "UNIQUE constraint failed: notes.text" })) else counted(sql)

## The connection is gone.
gone : Script
gone = |_| Err(Connection("the database file is gone"))

## A serialisation failure for the DELETE of the first attempt (its
## parameter is the attempt, `tx.attempt()`), as PostgreSQL reports it.
serial_once : Dialect.Request -> Try(Dialect.Reply, Dialect.DriverError)
serial_once = |req|
	if req.sql.starts_with("DELETE") and req.params == [Int(1)] {
		Err(Server({ code: "40001", message: "could not serialize access due to concurrent update" }))
	} else if req.sql.starts_with("DELETE") {
		Ok({ rows: [], affected: 1, tag: "DELETE 1" })
	} else {
		normal(req.sql)
	}

## SQLite stays locked by another connection: `BEGIN IMMEDIATE` is busy.
locked : Script
locked = |sql| if (sql.starts_with("BEGIN")) Err(Server({ code: "5", message: "database is locked" })) else normal(sql)

## PostgreSQL finds a deadlock at every COMMIT.
deadlocked : Script
deadlocked = |sql| if (sql == "COMMIT") Err(Server({ code: "40P01", message: "deadlock detected" })) else normal(sql)

## The DELETE of id 2 breaks a foreign key; the others succeed.
fk_on_two : Dialect.Request -> Try(Dialect.Reply, Dialect.DriverError)
fk_on_two = |req|
	if req.sql.starts_with("DELETE") and req.params == [Int(2)] {
		Err(Server({ code: "787", message: "FOREIGN KEY constraint failed" }))
	} else if req.sql.starts_with("DELETE") {
		Ok({ rows: [], affected: 1, tag: "DELETE 1" })
	} else {
		normal(req.sql)
	}

## The migration runner (05 §9.4, §9.5): an empty history; `PRAGMA
## foreign_keys` off inside a rebuild's transaction; no broken key.
fresh : Script
fresh = |sql|
	if sql.starts_with("PRAGMA foreign_keys") and !sql.contains("=") {
		Ok(reply([[cell("foreign_keys", Int(0))]]))
	} else if sql.starts_with("SELECT pg_try_advisory_lock") {
		Ok(reply([[cell("locked", Bool(Bool.True))]]))
	} else if sql.starts_with("SELECT \"sql\" FROM sqlite_schema") {
		Ok(reply([[cell("sql", Text("CREATE INDEX \"posts_author_index\" ON \"posts\" (\"author\")"))]]))
	} else {
		Ok(reply([]))
	}

## Another runner applied the first section already: the history row is at 1.
applied_once : Script
applied_once = |sql| if (sql.starts_with("SELECT \"done\"")) Ok(reply([[cell("done", Int(1))]])) else fresh(sql)

## `PRAGMA foreign_key_check` finds a row of `tags` whose key is broken.
broken_key : Script
broken_key = |sql| if (sql == "PRAGMA foreign_key_check") Ok(reply([[cell("table", Text("tags")), cell("rowid", Int(1)), cell("parent", Text("posts")), cell("fkid", Int(0))]])) else fresh(sql)

## A pool ran `PRAGMA foreign_keys = OFF` on another connection: still on.
keys_on : Script
keys_on = |sql| if (sql == "PRAGMA foreign_keys") Ok(reply([[cell("foreign_keys", Int(1))]])) else fresh(sql)

## The history has the file with another checksum.
changed_file : Script
changed_file = |sql| if (sql.starts_with("SELECT \"name\"")) Ok(reply([[cell("name", Text("0001_a")), cell("checksum", Text("other")), cell("sections", Int(1)), cell("done", Int(1))]])) else fresh(sql)

pg_file : Try(Sql.Migration, [Db(Sql.Error)])
pg_file = Sql.migration("0001_a", "-- reify-sql migration 0001_a dialect postgres from x\nCREATE TABLE \"a\" (\"x\" BIGINT);\nALTER TABLE \"a\" ADD COLUMN \"y\" TEXT;\n")

lite_file : Try(Sql.Migration, [Db(Sql.Error)])
lite_file = Sql.migration("0001_a", "-- reify-sql migration 0001_a dialect sqlite from x\nCREATE TABLE \"a\" (\"x\" INTEGER) STRICT;\n")

lite_rebuild : Try(Sql.Migration, [Db(Sql.Error)])
lite_rebuild = Sql.migration("0002_b", "-- reify-sql migration 0002_b dialect sqlite from y\n-- reify: sqlite-rebuild \"posts\"\nCREATE TABLE \"posts_reify_new\" (\"id\" INTEGER PRIMARY KEY) STRICT;\nINSERT INTO \"posts_reify_new\" (\"id\") SELECT \"id\" FROM \"posts\";\n")

## A driver that prints each request and answers it from the script.
scripted : Script -> Dialect.Driver
scripted = |answer| by_request(|req| answer(req.sql))

## The same, with a script that reads the whole request (its parameters too).
by_request : (Dialect.Request -> Try(Dialect.Reply, Dialect.DriverError)) -> Dialect.Driver
by_request = |answer| {
	run! = |req| {
		echo!("  > ${req.sql}${params_text(req.params)}\n")
		answer(req)
	}
	connection : Dialect.Connection
	connection = {
		execute!: run!,
		begin!: |text| {
			echo!("  > ${text}\n")
			match answer({ sql: text, params: [], columns: [], returns_rows: Bool.False }) {
				Ok(_) => Ok({ execute!: run! })
				Err(e) => Err(e)
			}
		},
		release!: |{}| echo!("  > (release)\n"),
	}
	{ acquire!: |{}| Ok(connection), shutdown!: |{}| {} }
}

## The scripted driver with a `sleep!` that prints the wait (03 R44).
waiting : Script -> Dialect.Driver
waiting = |answer| {
	d = scripted(answer)
	{ acquire!: d.acquire!, shutdown!: d.shutdown!, sleep!: |ms| echo!("  > (sleep ${ms.to_str()} ms)\n") }
}

## A driver that knows its connection is pinned by an open transaction: a
## statement that does not come through the transaction's `Pinned` is
## refused with `InTransaction` (Dialect.DriverError, 14 F-7.1). A
## stateless script cannot track `begin!`, so this driver refuses every
## statement outside the session statements on its unpinned path.
guarded : Script -> Dialect.Driver
guarded = |answer| {
	run! = |req| {
		echo!("  > ${req.sql}${params_text(req.params)}\n")
		answer(req.sql)
	}
	outer! = |req|
		if req.sql.starts_with("PRAGMA") {
			run!(req)
		} else {
			echo!("  > (refused, the connection is in a transaction) ${req.sql}\n")
			Err(InTransaction)
		}
	connection : Dialect.Connection
	connection = {
		execute!: outer!,
		begin!: |text| {
			echo!("  > ${text}\n")
			Ok({ execute!: run! })
		},
		release!: |{}| echo!("  > (release)\n"),
	}
	{ acquire!: |{}| Ok(connection), shutdown!: |{}| {} }
}

## A driver with the optional fields of Phase 15 (03 R285, R289, R290):
## `run_all!` prints one line for the flight, then its requests; `script!`
## prints its text; `status!` gives `status`.
piped : Script, [Idle, InTransaction, Failed] -> Dialect.Driver
piped = |answer, status| {
	run! = |req| {
		echo!("  > ${req.sql}${params_text(req.params)}\n")
		answer(req.sql)
	}
	flight! = |requests| {
		echo!("  > (run_all: ${requests.len().to_str()} statements, one round trip)\n")
		var $out = []
		var $i = 0
		for r in requests {
			match run!(r) {
				Ok(x) => {
					$out = $out.append(x)
				}
				Err(error) => return Err({ step: $i, error })
			}
			$i = $i + 1
		}
		Ok($out)
	}
	script! = |text| {
		echo!("  > (script) ${text}\n")
		answer(text).map_ok(|_| {})
	}
	pinned : Dialect.Pinned
	pinned = { execute!: run!, run_all!: flight!, script! }
	connection : Dialect.Connection
	connection = {
		execute!: run!,
		begin!: |text| {
			echo!("  > ${text}\n")
			Ok(pinned)
		},
		release!: |{}| echo!("  > (release)\n"),
		run_all!: flight!,
		script!,
		status!: |{}| {
			echo!("  > (status)\n")
			Ok(status)
		},
	}
	{ acquire!: |{}| Ok(connection), shutdown!: |{}| {} }
}

## A driver with named statements (03 R303): `prepare!` prints the name and
## the text, `execute_named!` prints the name and the values (no text: no
## parse), on the connection and on the pinned one. `preset` names the
## PostgreSQL `SET TimeZone` (03 R376), so `Sql.connect!` does not send it.
named_driver : Script -> Dialect.Driver
named_driver = |answer| {
	run! = |req| {
		echo!("  > ${req.sql}${params_text(req.params)}\n")
		answer(req.sql)
	}
	named! = |name, req| {
		echo!("  > (execute ${name})${params_text(req.params)}\n")
		answer(req.sql)
	}
	pinned : Dialect.Pinned
	pinned = { execute!: run!, execute_named!: named! }
	connection : Dialect.Connection
	connection = {
		execute!: run!,
		begin!: |text| {
			echo!("  > ${text}\n")
			Ok(pinned)
		},
		release!: |{}| echo!("  > (release)\n"),
		prepare!: |name, text| {
			echo!("  > (prepare ${name}) ${text}\n")
			Ok({})
		},
		execute_named!: named!,
		preset: ["SET TimeZone = 'UTC'"],
	}
	{ acquire!: |{}| Ok(connection), shutdown!: |{}| {} }
}

## The count of a page: two rows' worth.
paged : Script
paged = |sql| if (sql.contains("count(*) AS \"total\"")) Ok(reply([[cell("total", Int(2))]])) else normal(sql)

params_text : List(Dialect.Param) -> Str
params_text = |ps| if (ps.is_empty()) "" else "  ${Str.inspect(ps)}"

# ---------------------------------------------------------------------------
# The cases.

## The info of a failure that gives only a code and a message.
said : Str, Str -> Dialect.ServerInfo
said = |code, message| Dialect.info_of({ code, message })

check! : Str, Bool, Str => Bool
check! = |name, ok, got| {
	if ok {
		echo!("ok    ${name}\n")
	} else {
		echo!("FAIL  ${name}: ${got}\n")
	}
	ok
}

lite! : Script => Try(Sql.Conn(Lite), [Db(Sql.Error)])
lite! = |answer| Sql.connect!(scripted(answer))

pg! : Script => Try(Sql.Conn(Pg), [Db(Sql.Error)])
pg! = |answer| Sql.connect!(scripted(answer))

date : I64, I64, I64 -> Sql.Date
date = |y, m, d| Sql.Date.from_ymd(y, m, d) ?? Sql.Date.from_days(0)

main! = |_args| {
	var $all = Bool.True
	expected_rows = [{ name: "ann", team: Ok(3), born: date(1990, 5, 17) }, { name: "bob", team: Err(Null), born: date(2001, 1, 31) }]

	echo!("# connect: the session statements of SQLite, then a read\n")
	conn = lite!(normal) ? |_| Exit(2)
	got = conn.run!(older_than(1))
	$all = check!("run! decodes the rows", got == Ok(expected_rows), Str.inspect(got)) and $all

	echo!("# then: two statements, two results\n")
	pair = conn.run!(older_than(5).then(count_people({})))
	$all = check!("then", pair == Ok((expected_rows, [{ n: 2 }])), Str.inspect(pair)) and $all

	echo!("# all and map\n")
	many = conn.run!(Sql.all([older_than(1), older_than(2)]).map(|lists| lists.map(|l| l.len())))
	$all = check!("all, map", many == Ok([2, 2]), Str.inspect(many)) and $all

	echo!("# atomic: BEGIN IMMEDIATE, the steps, COMMIT\n")
	done = conn.with_extra("tenant", Int(7)).run!(older_than(1).then(delete_tenant).atomic())
	$all = check!("atomic", done == Ok((expected_rows, { affected: 1 })), Str.inspect(done)) and $all

	echo!("# a missing extra: nothing is sent\n")
	missing = conn.run!(delete_tenant)
	$all = check!("missing extra", missing == Err(Db(Bind({ slot: 0, message: "the value `tenant` that a transform asked for was not supplied; add it to the connection with `with_extra`" }))), Str.inspect(missing)) and $all

	echo!("# a server error, classified\n")
	u = lite!(unique) ? |_| Exit(2)
	unique_err = u.run!(older_than(1))
	$all = check!("unique", unique_err == Err(Db(Server(Unique({ constraint: "people.name", info: { ..said("2067", "UNIQUE constraint failed: people.name"), table: "people", column: "name" } })))), Str.inspect(unique_err)) and $all

	echo!("# a decode error names the column\n")
	b = lite!(bad_date) ? |_| Exit(2)
	decode_err = b.run!(older_than(1))
	$all = check!("decode", decode_err == Err(Db(Decode({ column: "born", expected: "a valid value", found: "the text \"17/05/1990\"" }))), Str.inspect(decode_err)) and $all

	echo!("# a failed step inside atomic: ROLLBACK, and its error\n")
	f = lite!(fail_second) ? |_| Exit(2)
	failed = f.with_extra("tenant", Int(7)).run!(older_than(1).then(delete_tenant).atomic())
	$all = check!("atomic failure", failed == Err(Db(Server(ForeignKey({ constraint: "", info: said("787", "FOREIGN KEY constraint failed") })))), Str.inspect(failed)) and $all

	echo!("# PostgreSQL: the session statement; a COMMIT answered with ROLLBACK\n")
	p = pg!(rolled_back) ? |_| Exit(2)
	rolled = p.run!(pg_names(1).atomic())
	$all = check!("rolled back", rolled == Err(Db(RolledBack)), Str.inspect(rolled)) and $all

	echo!("# a connection failure while opening\n")
	opened = lite!(gone)
	$all = check!(
		"connection",
		match opened {
			Err(Db(Connection(why))) => why == "the database file is gone"
			_ => Bool.False
		},
		"not a connection error",
	) and $all

	echo!("# a reply count the statement did not expect: two steps (two row shapes) read as rows\n")
	short = conn.run!(two_shapes)
	$all = check!("protocol", short == Err(Db(Protocol("a read expects one reply, and the driver gave 2"))), Str.inspect(short)) and $all

	echo!("# insert_many of two row shapes: a statement per run of a shape, in one transaction; RETURNING rows in input order\n")
	w = lite!(counted) ? |_| Exit(2)
	shaped = w.run!(add_notes([{ text: "a" }, { text: "b" }, { text: "c", tag: "x" }]))
	$all = check!("split insert", shaped == Ok([{ id: 2 }, { id: 2 }, { id: 1 }]), Str.inspect(shaped)) and $all

	echo!("# one row shape: one statement, no transaction\n")
	one = w.run!(add_note({ text: "d", tag: "y" }))
	$all = check!("one statement", one == Ok({ affected: 1 }), Str.inspect(one)) and $all

	echo!("# no rows: nothing is sent\n")
	none = w.run!(add_notes([]))
	$all = check!("no rows", none == Ok([]), Str.inspect(none)) and $all

	echo!("# a split insert sequenced with a read: each keeps its own result\n")
	both = w.run!(add_notes([{ text: "e" }, { text: "f", tag: "z" }]).then(count_people({})))
	$all = check!("split then", both == Ok(([{ id: 1 }, { id: 1 }], [{ n: 2 }])), Str.inspect(both)) and $all

	echo!("# the second statement of a split insert fails: ROLLBACK, and its error\n")
	fs = lite!(fail_split) ? |_| Exit(2)
	split_failed = fs.run!(add_notes([{ text: "g" }, { text: "h", tag: "q" }]))
	$all = check!("split failure", split_failed == Err(Db(Server(Unique({ constraint: "notes.text", info: { ..said("2067", "UNIQUE constraint failed: notes.text"), table: "notes", column: "text" } })))), Str.inspect(split_failed)) and $all

	echo!("# ready_one: LIMIT 1, and the first row\n")
	one_row = conn.run!(first_older(1))
	$all = check!("ready_one", one_row == Ok(Ok({ name: "ann", team: Ok(3), born: date(1990, 5, 17) })), Str.inspect(one_row)) and $all

	echo!("# ready_one with no row: NotFound\n")
	empty = lite!(|_| Ok(reply([]))) ? |_| Exit(2)
	no_row = empty.run!(named("zed"))
	$all = check!("ready_one, NotFound", no_row == Ok(Err(NotFound)), Str.inspect(no_row)) and $all

	echo!("# ready_one of a dynamic statement: LIMIT 1 as a placeholder\n")
	dyn_row = conn.run!(first_dynamic)
	$all = check!("dynamic ready_one", dyn_row == Ok(Ok({ name: "ann", team: Ok(3), born: date(1990, 5, 17) })), Str.inspect(dyn_row)) and $all

	echo!("# ready_single: LIMIT 2, and two rows are MoreThanOne\n")
	two_rows = conn.run!(single_older(1))
	$all = check!("ready_single, MoreThanOne", two_rows == Ok(Err(MoreThanOne)), Str.inspect(two_rows)) and $all

	echo!("# ready_single with one row: the row\n")
	lone = lite!(|_| Ok(reply([[cell("born", Text("1990-05-17")), cell("name", Text("ann")), cell("team", Int(3))]]))) ? |_| Exit(2)
	single_row = lone.run!(single_older(1))
	$all = check!("ready_single", single_row == Ok(Ok({ name: "ann", team: Ok(3), born: date(1990, 5, 17) })), Str.inspect(single_row)) and $all

	echo!("# ready_single with no row: NotFound\n")
	no_single = empty.run!(single_older(1))
	$all = check!("ready_single, NotFound", no_single == Ok(Err(NotFound)), Str.inspect(no_single)) and $all

	echo!("# ready_single of a dynamic statement: LIMIT 2 as a placeholder\n")
	dyn_single = conn.run!(single_dynamic)
	$all = check!("dynamic ready_single", dyn_single == Ok(Err(MoreThanOne)), Str.inspect(dyn_single)) and $all

	echo!("# ready_value: the one row of totals\n")
	counted_value = conn.run!(people_count)
	$all = check!("ready_value", counted_value == Ok({ n: 2 }), Str.inspect(counted_value)) and $all

	echo!("# ready_value whose reply has no row: a Protocol error\n")
	no_value = empty.run!(people_count)
	$all = check!("ready_value, no row", no_value == Err(Db(Protocol("`ready_value` reads one row, and the driver gave 0"))), Str.inspect(no_value)) and $all

	echo!("# returning_one: the one returned row, with no list\n")
	new_id = w.run!(note_id({ text: "j" }))
	$all = check!("returning_one", new_id == Ok({ id: 1 }), Str.inspect(new_id)) and $all

	# Transactions (Phase 7).
	echo!("# transaction: BEGIN IMMEDIATE, a read, a write, COMMIT\n")
	t1 = conn.transaction!(
		{},
		|tx| {
			rows = tx.run!(older_than(1))?
			gone_rows = tx.run!(lite_delete(rows.len().to_i64_wrap()))?
			Ok((rows.len(), gone_rows.affected))
		},
	)
	$all = check!("commit", t1 == Ok((2, 1)), Str.inspect(t1)) and $all

	echo!("# a failed statement ends the body: ROLLBACK, and the server's error\n")
	k = Sql.connect!(by_request(fk_on_two)) ? |_| Exit(2)
	t2 = k.transaction!({}, |tx| tx.run!(lite_delete(2)))
	$all = check!("rollback on a server error", t2 == Err(Db(Server(ForeignKey({ constraint: "", info: said("787", "FOREIGN KEY constraint failed") })))), Str.inspect(t2)) and $all

	echo!("# the application's error: ROLLBACK, and that error\n")
	t3 = conn.transaction!(
		{},
		|tx| {
			rows = tx.run!(older_than(1))?
			if (rows.len() < 5) Err(App(Insufficient)) else Ok(rows.len())
		},
	)
	$all = check!("rollback on the application's error", t3 == Err(App(Insufficient)), Str.inspect(t3)) and $all

	echo!("# PostgreSQL: a COMMIT answered with the tag ROLLBACK is Db(RolledBack), and is not retried\n")
	t4 = p.transaction!({}, |tx| tx.run!(pg_names(1)))
	$all = check!("rollback tag", t4 == Err(Db(RolledBack)), Str.inspect(t4)) and $all

	echo!("# PostgreSQL: a serialisation failure on the first attempt; the second commits\n")
	sp = Sql.connect!(by_request(serial_once)) ? |_| Exit(2)
	t5 = sp.transaction!({ isolation: Serializable }, |tx| tx.run!(pg_delete(tx.attempt().to_i64_wrap())).map_ok(|x| (tx.attempt(), x.affected)))
	$all = check!("retry then success", t5 == Ok((2, 1)), Str.inspect(t5)) and $all

	echo!("# SQLite stays busy at BEGIN: three attempts with retries 2, then TooManyRetries\n")
	lk = lite!(locked) ? |_| Exit(2)
	t6 = lk.transaction!({ retries: 2 }, |tx| tx.run!(older_than(1)))
	$all = check!("retries exhausted at BEGIN", t6 == Err(TooManyRetries(Server(Busy({ info: said("5", "database is locked") })))), Str.inspect(t6)) and $all

	echo!("# SQLite stays busy at BEGIN, with a driver that can wait: 10, 20, 40 ms between the attempts (03 R44)\n")
	slow = Sql.connect!(waiting(locked)) ? |_| Exit(2)
	slow_lite : Sql.Conn(Lite)
	slow_lite = slow
	t6w = slow_lite.transaction!({ retries: 3 }, |tx| tx.run!(older_than(1)))
	$all = check!("a wait between the attempts", t6w == Err(TooManyRetries(Server(Busy({ info: said("5", "database is locked") })))), Str.inspect(t6w)) and $all

	echo!("# PostgreSQL: a deadlock at every COMMIT; ROLLBACK after each; retries 1\n")
	dl = pg!(deadlocked) ? |_| Exit(2)
	t7 = dl.transaction!({ retries: 1, isolation: RepeatableRead }, |tx| tx.run!(pg_delete(7)))
	$all = check!("retries exhausted at COMMIT", t7 == Err(TooManyRetries(Server(Deadlock({ info: said("40P01", "deadlock detected") })))), Str.inspect(t7)) and $all

	echo!("# a savepoint released\n")
	t8 = conn.transaction!({}, |tx| tx.savepoint!(|s| s.run!(lite_delete(3))).map_ok(|x| x.affected))
	$all = check!("savepoint release", t8 == Ok(1), Str.inspect(t8)) and $all

	echo!("# a savepoint rolled back: its error is the savepoint's result, and the transaction commits\n")
	t9 = k.transaction!(
		{},
		|tx| {
			first = tx.run!(lite_delete(1))?
			inner = tx.savepoint!(|s| s.run!(lite_delete(2)))
			last = tx.run!(lite_delete(3))?
			Ok((first.affected, inner, last.affected))
		},
	)
	$all = check!("savepoint rollback", t9 == Ok((1, Err(Db(Server(ForeignKey({ constraint: "", info: said("787", "FOREIGN KEY constraint failed") })))), 1)), Str.inspect(t9)) and $all

	echo!("# nested savepoints: the inner one rolls back, the outer one is released\n")
	t10 = k.transaction!(
		{},
		|tx| tx.savepoint!(
			|outer| {
				a = outer.run!(lite_delete(1))?
				bb = outer.savepoint!(|inner| inner.run!(lite_delete(2)))
				cc = outer.savepoint!(|inner| inner.run!(lite_delete(3)))
				Ok((a.affected, bb.is_err(), cc.map_ok(|x| x.affected)))
			},
		),
	)
	$all = check!("nested savepoints", t10 == Ok((1, Bool.True, Ok(1))), Str.inspect(t10)) and $all

	echo!("# the application's error inside a savepoint ends the transaction too, when the body passes it on\n")
	t11 = conn.transaction!(
		{},
		|tx| {
			_ = tx.savepoint!(|_s| Err(App(Stop)))?
			Ok({})
		},
	)
	$all = check!("savepoint, application error", t11 == Err(App(Stop)), Str.inspect(t11)) and $all

	echo!("# the busy guard: the body uses the Conn it captured; the driver refuses it, and nothing is retried\n")
	g = Sql.connect!(guarded(normal)) ? |_| Exit(2)
	t12 = g.transaction!(
		{},
		|tx| {
			_ = tx.run!(older_than(1))?
			g.run!(older_than(2))
		},
	)
	$all = check!("busy guard", t12 == Err(Db(Busy(InTransaction))), Str.inspect(t12)) and $all

	echo!("# atomic() inside a transaction: a savepoint, not a second BEGIN\n")
	t13 = conn.transaction!({}, |tx| tx.with_extra("tenant", Int(7)).run!(older_than(1).then(delete_tenant).atomic()).map_ok(|(rows, x)| (rows.len(), x.affected)))
	$all = check!("atomic inside a transaction", t13 == Ok((2, 1)), Str.inspect(t13)) and $all

	echo!("# a split write inside a transaction fails in its second statement: undone to its savepoint; the body goes on and commits\n")
	t14 = fs.transaction!(
		{},
		|tx| {
			failed_write = tx.run!(add_notes([{ text: "g" }, { text: "h", tag: "q" }]))
			after = tx.run!(add_note({ text: "i" }))?
			Ok((failed_write, after.affected))
		},
	)
	$all = check!("split write inside a transaction", t14 == Ok((Err(Db(Server(Unique({ constraint: "notes.text", info: { ..said("2067", "UNIQUE constraint failed: notes.text"), table: "notes", column: "text" } })))), 1)), Str.inspect(t14)) and $all

	echo!("# options on BEGIN: PostgreSQL's isolation level and READ ONLY\n")
	t15 = p.transaction!({ isolation: RepeatableRead, read_only: Bool.True }, |tx| tx.run!(pg_names(1)))
	$all = check!("PostgreSQL options (COMMIT answered with ROLLBACK by this script)", t15 == Err(Db(RolledBack)), Str.inspect(t15)) and $all

	echo!("# options on BEGIN: SQLite's read-only transaction and its modes\n")
	t16 = conn.transaction!({ read_only: Bool.True, sqlite_mode: Exclusive }, |tx| tx.run!(count_people({})))
	t17 = conn.transaction!({ sqlite_mode: Exclusive, isolation: Serializable }, |tx| tx.run!(count_people({})))
	t18 = conn.transaction!({ sqlite_mode: Deferred }, |tx| tx.run!(count_people({})))
	$all = check!("SQLite options", [t16, t17, t18] == [Ok([{ n: 2 }]), Ok([{ n: 2 }]), Ok([{ n: 2 }])], Str.inspect([t16, t17, t18])) and $all

	echo!("# a non-retryable failure at BEGIN is the result\n")
	t19 = Sql.connect!(scripted(|sql| if (sql.starts_with("BEGIN")) Err(Connection("lost")) else normal(sql))) ? |_| Exit(2)
	t19_result = t19.transaction!({}, |tx| tx.run!(older_than(1)))
	$all = check!("BEGIN fails", t19_result == Err(Db(Connection("lost"))), Str.inspect(t19_result)) and $all

	# 03 R39: `PRAGMA query_only = OFF` runs on every exit path of a read-only
	# SQLite transaction, so a pooled connection never stays read-only.
	echo!("# a read-only transaction whose enter fails: query_only OFF, then ROLLBACK\n")
	no_enter = Sql.connect!(scripted(|sql| if (sql == "PRAGMA query_only = ON") Err(Server({ code: "1", message: "cannot" })) else normal(sql))) ? |_| Exit(2)
	t20 = no_enter.transaction!({ read_only: Bool.True, retries: 0 }, |tx| tx.run!(count_people({})))
	$all = check!("read-only, enter fails", t20 == Err(Db(Server(Other(said("1", "cannot"))))), Str.inspect(t20)) and $all
	echo!("# a read-only transaction whose body fails: query_only OFF, then ROLLBACK\n")
	t21 = conn.transaction!(
		{ read_only: Bool.True },
		|tx| {
			_ = tx.run!(count_people({}))?
			Err(App(Stop))
		},
	)
	$all = check!("read-only, body fails", t21 == Err(App(Stop)), Str.inspect(t21)) and $all
	echo!("# a read-only transaction whose leave fails: ROLLBACK, then query_only OFF once more\n")
	no_leave = Sql.connect!(scripted(|sql| if (sql == "PRAGMA query_only = OFF") Err(Connection("lost")) else normal(sql))) ? |_| Exit(2)
	t22 = no_leave.transaction!({ read_only: Bool.True }, |tx| tx.run!(count_people({})))
	$all = check!("read-only, leave fails", t22 == Err(Db(Connection("lost"))), Str.inspect(t22)) and $all
	echo!("# a read-only transaction whose COMMIT fails: query_only OFF before it\n")
	no_commit = Sql.connect!(scripted(|sql| if (sql == "COMMIT") Err(Connection("lost")) else normal(sql))) ? |_| Exit(2)
	t23 = no_commit.transaction!({ read_only: Bool.True }, |tx| tx.run!(count_people({})))
	$all = check!("read-only, COMMIT fails", t23 == Err(Db(Connection("lost"))), Str.inspect(t23)) and $all

	# The migration runner of Phase 8 (05 §9.4, §9.5).
	files = |list| list.map_try(|m| m) ?? []
	echo!("# migrate! on PostgreSQL: the history in one transaction, then each section in one, under the advisory lock\n")
	m1 = pg!(fresh) ? |_| Exit(2)
	r1 = m1.migrate!(files([pg_file]))
	$all = check!("migrate! runs the file", r1 == Ok({ ran: ["0001_a"], adopted: [], ahead: [] }), Str.inspect(r1)) and $all
	echo!("# migrate! where another runner applied the section: it reads the history again and skips it\n")
	m2 = pg!(applied_once) ? |_| Exit(2)
	r2 = m2.migrate!(files([pg_file]))
	$all = check!("another runner did it", r2 == Ok({ ran: [], adopted: [], ahead: [] }), Str.inspect(r2)) and $all
	echo!("# migrate! of a file whose text changed: refused, nothing runs\n")
	m3 = lite!(changed_file) ? |_| Exit(2)
	r3 = m3.migrate!(files([lite_file]))
	$all = check!("changed", r3 == Err(Db(Migration({ name: "0001_a", problem: Changed }))), Str.inspect(r3)) and $all
	echo!("# migrate! of a file of another dialect: refused\n")
	r4 = m3.migrate!(files([pg_file]))
	$all = check!("dialect", r4.is_err(), Str.inspect(r4)) and $all
	echo!("# a SQLite rebuild: foreign keys off around its transaction, indexes and triggers saved and made again, the key check\n")
	m5 = lite!(fresh) ? |_| Exit(2)
	r5 = m5.migrate!(files([lite_file, lite_rebuild]))
	$all = check!("rebuild", r5 == Ok({ ran: ["0001_a", "0002_b"], adopted: [], ahead: [] }), Str.inspect(r5)) and $all
	echo!("# a SQLite rebuild that breaks a key: ROLLBACK, then foreign keys on again\n")
	m6 = lite!(broken_key) ? |_| Exit(2)
	r6 = m6.migrate!(files([lite_rebuild]))
	$all = check!("broken key", r6 == Err(Db(Migration({ name: "0002_b", problem: ForeignKeyCheck("tags") }))), Str.inspect(r6)) and $all
	echo!("# a SQLite rebuild on a connection whose foreign keys are still on: refused before it changes anything\n")
	m7 = lite!(keys_on) ? |_| Exit(2)
	r7 = m7.migrate!(files([lite_rebuild]))
	$all = check!("keys on", r7.is_err(), Str.inspect(r7)) and $all

	# Phase 15: flights, scripts, ping, NUL (03 R285 to R291).
	echo!("# run_all!: an atomic payload is one flight, with no BEGIN or COMMIT\n")
	pq : Sql.Conn(Lite)
	pq = Sql.connect!(piped(normal, Idle)) ? |_| Exit(2)
	f1 = pq.with_extra("tenant", Int(7)).run!(older_than(1).then(delete_tenant).atomic())
	$all = check!("atomic flight", f1 == Ok((expected_rows, { affected: 1 })), Str.inspect(f1)) and $all
	echo!("# run_all!: a sequence of reads (all) is one flight\n")
	f2 = pq.run!(Sql.all([older_than(1), older_than(2)]).map(|lists| lists.map(|l| l.len())))
	$all = check!("all of reads, one flight", f2 == Ok([2, 2]), Str.inspect(f2)) and $all
	echo!("# run_all!: ready_paged (the page and its count) is one flight\n")
	pg_paged = Sql.connect!(piped(paged, Idle)) ? |_| Exit(2)
	pq2 : Sql.Conn(Lite)
	pq2 = pg_paged
	f3 = pq2.run!(paged_people).map_ok(|page| (page.rows.len(), page.total))
	$all = check!("ready_paged, one flight", f3 == Ok((2, 2)), Str.inspect(f3)) and $all
	echo!("# run_all!: a then with a write runs step by step\n")
	f4 = pq.with_extra("tenant", Int(7)).run!(older_than(1).then(delete_tenant)).map_ok(|(rows, x)| (rows.len(), x.affected))
	$all = check!("mixed then, step by step", f4 == Ok((2, 1)), Str.inspect(f4)) and $all
	echo!("# run_all!: a single read is not a flight\n")
	f5 = pq.run!(older_than(1)).map_ok(|rows| rows.len())
	$all = check!("one read", f5 == Ok(2), Str.inspect(f5)) and $all
	echo!("# run_all!: the second step of an atomic flight fails: the step's own error\n")
	pf = Sql.connect!(piped(fail_second, Idle)) ? |_| Exit(2)
	pfl : Sql.Conn(Lite)
	pfl = pf
	f6 = pfl.with_extra("tenant", Int(7)).run!(older_than(1).then(delete_tenant).atomic())
	$all = check!("atomic flight failure", f6 == Err(Db(Server(ForeignKey({ constraint: "", info: said("787", "FOREIGN KEY constraint failed") })))), Str.inspect(f6)) and $all
	echo!("# run_all!: a split insert is one flight\n")
	pc = Sql.connect!(piped(counted, Idle)) ? |_| Exit(2)
	pcl : Sql.Conn(Lite)
	pcl = pc
	f7 = pcl.run!(add_notes([{ text: "a" }, { text: "b" }, { text: "c", tag: "x" }]))
	$all = check!("split insert, one flight", f7 == Ok([{ id: 2 }, { id: 2 }, { id: 1 }]), Str.inspect(f7)) and $all
	echo!("# Pinned.run_all!: atomic() inside a transaction is one flight: SAVEPOINT, the steps, RELEASE\n")
	f8 = pq.transaction!({}, |tx| tx.with_extra("tenant", Int(7)).run!(older_than(1).then(delete_tenant).atomic()).map_ok(|(rows, x)| (rows.len(), x.affected)))
	$all = check!("savepoint flight", f8 == Ok((2, 1)), Str.inspect(f8)) and $all
	echo!("# Pinned.run_all!: a failed step of the savepoint flight: ROLLBACK TO SAVEPOINT and RELEASE, and the body goes on\n")
	f9 = pfl.transaction!(
		{},
		|tx| {
			failed_write = tx.with_extra("tenant", Int(7)).run!(older_than(1).then(delete_tenant).atomic()).map_ok(|_| {})
			rows = tx.run!(older_than(1))?
			Ok((failed_write, rows.len()))
		},
	)
	$all = check!("savepoint flight failure", f9 == Ok((Err(Db(Server(ForeignKey({ constraint: "", info: said("787", "FOREIGN KEY constraint failed") })))), 2)), Str.inspect(f9)) and $all
	echo!("# Pinned.run_all!: two reads inside a transaction are one flight\n")
	f10 = pq.transaction!({}, |tx| tx.run!(Sql.all([older_than(1), older_than(2)])).map_ok(|lists| lists.map(|l| l.len())))
	$all = check!("reads in a transaction, one flight", f10 == Ok([2, 2]), Str.inspect(f10)) and $all
	echo!("# script!: a script is sent as it is, with no values\n")
	f11 = pq.run!(seed)
	$all = check!("script", f11 == Ok({}), Str.inspect(f11)) and $all
	f11b = pq.run!(seed_file("INSERT INTO tags VALUES ('c'); INSERT INTO tags VALUES ('d')"))
	$all = check!("script from a text", f11b == Ok({}), Str.inspect(f11b)) and $all
	echo!("# script!: a script inside atomic() goes on the BEGIN path; inside a transaction, through the pinned script!\n")
	f12 = pq.run!(seed.then(older_than(1)).atomic()).map_ok(|(_, rows)| rows.len())
	$all = check!("script in atomic", f12 == Ok(2), Str.inspect(f12)) and $all
	f13 = pq.transaction!({}, |tx| tx.run!(seed))
	$all = check!("script in a transaction", f13 == Ok({}), Str.inspect(f13)) and $all
	echo!("# a driver with no script!: Unsupported, nothing is sent\n")
	f14 = conn.run!(seed)
	$all = check!("no script!", f14 == Err(Db(Unsupported("this driver cannot run a script: its connection has no `script!`"))), Str.inspect(f14)) and $all
	echo!("# ping!: status! when the driver has it, SELECT 1 when not; in a transaction Busy(InTransaction)\n")
	f15 = pq.ping!()
	$all = check!("ping, status!", f15 == Ok({}), Str.inspect(f15)) and $all
	busy_ping = Sql.connect!(piped(normal, InTransaction)) ? |_| Exit(2)
	bpl : Sql.Conn(Lite)
	bpl = busy_ping
	f16 = bpl.ping!()
	$all = check!("ping, in a transaction", f16 == Err(Db(Busy(InTransaction))), Str.inspect(f16)) and $all
	f17 = conn.ping!()
	$all = check!("ping, SELECT 1", f17 == Ok({}), Str.inspect(f17)) and $all
	f18 = g.ping!()
	$all = check!("ping, SELECT 1 refused by the busy guard", f18 == Err(Db(Busy(InTransaction))), Str.inspect(f18)) and $all
	gl = lite!(|sql| if (sql == "SELECT 1") Err(Connection("the connection was closed")) else normal(sql)) ? |_| Exit(2)
	f19 = gl.ping!()
	$all = check!("ping, connection lost", f19 == Err(Db(Connection("the connection was closed"))), Str.inspect(f19)) and $all
	echo!("# a statement text with the byte 0: Unsupported, nothing is sent (03 R291)\n")
	f20 = conn.run!(with_nul)
	$all = check!("NUL in the text", f20 == Err(Db(Unsupported("the statement text contains the byte 0"))), Str.inspect(f20)) and $all

	# Phase 15: named statements (03 R303) and the preset session statements (03 R376).
	echo!("# preset: the driver's login already set the time zone, so connect! does not send SET TimeZone\n")
	nq : Sql.Conn(Pg)
	nq = Sql.connect!(named_driver(|sql| if (sql.starts_with("SELECT")) Ok(reply([[cell("name", Text("ann"))]])) else normal(sql))) ? |_| Exit(2)
	echo!("# prepare!: the statement's text is prepared once under its name; a second prepare! of the same text sends nothing\n")
	nq2 = nq.prepare!(pg_names(1)) ? |_| Exit(2)
	nq3 = nq2.prepare!(pg_names(2)) ? |_| Exit(2)
	echo!("# run! of a prepared text: by its name, only the values; another text as before\n")
	n1 = nq3.run!(pg_names(5)).map_ok(|rows| rows.len())
	$all = check!("named run", n1 == Ok(1), Str.inspect(n1)) and $all
	n2 = nq3.run!(pg_delete(4)).map_ok(|x| x.affected)
	$all = check!("unprepared run", n2 == Ok(1), Str.inspect(n2)) and $all
	echo!("# the Conn before prepare! has no names\n")
	n3 = nq.run!(pg_names(6)).map_ok(|rows| rows.len())
	$all = check!("no names before prepare", n3 == Ok(1), Str.inspect(n3)) and $all
	echo!("# a Tx of the prepared Conn runs it by its name too, on the pinned connection\n")
	n4 = nq3.transaction!({}, |tx| tx.run!(pg_names(7))).map_ok(|rows| rows.len())
	$all = check!("named run in a transaction", n4 == Ok(1), Str.inspect(n4)) and $all
	echo!("# a driver with no prepare!: the connection is unchanged\n")
	n5 = pq.prepare!(older_than(1)) ? |_| Exit(2)
	n6 = n5.run!(older_than(3)).map_ok(|rows| rows.len())
	$all = check!("no prepare!", n6 == Ok(2), Str.inspect(n6)) and $all

	echo!("# close! gives the connection back\n")
	conn.close!()

	if $all {
		echo!("all runner cases passed\n")
		Ok({})
	} else {
		Err(Exit(1))
	}
}

notes_new = notes.without(|{ id: _, ..r }| r)
