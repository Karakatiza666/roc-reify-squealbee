import sql.Ast
import sql.Sql
import sql.Sqlite

## The end-to-end reads of Phase 4 (05 §15: "end-to-end reads on SQLite
## through a real platform"), shared by the apps of basic-cli (`cli.roc`) and
## basic-webserver (`server.roc`): a schema, fixture rows, translated reads
## (filters, joins with an absent side, aggregates, windows, subqueries, a
## CTE, a set operation, every mapped column type), each decoded into its Roc
## type and compared with the value it must be, and the error paths of a real
## engine (a unique key, a foreign key, a step that fails inside `atomic`, a
## column that does not decode).
##
## The schema is created from its definitions (`Sql.create`) and the fixture
## rows are written with hand-built statements (`Sql.from_ast`), so the reads
## do not rest on the write builders.
##
## The writes of Phase 5 (05 §15) run after the reads, on two tables of their
## own: `insert` and `insert_many` of rows the program has only when it runs
## (absent fields, so on SQLite a statement per run of a row shape), `update`
## with a patch, an upsert, `on_conflict_ignore`, `delete`, RETURNING in input
## order, and inserts at SQLite's 32,766 placeholders: one statement at the
## limit, two statements in one transaction above it, and a failure in the
## second of them that leaves nothing written (12 F-5.5).
##
## Then the package's column types written from captured values (12 F-5.9,
## `Code.Binds`): `insert_many` of rows with a `Sql.Date`, `Sql.Time`,
## `Sql.Timestamp`, `Sql.Uuid` and a nullable date, read back and decoded; a
## filter on a captured date; an update that sets a captured UUID; and
## `Sql.JsonOf` documents. The documents' table is a plain `TEXT` column made
## with `Sql.from_ast`, because the package's DDL of a JSON column needs JSON1
## (its CHECK calls `json_valid`), which SQLite 3.37.2 lacks: binding and
## decoding a document need no JSON function.
Club :: [].{

	## SQLite 3.37 without JSON1: the floor (03 U1, P1).
	Lite : Sqlite.Db({})

	Team : { id : I64, name : Str, founded : Sql.Date }

	Level : [Junior, Senior]

	Person : {
		id : I64,
		name : Str,
		team ?: I64,
		salary : I64,
		level : Club.Level,
		rating : F64,
		active : Bool,
		joined : Sql.Timestamp,
		starts : Sql.Time,
		uid : Sql.Uuid,
		avatar ?: List(U8),
		age : U8,
		floor : I16,
		badge : U32,
	}

	NewPerson : {
		name : Str,
		team ?: I64,
		salary : I64,
		level : Club.Level,
		rating : F64,
		active : Bool,
		joined : Sql.Timestamp,
		starts : Sql.Time,
		uid : Sql.Uuid,
		avatar ?: List(U8),
		age : U8,
		floor : I16,
		badge : U32,
	}

	Post : { id : I64, author : I64, title : Str, likes : I32, published ?: Sql.Date }

	Score : { id : I64, name : Str, points : I64, note ?: Str }

	NewScore : { name : Str, points ?: I64, note ?: Str }

	Pair : { a : I64, b : I64 }

	Stamp : { id : I64, day : Sql.Date, clock : Sql.Time, at : Sql.Timestamp, key : Sql.Uuid, seen : Try(Sql.Date, [Null]) }

	NewStamp : { day : Sql.Date, clock : Sql.Time, at : Sql.Timestamp, key : Sql.Uuid, seen : Try(Sql.Date, [Null]) }

	Body : { title : Str, tags : List(Str), n : I64 }

	Doc : { id : I64, doc : Sql.JsonOf(Club.Body) }

	NewDoc : { doc : Sql.JsonOf(Club.Body) }

	## One check: its name, and the problem when its result is not the
	## expected value.
	Outcome : { name : Str, problem : Try({}, Str) }

	## Creates the schema, writes the fixture rows, runs every read and error
	## path, and reports each one with `report!`. The result is the number of
	## checks that failed.
	run_all! : Sql.Conn(Club.Lite), (Club.Outcome => {}) => Try(U64, [Db(Sql.Error)])
	run_all! = |conn, report!| {
		_ = conn.run!(Sql.create(schema))?
		_ = conn.run!(fixtures)?
		var $failed = 0
		outcomes = [
			same("version", conn.run!(version), |rows| rows.len() == 1),
			equal("everyone, every column type", conn.run!(everyone({})), Ok(people_rows)),
			equal("filter, order, limit, captured value", conn.run!(paid(3500)), Ok(paid_rows(3500))),
			equal("left join, the absent side as Err(Null)", conn.run!(with_team({})), Ok(with_team_rows)),
			equal("left join, whole rows in nested pairs", conn.run!(pairs({})), Ok(pair_rows)),
			equal("three tables", conn.run!(post_teams({})), Ok(post_team_rows)),
			equal("group, COUNT, SUM, MAX, AVG", conn.run!(by_team({})), Ok(by_team_rows)),
			equal("totals", conn.run!(totals({})), Ok([{ n: 5, total: 22000, top: Ok(7000) }])),
			equal("window: rank and lag", conn.run!(ranked({})), Ok(ranked_rows)),
			equal("EXISTS subquery", conn.run!(posters(-10)), Ok([{ name: "ann" }, { name: "cy" }])),
			equal("scalar subquery", conn.run!(post_counts({})), Ok([{ id: 1, posts: 2 }, { id: 2, posts: 0 }, { id: 3, posts: 1 }, { id: 4, posts: 0 }, { id: 5, posts: 0 }])),
			equal("where_in", conn.run!(in_teams(1)), Ok([{ name: "cy" }, { name: "Éve ✓" }])),
			equal("CTE", conn.run!(big_teams(5000)), Ok([{ name: "Ravens", total: 8000 }, { name: "Owls", total: 10000 }])),
			equal("union_all, order, limit", conn.run!(labels({})), Ok(label_rows)),
			equal("dates and optional dates", conn.run!(teams_and_posts({})), Ok((team_rows, post_rows))),
			equal("then: two reads, one request", conn.run!(paid(6000).then(totals({}))), Ok((paid_rows(6000), [{ n: 5, total: 22000, top: Ok(7000) }]))),
			equal("unique key", conn.run!(insert_people([dup_ann])).map_err(db_brief), Err("Server(Unique({ constraint: \"people.name\" }))")),
			equal("foreign key", conn.run!(insert_posts([{ id: 9, author: 99, title: "x", likes: 0 }])).map_err(db_brief), Err("Server(ForeignKey)")),
			equal("atomic: a failed step rolls back the others", conn.run!(insert_posts([{ id: 10, author: 1, title: "kept?", likes: 1 }]).then(insert_posts([{ id: 11, author: 99, title: "x", likes: 0 }])).atomic()).map_err(db_brief), Err("Server(ForeignKey)")),
			equal("atomic: nothing was written", conn.run!(post_count), Ok([{ n: 3 }])),
			equal("atomic: both steps written", conn.run!(insert_posts([{ id: 12, author: 2, title: "two", likes: 2 }]).then(insert_posts([{ id: 13, author: 2, title: "three", likes: 3 }])).atomic().map(|(a, b)| a.affected + b.affected)), Ok(2)),
			equal("a column that does not decode", conn.run!(insert_note.then(notes({}))).map_ok(|(_, rows)| rows), Err(Db(Decode({ column: "day", expected: "a valid value", found: "the text \"31/12/1999\"" })))),
			# Writes (Phase 5).
			equal("insert, RETURNING the identity", conn.run!(add_score({ name: "ann", note: "first" })), Ok([{ id: 1, name: "ann", points: 0 }])),
			equal("insert_many of three row shapes, RETURNING in input order", conn.run!(add_scores(new_scores)), Ok(added_scores)),
			equal("insert_many of no rows", conn.run!(add_scores([])), Ok([])),
			equal("update with a captured value", conn.run!(raise("bob", 10)), Ok([{ name: "bob", points: 10 }])),
			equal("upsert: excluded as new", conn.run!(merge([{ name: "cy", points: 7 }, { name: "eve" }])), Ok([{ name: "cy", points: 12 }, { name: "eve", points: 0 }])),
			equal("upsert: on_conflict_ignore", conn.run!(add_if_new([{ name: "ann", points: 99 }, { name: "fay", points: 1 }])), Ok([{ name: "fay" }])),
			equal("delete, RETURNING", conn.run!(drop_below(1)), Ok([{ name: "ann" }, { name: "dee" }, { name: "eve" }])),
			equal("the table after the writes", conn.run!(scores_now({})), Ok([{ name: "bob", points: 10, note: Err(Null) }, { name: "cy", points: 12, note: Ok("third") }, { name: "fay", points: 1, note: Err(Null) }])),
			equal("16,383 pairs: 32,766 placeholders in one statement", conn.run!(add_pairs(pairs_from(1, 16383)).then(pair_count)).map_ok(|(w, n)| (w.affected, n)), Ok((16383, [{ n: 16383 }]))),
			equal("16,384 pairs: two statements, one transaction", conn.run!(add_pairs(pairs_from(100001, 16384)).then(pair_count)).map_ok(|(w, n)| (w.affected, n)), Ok((16384, [{ n: 32767 }]))),
			equal("a failure in the second statement writes nothing", conn.run!(add_pairs(pairs_from(200001, 16383).append({ a: 200001, b: 0 }))).map_err(db_brief), Err("Server(Unique({ constraint: \"pairs.a\" }))")),
			equal("nothing of the failed insert was written", conn.run!(pair_count), Ok([{ n: 32767 }])),
			# Captured values of the package's column types (12 F-5.9).
			equal("insert_many of captured dates, times, timestamps, UUIDs", conn.run!(add_stamps(new_stamps).then(all_stamps({}))).map_ok(|(w, rows)| (w.affected, rows)), Ok((3, stamp_rows))),
			equal("filter on a captured date", conn.run!(stamps_after(date(2000, 1, 1))), Ok([{ id: 1 }])),
			equal("filter on a captured timestamp and UUID", conn.run!(stamp_at(at("1969-12-31T23:59:59Z"), uuid("00000000-0000-4000-8000-000000000003"))), Ok([{ id: 3 }])),
			equal("update setting a captured UUID", conn.run!(rekey(2, new_key).then(all_stamps({}))).map_ok(|(w, rows)| (w.affected, rows)), Ok((1, stamp_rows.map(|t| if (t.id == 2) { ..t, key: new_key } else t)))),
			equal("captured JSON documents, written and read back", conn.run!(make_docs.then(add_docs(doc_bodies)).then(all_docs({}))).map_ok(|(_, rows)| rows.map(|d| (d.id, d.doc.value()))), Ok([(1, doc_bodies_values.get(0) ?? empty_body), (2, doc_bodies_values.get(1) ?? empty_body)])),
		]
		for o in outcomes {
			match o.problem {
				Ok(_) => {}
				Err(_) => {
					$failed = $failed + 1
				}
			}
			report!(o)
		}
		Ok($failed)
	}
}

equal : Str, a, a -> Club.Outcome where [a.is_eq : a, a -> Bool]
equal = |name, got, want| { name, problem: if (got == want) Ok({}) else Err("got ${Str.inspect(got)}, want ${Str.inspect(want)}") }

same : Str, Try(a, [Db(Sql.Error)]), (a -> Bool) -> Club.Outcome
same = |name, got, test| {
	name,
	problem: match got {
		Ok(val) if test(val) => Ok({})
		_ => Err("got ${Str.inspect(got)}")
	},
}

# ---------------------------------------------------------------------------
# The schema.

teams : Sql.Table(Club.Lite, Club.Team)
teams = Sql.table("teams")

people : Sql.Table(Club.Lite, Club.Person)
people = Sql.table("people")

posts : Sql.Table(Club.Lite, Club.Post)
posts = Sql.table("posts")

Note : { id : I64, day : Sql.Date }

notes_table : Sql.Table(Club.Lite, Note)
notes_table = Sql.table("notes")

## Listed with `posts` first: `Sql.create` writes each table after the tables
## it references (03 R12).
schema : List(Sql.Defined(Club.Lite))
schema = [
	posts.define().identity(|p| p.id).references(|p| p.author, people, |u| u.id, Cascade).done(),
	people.define().identity(|p| p.id).unique(|p| p.name).references(|p| p.?team, teams, |t| t.id, SetNull).done(),
	teams.define().identity(|t| t.id).done(),
	notes_table.define().primary_key(|n| n.id).done(),
	scores.define().identity(|x| x.id).unique(|x| x.name).default(|x| x.points, 0).insert_type(score_new).done(),
	pairs_table.define().primary_key(|p| p.a).done(),
	stamps.define().identity(|x| x.id).unique(|x| x.key).insert_type(stamp_new).done(),
]

# ---------------------------------------------------------------------------
# The fixture rows, and their writes.

## The fixtures' values are constants, so a bad one stops the build here.
date : I64, I64, I64 -> Sql.Date
date = |y, m, d| match Sql.Date.from_ymd(y, m, d) {
	Ok(x) => x
	Err(_) => crash "a fixture date does not exist"
}

at : Str -> Sql.Timestamp
at = |text| match Sql.Timestamp.from_str(text) {
	Ok(x) => x
	Err(_) => crash "a fixture timestamp does not parse: ${text}"
}

clock : Str -> Sql.Time
clock = |text| match Sql.Time.from_str(text) {
	Ok(x) => x
	Err(_) => crash "a fixture time does not parse: ${text}"
}

uuid : Str -> Sql.Uuid
uuid = |text| match Sql.Uuid.from_str(text) {
	Ok(x) => x
	Err(_) => crash "a fixture UUID does not parse: ${text}"
}

team_rows : List(Club.Team)
team_rows = [
	{ id: 1, name: "Ravens", founded: date(1999, 3, 1) },
	{ id: 2, name: "Owls", founded: date(2010, 11, 20) },
	{ id: 3, name: "Empty", founded: date(2020, 2, 29) },
]

people_rows : List(Club.Person)
people_rows = [
	{ id: 1, name: "ann", team: 1, salary: 5000, level: Senior, rating: 4.5, active: Bool.True, joined: at("2020-01-02T03:04:05.000006Z"), starts: clock("09:00:00"), uid: uuid("0f6c1b4e-2d3a-4b5c-8d9e-0a1b2c3d4e5f"), avatar: [1, 2, 255], age: 30, floor: -3, badge: 4000000000 },
	{ id: 2, name: "bob", team: 1, salary: 3000, level: Junior, rating: 3.25, active: Bool.True, joined: at("2021-06-30T23:59:59.999999Z"), starts: clock("17:30:15.25"), uid: uuid("11111111-2222-4333-8444-555555555555"), age: 25, floor: 2, badge: 7 },
	{ id: 3, name: "cy", team: 2, salary: 7000, level: Senior, rating: 2.0, active: Bool.False, joined: at("1969-12-31T23:59:59Z"), starts: clock("00:00:00"), uid: uuid("aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"), avatar: [], age: 255, floor: -32768, badge: 0 },
	{ id: 4, name: "dee", salary: 4000, level: Junior, rating: 5.0, active: Bool.True, joined: at("2000-02-29T12:00:00Z"), starts: clock("23:59:59.999999"), uid: uuid("12345678-90ab-4def-8123-456789abcdef"), age: 0, floor: 32767, badge: 4294967295 },
	{ id: 5, name: "Éve ✓", team: 2, salary: 3000, level: Junior, rating: 1.5, active: Bool.True, joined: at("2024-02-29T00:00:00Z"), starts: clock("06:15:00"), uid: uuid("fedcba98-7654-4321-8fed-cba987654321"), age: 41, floor: 0, badge: 123456 },
]

post_rows : List(Club.Post)
post_rows = [
	{ id: 1, author: 1, title: "Hello", likes: 10, published: date(2021, 5, 5) },
	{ id: 2, author: 1, title: "Again", likes: 0 },
	{ id: 3, author: 3, title: "Owl news", likes: -5, published: date(2022, 1, 1) },
]

## `ann` again under another id: her name is a unique key.
dup_ann : Club.Person
dup_ann = match people_rows.first() {
	Ok(p) => { ..p, id: 6 }
	Err(_) => crash "no fixture people"
}

v : Ast.Literal -> Ast.Cell
v = |lit| Value(Literal(lit))

maybe : Try(a, [MissingField]), (a -> Ast.Literal) -> Ast.Cell
maybe = |x, f| match x {
	Ok(y) => v(f(y))
	Err(_) => Default
}

int : I64 -> Ast.Literal
int = |n| Int(n.to_i128())

insert : Str, List(Str), List(List(Ast.Cell)) -> Sql.Prepared(Club.Lite, Sql.Written)
insert = |table, columns, rows| Sql.from_ast(Insert({ ctes: [], schema: "", table, alias: "t1", columns, rows: Values(rows), conflict: Err(None), returning: [] }), Sql.read_written)

insert_teams : List(Club.Team) -> Sql.Prepared(Club.Lite, Sql.Written)
insert_teams = |rows| insert("teams", ["id", "name", "founded"], rows.map(|t| [v(int(t.id)), v(Text(t.name)), v(Text(t.founded.to_str()))]))

level_name : Club.Level -> Str
level_name = |l| match l {
	Junior => "Junior"
	Senior => "Senior"
}

## Absent fields write no value: on SQLite, one statement per row shape (05 §3.7).
insert_people : List(Club.Person) -> Sql.Prepared(Club.Lite, Sql.Written)
insert_people = |rows| insert(
	"people",
	["id", "name", "team", "salary", "level", "rating", "active", "joined", "starts", "uid", "avatar", "age", "floor", "badge"],
	rows.map(|p| [v(int(p.id)), v(Text(p.name)), maybe(p.?team, int), v(int(p.salary)), v(Text(level_name(p.level))), v(Float(p.rating)), v(Bool(p.active)), v(Text(p.joined.to_str())), v(Text(p.starts.to_str())), v(Text(p.uid.to_str())), maybe(p.?avatar, |b| Bytes(b)), v(int(p.age.to_i64())), v(int(p.floor.to_i64())), v(int(p.badge.to_i64()))]),
)

insert_posts : List(Club.Post) -> Sql.Prepared(Club.Lite, Sql.Written)
insert_posts = |rows| insert("posts", ["id", "author", "title", "likes", "published"], rows.map(|p| [v(int(p.id)), v(int(p.author)), v(Text(p.title)), v(int(p.likes.to_i64())), maybe(p.?published, |d| Text(d.to_str()))]))

## A text in a date column, which `STRICT` allows: the read must refuse it.
insert_note : Sql.Prepared(Club.Lite, Sql.Written)
insert_note = insert("notes", ["id", "day"], [[v(Int(1)), v(Text("31/12/1999"))]])

fixtures : Sql.Prepared(Club.Lite, List(Sql.Written))
fixtures = Sql.all([insert_teams(team_rows), insert_people(people_rows), insert_posts(post_rows)]).atomic()

# ---------------------------------------------------------------------------
# The reads, and the rows they must give.

version : Sql.Prepared(Club.Lite, List(Str))
version = Sql.from_ast(Select({ ..Ast.select, outputs: [{ alias: "value", value: Call({ name: "sqlite_version", args: [], distinct: Bool.False }) }] }), Sql.read_rows)

everyone : {} -> Sql.Prepared(Club.Lite, List(Club.Person))
everyone = |{}| Sql.from(people).order_by(|p| p.id, Asc).ready()

paid : I64 -> Sql.Prepared(Club.Lite, List({ name : Str, salary : I64 }))
paid = |min| Sql.from(people).filter(|p| p.salary > min and p.active).select(|p| { name: p.name, salary: p.salary }).order_by(|r| r.salary, Desc).limit(3).ready()

paid_rows : I64 -> List({ name : Str, salary : I64 })
paid_rows = |min| people_rows.keep_if(|p| p.salary > min and p.active).sort_with(|a, b| if (a.salary > b.salary) Before else if (a.salary < b.salary) After else Same).take_first(3).map(|p| { name: p.name, salary: p.salary })

on_team : Club.Person, Club.Team -> Bool
on_team = |p, t| p.?team == Ok(t.id)

with_team : {} -> Sql.Prepared(Club.Lite, List({ id : I64, team : Try(Str, [Null]) }))
with_team = |{}| Sql.from(people).left_join(teams, on_team).select(|(p, t)| { id: p.id, team: t.map_ok(|x| x.name) }).order_by(|r| r.id, Asc).ready()

pair_rows : List((Club.Person, Try(Club.Team, [Null])))
pair_rows = people_rows.map(
	|p| match team_rows.keep_if(|t| on_team(p, t)) {
		[t, ..] => (p, Ok(t))
		[] => (p, Err(Null))
	},
)

with_team_rows : List({ id : I64, team : Try(Str, [Null]) })
with_team_rows = pair_rows.map(|(p, t)| { id: p.id, team: t.map_ok(|x| x.name) })

pairs : {} -> Sql.Prepared(Club.Lite, List((Club.Person, Try(Club.Team, [Null]))))
pairs = |{}| Sql.from(people).left_join(teams, on_team).order_by(|(p, _)| p.id, Asc).ready()

post_teams : {} -> Sql.Prepared(Club.Lite, List({ title : Str, author : Str, team : Str }))
post_teams = |{}| Sql.from(posts).join(people, |x, p| x.author == p.id).join(teams, |(_, p), t| on_team(p, t)).select(|((x, p), t)| { title: x.title, author: p.name, team: t.name }).order_by(|r| r.title, Asc).ready()

post_team_rows : List({ title : Str, author : Str, team : Str })
post_team_rows = [{ title: "Again", author: "ann", team: "Ravens" }, { title: "Hello", author: "ann", team: "Ravens" }, { title: "Owl news", author: "cy", team: "Owls" }]

team0 : Club.Person -> I64
team0 = |p| p.?team ?? 0

by_team : {} -> Sql.Prepared(Club.Lite, List({ team : I64, n : U64, total : I64, best : Try(F64, [Null]), mean : Try(F64, [Null]) }))
by_team = |{}| Sql.from(people).group_by(team0).aggregate(|k, rows| { team: k, n: rows.len(), total: rows.map(|r| r.salary).sum(), best: Sql.max_of(rows.map(|r| r.rating)), mean: Sql.avg_of(rows.map(|r| r.salary)) }).order_by(|r| r.team, Asc).ready()

by_team_rows : List({ team : I64, n : U64, total : I64, best : Try(F64, [Null]), mean : Try(F64, [Null]) })
by_team_rows = [
	{ team: 0, n: 1, total: 4000, best: Ok(5.0), mean: Ok(4000.0) },
	{ team: 1, n: 2, total: 8000, best: Ok(4.5), mean: Ok(4000.0) },
	{ team: 2, n: 2, total: 10000, best: Ok(2.0), mean: Ok(5000.0) },
]

totals : {} -> Sql.Prepared(Club.Lite, List({ n : U64, total : I64, top : Try(I64, [Null]) }))
totals = |{}| Sql.from(people).totals(|rows| { n: rows.len(), total: rows.map(|r| r.salary).sum(), top: Sql.max_of(rows.map(|r| r.salary)) }).ready()

ranked : {} -> Sql.Prepared(Club.Lite, List({ id : I64, rank : I64, prev : Try(I64, [Null]) }))
ranked = |{}| Sql.from(people).select_w(
	|w, _s, p| {
		o = Sql.over(w).partition(p.?team ?? 0).order_desc(p.salary).order_asc(p.id)
		{ id: p.id, rank: Sql.rank(w, o), prev: Sql.lag(w, o, p.salary) }
	},
).order_by(|r| r.id, Asc).ready()

ranked_rows : List({ id : I64, rank : I64, prev : Try(I64, [Null]) })
ranked_rows = [
	{ id: 1, rank: 1, prev: Err(Null) },
	{ id: 2, rank: 2, prev: Ok(5000) },
	{ id: 3, rank: 1, prev: Err(Null) },
	{ id: 4, rank: 1, prev: Err(Null) },
	{ id: 5, rank: 2, prev: Ok(7000) },
]

posters : I32 -> Sql.Prepared(Club.Lite, List({ name : Str }))
posters = |min| Sql.from(people).filter_with(|s, p| posts.rows(s).any(|x| x.author == p.id and x.likes > min)).order_by(|p| p.id, Asc).select(|p| { name: p.name }).ready()

post_counts : {} -> Sql.Prepared(Club.Lite, List({ id : I64, posts : U64 }))
post_counts = |{}| Sql.from(people).select_with(|s, p| { id: p.id, posts: posts.rows(s).keep_if(|x| x.author == p.id).len() }).order_by(|r| r.id, Asc).ready()

in_teams : I64 -> Sql.Prepared(Club.Lite, List({ name : Str }))
in_teams = |min| Sql.from(people).where_in(team0, Sql.from(teams).filter(|t| t.id > min).select(|t| t.id)).order_by(|p| p.id, Asc).select(|p| { name: p.name }).ready()

TeamTotal : { team : I64, total : I64 }

team_totals : Sql.Table(Club.Lite, TeamTotal)
team_totals = Sql.table("team_totals")

big_teams : I64 -> Sql.Prepared(Club.Lite, List({ name : Str, total : I64 }))
big_teams = |min| Sql.with_cte(team_totals, Sql.from(people).group_by(team0).aggregate(|k, rows| { team: k, total: rows.map(|r| r.salary).sum() }))
	.then_from(team_totals)
	.join(teams, |b, t| t.id == b.team)
	.filter(|(b, _)| b.total > min)
	.order_by(|(_, t)| t.id, Asc)
	.select(|(b, t)| { name: t.name, total: b.total })
	.ready()

labels : {} -> Sql.Prepared(Club.Lite, List({ label : Str, n : I64 }))
labels = |{}| Sql.from(people).select(|p| { label: p.name, n: p.id }).union_all(Sql.from(teams).select(|t| { label: t.name, n: t.id + 100 })).order_by(|r| r.n, Desc).limit(4).ready()

label_rows : List({ label : Str, n : I64 })
label_rows = [{ label: "Empty", n: 103 }, { label: "Owls", n: 102 }, { label: "Ravens", n: 101 }, { label: "Éve ✓", n: 5 }]

teams_and_posts : {} -> Sql.Prepared(Club.Lite, (List(Club.Team), List(Club.Post)))
teams_and_posts = |{}| Sql.from(teams).order_by(|t| t.id, Asc).ready().then(Sql.from(posts).order_by(|p| p.id, Asc).ready())

post_count : Sql.Prepared(Club.Lite, List({ n : U64 }))
post_count = Sql.from(posts).totals(|rows| { n: rows.len() }).ready()

notes : {} -> Sql.Prepared(Club.Lite, List(Note))
notes = |{}| Sql.from(notes_table).ready()

# ---------------------------------------------------------------------------
# The writes of Phase 5, with the rows they must give.

scores : Sql.Table(Club.Lite, Club.Score)
scores = Sql.table("scores")

score_new : Sql.Into(Club.Lite, Club.Score, Club.NewScore)
score_new = scores.into()

pairs_table : Sql.Table(Club.Lite, Club.Pair)
pairs_table = Sql.table("pairs")

add_score : Club.NewScore -> Sql.Prepared(Club.Lite, List({ id : I64, name : Str, points : I64 }))
add_score = |n| score_new.insert(n).returning(|x| { id: x.id, name: x.name, points: x.points }).ready()

add_scores : List(Club.NewScore) -> Sql.Prepared(Club.Lite, List({ id : I64, name : Str, points : I64 }))
add_scores = |ns| score_new.insert_many(ns).returning(|x| { id: x.id, name: x.name, points: x.points }).ready()

## Three shapes, the first and last the same: three statements on SQLite.
new_scores : List(Club.NewScore)
new_scores = [{ name: "bob" }, { name: "cy", points: 5, note: "third" }, { name: "dee" }]

added_scores : List({ id : I64, name : Str, points : I64 })
added_scores = [{ id: 2, name: "bob", points: 0 }, { id: 3, name: "cy", points: 5 }, { id: 4, name: "dee", points: 0 }]

raise : Str, I64 -> Sql.Prepared(Club.Lite, List({ name : Str, points : I64 }))
raise = |who, by| Sql.update(scores, |x| x.name == who, |x| { ..x, points: x.points + by }).returning(|x| { name: x.name, points: x.points }).ready()

merge : List(Club.NewScore) -> Sql.Prepared(Club.Lite, List({ name : Str, points : I64 }))
merge = |ns| score_new.insert_many(ns).on_conflict(|x| x.name, |old, new| { ..old, points: old.points + new.points }).returning(|x| { name: x.name, points: x.points }).ready()

add_if_new : List(Club.NewScore) -> Sql.Prepared(Club.Lite, List({ name : Str }))
add_if_new = |ns| score_new.insert_many(ns).on_conflict_ignore(|x| x.name).returning(|x| { name: x.name }).ready()

drop_below : I64 -> Sql.Prepared(Club.Lite, List({ name : Str }))
drop_below = |min| Sql.delete(scores, |x| x.points < min).returning(|x| { name: x.name }).ready()

scores_now : {} -> Sql.Prepared(Club.Lite, List({ name : Str, points : I64, note : Try(Str, [Null]) }))
scores_now = |{}| Sql.from(scores).order_by(|x| x.name, Asc).select(|x| { name: x.name, points: x.points, note: Sql.null(x.?note) }).ready()

add_pairs : List(Club.Pair) -> Sql.Prepared(Club.Lite, Sql.Written)
add_pairs = |ps| Sql.insert_many(pairs_table, ps).ready()

pairs_from : I64, U64 -> List(Club.Pair)
pairs_from = |first, n| Iter.fold(U64.to(1, n), List.with_capacity(n), |acc, k| acc.append({ a: first + k.to_i64_wrap() - 1, b: k.to_i64_wrap() }))

pair_count : Sql.Prepared(Club.Lite, List({ n : U64 }))
pair_count = Sql.from(pairs_table).totals(|rows| { n: rows.len() }).ready()

# ---------------------------------------------------------------------------
# Captured values of the package's column types (12 F-5.9).

stamps : Sql.Table(Club.Lite, Club.Stamp)
stamps = Sql.table("stamps")

stamp_new : Sql.Into(Club.Lite, Club.Stamp, Club.NewStamp)
stamp_new = stamps.into()

new_stamps : List(Club.NewStamp)
new_stamps = [
	{ day: date(2024, 2, 29), clock: clock("12:34:56.5"), at: at("2024-02-29T23:59:59.999999Z"), key: uuid("0e1a2b3c-4d5e-4f70-8192-a3b4c5d6e7f8"), seen: Err(Null) },
	{ day: date(1999, 12, 31), clock: clock("00:00:00"), at: at("2038-01-19T03:14:08Z"), key: uuid("ffffffff-ffff-4fff-bfff-ffffffffffff"), seen: Ok(date(2024, 2, 29)) },
	{ day: date(1, 1, 1), clock: clock("23:59:59.999999"), at: at("1969-12-31T23:59:59Z"), key: uuid("00000000-0000-4000-8000-000000000003"), seen: Ok(date(1, 1, 1)) },
]

stamp_rows : List(Club.Stamp)
stamp_rows = new_stamps.map_with_index(|n, i| { id: i.to_i64_wrap() + 1, day: n.day, clock: n.clock, at: n.at, key: n.key, seen: n.seen })

new_key : Sql.Uuid
new_key = uuid("12345678-9abc-4def-8123-456789abcdef")

add_stamps : List(Club.NewStamp) -> Sql.Prepared(Club.Lite, Sql.Written)
add_stamps = |ns| stamp_new.insert_many(ns).ready()

all_stamps : {} -> Sql.Prepared(Club.Lite, List(Club.Stamp))
all_stamps = |{}| Sql.from(stamps).order_by(|t| t.id, Asc).ready()

stamps_after : Sql.Date -> Sql.Prepared(Club.Lite, List({ id : I64 }))
stamps_after = |since| Sql.from(stamps).filter(|t| t.day > since).select(|t| { id: t.id }).ready()

stamp_at : Sql.Timestamp, Sql.Uuid -> Sql.Prepared(Club.Lite, List({ id : I64 }))
stamp_at = |when, key| Sql.from(stamps).filter(|t| t.at == when and t.key == key).select(|t| { id: t.id }).ready()

rekey : I64, Sql.Uuid -> Sql.Prepared(Club.Lite, Sql.Written)
rekey = |id, key| Sql.update(stamps, |t| t.id == id, |t| { ..t, key }).ready()

docs : Sql.Table(Club.Lite, Club.Doc)
docs = Sql.table("docs")

doc_new : Sql.Into(Club.Lite, Club.Doc, Club.NewDoc)
doc_new = docs.into()

## A `TEXT` column, not the package's JSON column (see `Club`).
make_docs : Sql.Prepared(Club.Lite, {})
make_docs = Sql.from_ast(
	Ddl(CreateTable({ schema: "", name: "docs", if_absent: Bool.False, columns: [{ name: "id", ty: BigInt, nullable: Bool.False, default: Err(None), generated: Identity, checks: [], keyed: Bool.True }, { name: "doc", ty: Text, nullable: Bool.False, default: Err(None), generated: No, checks: [], keyed: Bool.False }], constraints: [PrimaryKey(["id"])] })),
	|_| Ok({}),
)

empty_body : Club.Body
empty_body = { title: "", tags: [], n: 0 }

doc_bodies_values : List(Club.Body)
doc_bodies_values = [{ title: "Zoë \"q\" ✓", tags: ["a", "b\\c"], n: -7 }, { title: "", tags: [], n: 9007199254740993 }]

doc_bodies : List(Club.NewDoc)
doc_bodies = doc_bodies_values.map(|b| { doc: Sql.JsonOf.of(b) })

add_docs : List(Club.NewDoc) -> Sql.Prepared(Club.Lite, Sql.Written)
add_docs = |ns| doc_new.insert_many(ns).ready()

all_docs : {} -> Sql.Prepared(Club.Lite, List(Club.Doc))
all_docs = |{}| Sql.from(docs).order_by(|d| d.id, Asc).ready()

## An error as 0.0.1's `Str.inspect` wrote it: a server error's class and key
## without the rest of what the server said, which differs by engine.
## `brief` of the error of `conn.run!`, without its tag.
db_brief : [Db(Sql.Error)] -> Str
db_brief = |Db(e)| brief(e)

brief : Sql.Error -> Str
brief = |e| match e {
	Server(Unique({ constraint, .. })) => "Server(Unique({ constraint: ${Str.inspect(constraint)} }))"
	Server(ForeignKey(_)) => "Server(ForeignKey)"
	Server(Check(_)) => "Server(Check)"
	Server(NotNull(_)) => "Server(NotNull)"
	Server(Serialization(_)) => "Server(Serialization)"
	Server(Deadlock(_)) => "Server(Deadlock)"
	Server(Busy(_)) => "Server(Busy)"
	Server(BusySnapshot(_)) => "Server(BusySnapshot)"
	Server(LockNotAvailable(_)) => "Server(LockNotAvailable)"
	Server(Other(i)) => "Server(Other({ code: ${Str.inspect(i.code)}, message: ${Str.inspect(i.message)} }))"
	_ => Str.inspect(e)
}
