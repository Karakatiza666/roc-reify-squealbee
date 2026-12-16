# The write cases of Phase 5 (05 §15: "differential tests for writes"). One JSON
# line per case and target, read by tests/writes.py, which creates the schema's
# tables (the package's own DDL) on PostgreSQL 15, SQLite 3.37.2 without JSON1,
# the system SQLite and DuckDB 2.0.1 (12.2), writes the seed rows, runs the case's writes with the
# parameters `run!` would bind, and compares
#   - the rows its last write returns (`RETURNING`), and
#   - the table afterwards, read by a translated query,
# with what the same Roc lambdas give when they run as plain Roc on the seed
# rows (05 §13.1): an update is `rows.map(|r| if test(r) patch(r) else r)`, a
# delete `rows.drop_if(test)`, an upsert the patch where the key is taken and
# the proposed row elsewhere. Each lambda that plain Roc can run is a named
# function, used both in the statement and in the expected rows.
#
# Its output is also the golden file tests/expected/writes.jsonl, so each
# dialect's write SQL is pinned there; the expects below hold the golden text
# of each write shape.
# Run: roc tests/writes/main.roc
app [] { sql: "../../src/internal.roc" }

import sql.Ast
import sql.Dialect
import sql.Sql
import sql.Postgres
import sql.Sqlite
import sql.Duckdb
import sql.Mysql
import sql.Mssql
import SecondCases

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Duck : Duckdb.Db({})

My : Mysql.Db({})

Ms : Mssql.Db({})

## The two dialects with a limit of 7 placeholders a statement, so that the
## splitting of 05 §11 shows on small rows: 3 rows of 2 values fit, 4 do not.
## SQLite's own limit, 32,766, is tested end to end (tests/e2e/).
TinyPg :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| tiny_pg_config
}

tiny_pg_config : Sql.Config
tiny_pg_config = Sql.config({ ..Postgres.spec, adapter: { ..Postgres.spec.adapter, max_params: 7 } }, [])

TinyLite :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| tiny_lite_config
}

tiny_lite_config : Sql.Config
tiny_lite_config = Sql.config({ ..Sqlite.spec, adapter: { ..Sqlite.spec.adapter, max_params: 7 } }, [])

TinyDuck :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| tiny_duck_config
}

tiny_duck_config : Sql.Config
tiny_duck_config = Sql.config({ ..Duckdb.spec, adapter: { ..Duckdb.spec.adapter, max_params: 7 } }, [])

TinyMy :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| tiny_my_config
}

tiny_my_config : Sql.Config
tiny_my_config = Sql.config({ ..Mysql.spec, adapter: { ..Mysql.spec.adapter, max_params: 7 } }, [])

TinyMs :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| tiny_ms_config
}

tiny_ms_config : Sql.Config
tiny_ms_config = Sql.config({ ..Mssql.spec, adapter: { ..Mssql.spec.adapter, max_params: 7 } }, [])

TMs : Sql.Db(TinyMs, Mssql.Caps({}))

## SQLite with JSON1, for a `Sql.JsonOf` column (its CHECK calls `json_valid`).
LiteJson : Sql.Db(Sqlite.Json1, Sqlite.Caps({ json1 : {} }))

TPg : Sql.Db(TinyPg, Postgres.Caps({}))

TLite : Sql.Db(TinyLite, Sqlite.Caps({}))

TDuck : Sql.Db(TinyDuck, Duckdb.Caps({}))

TMy : Sql.Db(TinyMy, Mysql.Caps({}))

# ---------------------------------------------------------------------------
# The schema: generic over the database, defined by the package (its DDL makes
# the tables), so the identity and the defaults are the package's.

Kind : [Admin, Member]

Member : { id : I64, name : Str, team ?: I64, score : I64, kind : Kind, lead : Try(I64, [Null]) }

NewMember : { id ?: I64, name : Str, team ?: I64, score ?: I64, kind : Kind, lead : Try(I64, [Null]) }

Team : { id : I64, title : Str, bonus : I64 }

Pair : { a : I64, b : I64 }

members : {} -> Sql.Table(db, Member)
members = |{}| Sql.table("members")

member_new : {} -> Sql.Into(db, Member, NewMember)
member_new = |{}| members({}).into()

teams : {} -> Sql.Table(db, Team)
teams = |{}| Sql.table("teams")

pairs : {} -> Sql.Table(db, Pair)
pairs = |{}| Sql.table("pairs")

member_def = |{}| members({}).define().identity(|m| m.id).unique(|m| m.name).default(|m| m.score, 0).insert_type(member_new({})).done()

team_def = |{}| teams({}).define().primary_key(|t| t.id).done()

pair_def = |{}| pairs({}).define().primary_key(|p| p.a).done()

pg_schema : List(Sql.Defined(Pg))
pg_schema = [member_def({}), team_def({}), pair_def({})]

lite_schema : List(Sql.Defined(Lite))
lite_schema = [member_def({}), team_def({}), pair_def({})]

duck_schema : List(Sql.Defined(Duck))
duck_schema = [member_def({}), team_def({}), pair_def({})]

## The tables of the package's column types (12 F-5.9): a row of a date, a
## time, a timestamp, a UUID and a nullable date, written from captured
## values (`Code.Binds`); and a JSON document, which SQLite stores only with
## JSON1 (`sqlite+json1`; on SQLite 3.37.2 without it the setup must fail).
Stamp : { id : I64, day : Sql.Date, clock : Sql.Time, at : Sql.Timestamp, key : Sql.Uuid, seen : Try(Sql.Date, [Null]) }

NewStamp : { day : Sql.Date, clock : Sql.Time, at : Sql.Timestamp, key : Sql.Uuid, seen : Try(Sql.Date, [Null]) }

Body : { a : I64, tags : List(Str) }

Doc : { id : I64, doc : Sql.JsonOf(Body) }

stamps : {} -> Sql.Table(db, Stamp)
stamps = |{}| Sql.table("stamps")

stamp_new = |{}| stamps({}).without(|{ id: _, ..r }| r)

docs : {} -> Sql.Table(db, Doc)
docs = |{}| Sql.table("docs")

doc_new = |{}| docs({}).without(|{ id: _, ..r }| r)

stamp_def = |{}| stamps({}).define().identity(|t| t.id).unique(|t| t.key).done()

doc_def = |{}| docs({}).define().identity(|d| d.id).done()

pg_stamp_schema : List(Sql.Defined(Pg))
pg_stamp_schema = [stamp_def({})]

lite_stamp_schema : List(Sql.Defined(Lite))
lite_stamp_schema = [stamp_def({})]

duck_stamp_schema : List(Sql.Defined(Duck))
duck_stamp_schema = [stamp_def({})]

duck_doc_schema : List(Sql.Defined(Duck))
duck_doc_schema = [doc_def({})]

pg_doc_schema : List(Sql.Defined(Pg))
pg_doc_schema = [doc_def({})]

lite_doc_schema : List(Sql.Defined(LiteJson))
lite_doc_schema = [doc_def({})]

## `Postgres.Timestamptz` (03 R24), on PostgreSQL and DuckDB: written from
## captured values at several offsets, compared by instant.
Zoned : { id : I64, at : Postgres.Timestamptz, seen : Try(Postgres.Timestamptz, [Null]) }

NewZoned : { at : Postgres.Timestamptz, seen : Try(Postgres.Timestamptz, [Null]) }

zoned : {} -> Sql.Table(db, Zoned)
zoned = |{}| Sql.table("zoned")

zoned_new = |{}| zoned({}).without(|{ id: _, ..r }| r)

pg_zoned_schema : List(Sql.Defined(Pg))
pg_zoned_schema = [zoned({}).define().identity(|z| z.id).done()]

duck_zoned_schema : List(Sql.Defined(Duck))
duck_zoned_schema = [zoned({}).define().identity(|z| z.id).done()]

duck_create : Sql.Prepared(Duck, {})
duck_create = Sql.create(duck_schema)

duck_stamp_create : Sql.Prepared(Duck, {})
duck_stamp_create = Sql.create(duck_stamp_schema)

duck_doc_create : Sql.Prepared(Duck, {})
duck_doc_create = Sql.create(duck_doc_schema)

duck_zoned_create : Sql.Prepared(Duck, {})
duck_zoned_create = Sql.create(duck_zoned_schema)

## MySQL: the statements of `Sql.create`, since `Sql.schema_text` is the
## canonical snapshot and not MySQL DDL (03 R151).
my_create : Sql.Prepared(My, {})
my_create = Sql.create([member_def({}), team_def({}), pair_def({})])

my_stamp_create : Sql.Prepared(My, {})
my_stamp_create = Sql.create([stamp_def({})])

my_doc_create : Sql.Prepared(My, {})
my_doc_create = Sql.create([doc_def({})])

## SQL Server: the statements of `Sql.create`, as on MySQL (03 R151).
ms_create : Sql.Prepared(Ms, {})
ms_create = Sql.create([member_def({}), team_def({}), pair_def({})])

ms_stamp_create : Sql.Prepared(Ms, {})
ms_stamp_create = Sql.create([stamp_def({})])

ms_doc_create : Sql.Prepared(Ms, {})
ms_doc_create = Sql.create([doc_def({})])

ms_code_create : Sql.Prepared(Ms, {})
ms_code_create = Sql.create([code_def({})])

## The schema of a case's tables (`members`, `stamps`, `docs` or `zoned`) on a target.
setup : Str, Str -> List(Str)
setup = |target, tables| {
	# DuckDB: the statements of `Sql.create`, since its snapshot text keeps
	# the identity that the executed DDL writes as a sequence (R143, G36).
	duck_text = |p| Str.join_with(((p.to_sql() ?? []).map(|x| x.sql)), "\n")
	text = match (tables, target == "postgres") {
		("stamps", _) if target == "mssql" => duck_text(ms_stamp_create)
		("docs", _) if target == "mssql" => duck_text(ms_doc_create)
		("codes", _) if target == "mssql" => duck_text(ms_code_create)
		(_, _) if target == "mssql" => duck_text(ms_create)
		("stamps", _) if target == "mysql" => duck_text(my_stamp_create)
		("docs", _) if target == "mysql" => duck_text(my_doc_create)
		(_, _) if target == "mysql" => duck_text(my_create)
		("stamps", _) if target == "duckdb" => duck_text(duck_stamp_create)
		("docs", _) if target == "duckdb" => duck_text(duck_doc_create)
		("zoned", _) if target == "duckdb" => duck_text(duck_zoned_create)
		("codes", _) if target == "duckdb" => duck_text(duck_code_create)
		("codes", Bool.True) => Sql.schema_text(pg_code_schema)
		("codes", Bool.False) => Sql.schema_text(lite_code_schema)
		(_, _) if target == "duckdb" => duck_text(duck_create)
		("stamps", Bool.True) => Sql.schema_text(pg_stamp_schema)
		("stamps", Bool.False) => Sql.schema_text(lite_stamp_schema)
		("docs", Bool.True) => Sql.schema_text(pg_doc_schema)
		("docs", Bool.False) => Sql.schema_text(lite_doc_schema)
		("zoned", _) => Sql.schema_text(pg_zoned_schema)
		(_, Bool.True) => Sql.schema_text(pg_schema)
		(_, Bool.False) => Sql.schema_text(lite_schema)
	}
	text.split_on("\n").keep_if(|l| !l.is_empty())
}

# ---------------------------------------------------------------------------
# The seed rows, written by hand-built inserts so that the writes under test
# do not write their own fixture. The identity numbers them 1 to 5.

seed_members : List(Member)
seed_members = [
	{ id: 1, name: "ann", team: 1, score: 2, kind: Admin, lead: Err(Null) },
	{ id: 2, name: "bob", team: 1, score: 3, kind: Member, lead: Ok(1) },
	{ id: 3, name: "cy", team: 2, score: 10, kind: Member, lead: Err(Null) },
	{ id: 4, name: "di", score: 7, kind: Admin, lead: Ok(2) },
	{ id: 5, name: "ed", team: 3, score: -1, kind: Member, lead: Err(Null) },
]

seed_teams : List(Team)
seed_teams = [{ id: 1, title: "red", bonus: 5 }, { id: 2, title: "blue", bonus: 100 }, { id: 4, title: "empty", bonus: 7 }]

lit_int : I64 -> Ast.Cell
lit_int = |n| Value(Literal(Int(n.to_i128())))

lit_opt : Try(I64, [Null]) -> Ast.Cell
lit_opt = |t| match t {
	Ok(n) => lit_int(n)
	Err(_) => Value(Literal(Null))
}

kind_text : Kind -> Str
kind_text = |k| match k {
	Admin => "Admin"
	Member => "Member"
}

seed_stmts : List(Ast.Stmt)
seed_stmts = [
	Insert({ ctes: [], schema: "", table: "members", alias: "t1", columns: ["name", "team", "score", "kind", "lead"], conflict: Err(None), returning: [], rows: Values(seed_members.map(|m| [Value(Literal(Text(m.name))), lit_opt(Sql.null(m.?team)), lit_int(m.score), Value(Literal(Text(kind_text(m.kind)))), lit_opt(m.lead)])) }),
	Insert({ ctes: [], schema: "", table: "teams", alias: "t1", columns: ["id", "title", "bonus"], conflict: Err(None), returning: [], rows: Values(seed_teams.map(|t| [lit_int(t.id), Value(Literal(Text(t.title))), lit_int(t.bonus)])) }),
]

no_read : List(Dialect.Reply) -> Try({}, Sql.Error)
no_read = |_| Ok({})

seed : Str -> List(Str)
seed = |target| seed_stmts.join_map(
	|s| {
		steps = if target == "postgres" {
			pg_ast : Sql.Prepared(Pg, {})
			pg_ast = Sql.from_ast(s, no_read)
			pg_ast.to_sql()
		} else if target == "mssql" {
			ms_ast : Sql.Prepared(Ms, {})
			ms_ast = Sql.from_ast(s, no_read)
			ms_ast.to_sql()
		} else if target == "mysql" {
			my_ast : Sql.Prepared(My, {})
			my_ast = Sql.from_ast(s, no_read)
			my_ast.to_sql()
		} else if target == "duckdb" {
			duck_ast : Sql.Prepared(Duck, {})
			duck_ast = Sql.from_ast(s, no_read)
			duck_ast.to_sql()
		} else {
			lite_ast : Sql.Prepared(Lite, {})
			lite_ast = Sql.from_ast(s, no_read)
			lite_ast.to_sql()
		}
		(steps ?? []).map(|x| x.sql)
	},
)

# ---------------------------------------------------------------------------
# The plain-Roc meaning of the writes.

## A member as the check query reads it.
View : { id : I64, name : Str, team : Try(I64, [Null]), score : I64, kind : Kind, lead : Try(I64, [Null]) }

view : Member -> View
view = |m| { id: m.id, name: m.name, team: Sql.null(m.?team), score: m.score, kind: m.kind, lead: m.lead }

## A new member as the table stores it: the identity is the next number, and
## `score` defaults to 0 (the definition's `default`).
stored : NewMember, I64 -> Member
stored = |n, next| match n.?team {
	Ok(t) => { id: n.?id ?? next, name: n.name, team: t, score: n.?score ?? 0, kind: n.kind, lead: n.lead }
	Err(_) => { id: n.?id ?? next, name: n.name, score: n.?score ?? 0, kind: n.kind, lead: n.lead }
}

## Rows inserted after `rows`: each without an id takes the next number.
inserted : List(Member), List(NewMember) -> List(Member)
inserted = |rows, news| news.fold(rows, |acc, n| acc.append(stored(n, acc.fold(0, |m, r| if (r.id > m) r.id else m) + 1)))

## The rows a write returns, of the rows it wrote.
just_inserted : List(Member), List(NewMember) -> List(Member)
just_inserted = |rows, news| inserted(rows, news).drop_first(rows.len())

new_ann : NewMember
new_ann = { name: "zed", team: 4, score: 9, kind: Member, lead: Ok(3) }

new_bare : NewMember
new_bare = { name: "yan", kind: Admin, lead: Err(Null) }

new_mixed : List(NewMember)
new_mixed = [
	{ name: "m1", kind: Member, lead: Err(Null) },
	{ name: "m2", team: 2, score: 4, kind: Admin, lead: Ok(1) },
	{ name: "m3", kind: Member, lead: Ok(5) },
	{ name: "m4", kind: Admin, lead: Err(Null) },
	{ name: "m5", score: 8, kind: Admin, lead: Err(Null) },
]

## Same shape: every field but the id.
new_same : List(NewMember)
new_same = [
	{ name: "s1", team: 1, score: 1, kind: Member, lead: Err(Null) },
	{ name: "s2", team: 2, score: 2, kind: Admin, lead: Ok(4) },
	{ name: "s3", team: 3, score: 3, kind: Member, lead: Ok(5) },
]

# The lambdas, as plain Roc functions.

is_team : Member, I64 -> Bool
is_team = |m, t| m.?team == Ok(t)

high : Member -> Bool
high = |m| m.score > 2

bump : Member -> Member
bump = |m| { ..m, score: m.score + 1 }

renamed : Member, Str -> Member
renamed = |m, n| { ..m, name: n, kind: Admin }

moved : Member, I64 -> Member
moved = |m, t| { ..m, team: t }

## A patch that leaves the optional `team` out: written as NULL.
teamless : Member -> Member
teamless = |m| { id: m.id, name: m.name, score: m.score, kind: m.kind, lead: m.lead }

unled : Member -> Member
unled = |m| { ..m, lead: Err(Null) }

## A patch that branches inside a field and around the whole record.
capped : Member -> Member
capped = |m| { ..m, score: if (m.score > 5) m.score - 5 else 0 }

admins_reset : Member -> Member
admins_reset = |m| if (m.score > 2) { ..m, score: 100 } else m

## An upsert's patch: the row there (`old`) and the row proposed (`new`).
merged_score : Member, Member -> Member
merged_score = |old, new| { ..old, score: old.score + new.score, lead: new.lead }

with_bonus : Member, Team -> Member
with_bonus = |m, t| { ..m, score: m.score + t.bonus }

on_team : Member, Team -> Bool
on_team = |m, t| m.?team == Ok(t.id)

## `update_from`: each member with a team row takes its first match.
updated_from : List(Member), List(Team), (Member, Team -> Bool), (Member, Team -> Member) -> List(Member)
updated_from = |rows, others, test, patch| rows.map(
	|m| match others.find_first(|t| test(m, t)) {
		Ok(t) => patch(m, t)
		Err(_) => m
	},
)

## An upsert keyed by `name`: the patch where the name is taken, else the
## proposed row (which takes the next identity).
upserted : List(Member), List(NewMember), (Member, Member -> Member) -> List(Member)
upserted = |rows, news, patch| news.fold(
	rows,
	|acc, n| match acc.find_first_index(|r| r.name == n.name) {
		Ok(i) => acc.update(i, |old| patch(old, stored(n, old.id))) ?? acc
		Err(_) => inserted(acc, [n])
	},
)

ignored : List(Member), List(NewMember) -> List(Member)
ignored = |rows, news| news.fold(rows, |acc, n| if (acc.any(|r| r.name == n.name)) acc else inserted(acc, [n]))

# ---------------------------------------------------------------------------
# The statements, each generic over the database; `pg` and `lite` fix it.

q_insert = |n| member_new({}).insert(n).ready()

q_insert_returning = |n| member_new({}).insert(n).returning(|m| { id: m.id, name: m.name, score: m.score }).ready()

q_literal = |{}| member_new({}).insert({ name: "lit", team: 2, kind: Admin, lead: Err(Null) }).ready()

## `returning_one` (03 R231): the one written row, with no list; the SQL is
## that of `returning`, and an upsert of one row returns it either way.
q_insert_returning_one = |n| member_new({}).insert(n).returning_one(|m| { id: m.id, name: m.name, score: m.score }).ready()

q_upsert_returning_one = |n| member_new({}).insert(n).on_conflict(|m| m.name, merged_score).returning_one(|m| { name: m.name, score: m.score }).ready()

q_many = |ns| member_new({}).insert_many(ns).ready()

q_many_returning = |ns| member_new({}).insert_many(ns).returning(|m| { id: m.id, name: m.name, team: Sql.null(m.?team), score: m.score }).ready()

## The insert type of a team's member: the select's result is the insert type.
from_team : Team -> NewMember
from_team = |t| { name: t.title, score: t.bonus, kind: Member, lead: Ok(t.id) }

q_from = |min| member_new({}).insert_from(Sql.from(teams({})).filter(|t| t.bonus > min).select(from_team)).returning(|m| { name: m.name, score: m.score }).ready()

q_upsert = |ns| member_new({}).insert_many(ns).on_conflict(|m| m.name, merged_score).returning(|m| { name: m.name, score: m.score }).ready()

q_upsert_ignore = |ns| member_new({}).insert_many(ns).on_conflict_ignore(|m| m.name).returning(|m| { name: m.name }).ready()

q_update = |t| Sql.update(members({}), |m| is_team(m, t), bump).ready()

q_update_capture = |id, n| Sql.update(members({}), |m| m.id == id, |m| renamed(m, n)).ready()

q_update_move = |t| Sql.update(members({}), high, |m| moved(m, t)).ready()

q_update_teamless = |{}| Sql.update(members({}), high, teamless).ready()

q_update_unled = |{}| Sql.update(members({}), |m| m.lead.is_ok(), unled).ready()

q_update_capped = |{}| Sql.update(members({}), |_| Bool.True, capped).returning(|m| { id: m.id, score: m.score }).ready()

q_update_admins = |{}| Sql.update(members({}), |_| Bool.True, admins_reset).ready()

q_update_from = |{}| Sql.update_from(members({}), teams({}), on_team, with_bonus).returning(|m| { id: m.id, score: m.score }).ready()

q_delete = |min| Sql.delete(members({}), |m| m.score > min).returning(|m| { id: m.id, name: m.name }).ready()

q_delete_using = |title| Sql.delete_using(members({}), teams({}), |m, t| on_team(m, t) and t.title == title).ready()

q_pairs = |ps| Sql.insert_many(pairs({}), ps).ready()

q_check = |{}| Sql.from(members({})).select(view).ready()

q_check_pairs = |{}| Sql.from(pairs({})).totals(|rows| { n: rows.len(), sum_a: rows.map(|p| p.a).sum(), sum_b: rows.map(|p| p.b).sum() }).ready()

## One statement for one target: its steps, and the values `run!` binds.
R : { steps : Try(List(Sql.Step), [Db(Sql.Error)]), params : Try(List(List(Dialect.Param)), [Db(Sql.Error)]) }

pg : Sql.Prepared(Pg, out) -> R
pg = |p| { steps: p.to_sql(), params: p.params() }

lite : Sql.Prepared(Lite, out) -> R
lite = |p| { steps: p.to_sql(), params: p.params() }

duck : Sql.Prepared(Duck, out) -> R
duck = |p| { steps: p.to_sql(), params: p.params() }

tiny_duck : Sql.Prepared(TDuck, out) -> R
tiny_duck = |p| { steps: p.to_sql(), params: p.params() }

tiny_pg : Sql.Prepared(TPg, out) -> R
tiny_pg = |p| { steps: p.to_sql(), params: p.params() }

tiny_lite : Sql.Prepared(TLite, out) -> R
tiny_lite = |p| { steps: p.to_sql(), params: p.params() }

## A case on both targets: the writes, the rows the last write returns
## (`returning`; `ordered` when their order is the input order), and the read
## of the table afterwards with its rows.
C : {
	name : Str,
	shape : Str,
	tables : Str,
	on : List(Str),
	writes : { pg : List(R), lite : List(R), duck : List(R) },
	returning : Try(List(Str), [None]),
	ordered : Bool,
	check : { pg : R, lite : R, duck : R },
	want : List(Str),
}

json : a -> Str where [a.Encoding.Json.Encodable(err)]
json = |v| Encoding.Json.to_str_try(v) ?? "\"ENCODE-ERROR\""

check_members : { pg : R, lite : R, duck : R }
check_members = { pg: pg(q_check({})), lite: lite(q_check({})), duck: duck(q_check({})) }

table : List(Member) -> List(Str)
table = |rows| rows.map(|m| json(view(m)))

case : Str, Str, { pg : List(R), lite : List(R), duck : List(R) }, List(Member) -> C
case = |name, shape, writes, rows| { name, shape, tables: "members", on: ["postgres", "sqlite", "duckdb"], writes, returning: Err(None), ordered: Bool.False, check: check_members, want: table(rows) }

returning : C, List(Str), Bool -> C
returning = |c, rows, ordered| { ..c, returning: Ok(rows), ordered }

pairs_of : U64 -> List(Pair)
pairs_of = |n| Iter.fold(U64.to(1, n), [], |acc, a| acc.append({ a: a.to_i64_wrap(), b: (a % 7).to_i64_wrap() }))

## With 7 placeholders a statement: 3 pairs are one statement, 4 two, 7 three.
pair_case : Str, U64 -> C
pair_case = |name, n| {
	ps = pairs_of(n)
	{
		name,
		shape: "max_params",
		tables: "members",
		on: ["postgres", "sqlite", "duckdb"],
		writes: { pg: [tiny_pg(q_pairs(ps))], lite: [tiny_lite(q_pairs(ps))], duck: [tiny_duck(q_pairs(ps))] },
		returning: Err(None),
		ordered: Bool.False,
		check: { pg: pg(q_check_pairs({})), lite: lite(q_check_pairs({})), duck: duck(q_check_pairs({})) },
		want: [json({ n: ps.len(), sum_a: ps.map(|p| p.a).sum(), sum_b: ps.map(|p| p.b).sum() })],
	}
}

cases : List(C)
cases = member_cases.concat(column_type_cases).concat(zoned_cases)

member_cases : List(C)
member_cases = [
	# Inserts (05 §3.7): one row, captured; its absent `?:` fields; a literal row.
	case("insert_one", "insert", { pg: [pg(q_insert(new_ann))], lite: [lite(q_insert(new_ann))], duck: [duck(q_insert(new_ann))] }, inserted(seed_members, [new_ann])),
	case("insert_absent_fields", "insert", { pg: [pg(q_insert(new_bare))], lite: [lite(q_insert(new_bare))], duck: [duck(q_insert(new_bare))] }, inserted(seed_members, [new_bare])),
	case("insert_literal", "insert", { pg: [pg(q_literal({}))], lite: [lite(q_literal({}))], duck: [duck(q_literal({}))] }, inserted(seed_members, [{ name: "lit", team: 2, kind: Admin, lead: Err(Null) }])),
	returning(case("insert_returning", "returning", { pg: [pg(q_insert_returning(new_bare))], lite: [lite(q_insert_returning(new_bare))], duck: [duck(q_insert_returning(new_bare))] }, inserted(seed_members, [new_bare])), just_inserted(seed_members, [new_bare]).map(|m| json({ id: m.id, name: m.name, score: m.score })), Bool.True),
	returning(case("insert_returning_one", "returning", { pg: [pg(q_insert_returning_one(new_bare))], lite: [lite(q_insert_returning_one(new_bare))], duck: [duck(q_insert_returning_one(new_bare))] }, inserted(seed_members, [new_bare])), just_inserted(seed_members, [new_bare]).map(|m| json({ id: m.id, name: m.name, score: m.score })), Bool.True),
	returning(case("upsert_returning_one", "upsert", { pg: [pg(q_upsert_returning_one(bob50))], lite: [lite(q_upsert_returning_one(bob50))], duck: [duck(q_upsert_returning_one(bob50))] }, upserted(seed_members, [bob50], merged_score)), [json({ name: "bob", score: 53 })], Bool.True),
	# Many rows: one shape; several shapes (one statement per run of a shape on
	# SQLite), returned in input order; no rows.
	case("insert_many_same_shape", "insert_many", { pg: [pg(q_many(new_same))], lite: [lite(q_many(new_same))], duck: [duck(q_many(new_same))] }, inserted(seed_members, new_same)),
	returning(case("insert_many_shapes", "insert_many", { pg: [pg(q_many_returning(new_mixed))], lite: [lite(q_many_returning(new_mixed))], duck: [duck(q_many_returning(new_mixed))] }, inserted(seed_members, new_mixed)), just_inserted(seed_members, new_mixed).map(|m| json({ id: m.id, name: m.name, team: Sql.null(m.?team), score: m.score })), Bool.True),
	case("insert_many_empty", "insert_many", { pg: [pg(q_many([]))], lite: [lite(q_many([]))], duck: [duck(q_many([]))] }, seed_members),
	# INSERT .. SELECT.
	returning(
		case("insert_from", "insert_from", { pg: [pg(q_from(6))], lite: [lite(q_from(6))], duck: [duck(q_from(6))] }, inserted(seed_members, seed_teams.keep_if(|t| t.bonus > 6).map(from_team))),
		seed_teams.keep_if(|t| t.bonus > 6).map(|t| json({ name: t.title, score: t.bonus })),
		Bool.False,
	),
	# Upserts: the patch reads the row there and the proposed row (`excluded`).
	returning(
		case("upsert", "upsert", { pg: [pg(q_upsert([new_ann, { name: "bob", score: 50, kind: Admin, lead: Ok(9) }]))], lite: [lite(q_upsert([new_ann, { name: "bob", score: 50, kind: Admin, lead: Ok(9) }]))], duck: [duck(q_upsert([new_ann, { name: "bob", score: 50, kind: Admin, lead: Ok(9) }]))] }, upserted(seed_members, [new_ann, { name: "bob", score: 50, kind: Admin, lead: Ok(9) }], merged_score)),
		[json({ name: "zed", score: 9 }), json({ name: "bob", score: 53 })],
		Bool.True,
	),
	returning(
		case("upsert_ignore", "upsert", { pg: [pg(q_upsert_ignore([new_ann, { name: "cy", kind: Admin, lead: Err(Null) }]))], lite: [lite(q_upsert_ignore([new_ann, { name: "cy", kind: Admin, lead: Err(Null) }]))], duck: [duck(q_upsert_ignore([new_ann, { name: "cy", kind: Admin, lead: Err(Null) }]))] }, ignored(seed_members, [new_ann, { name: "cy", kind: Admin, lead: Err(Null) }])),
		[json({ name: "zed" })],
		Bool.True,
	),
	# Updates (05 §3.7): only changed fields are written.
	case("update", "update", { pg: [pg(q_update(1))], lite: [lite(q_update(1))], duck: [duck(q_update(1))] }, seed_members.map(|m| if (is_team(m, 1)) bump(m) else m)),
	case("update_captures", "update", { pg: [pg(q_update_capture(3, "cee"))], lite: [lite(q_update_capture(3, "cee"))], duck: [duck(q_update_capture(3, "cee"))] }, seed_members.map(|m| if (m.id == 3) renamed(m, "cee") else m)),
	case("update_optional_set", "update", { pg: [pg(q_update_move(7))], lite: [lite(q_update_move(7))], duck: [duck(q_update_move(7))] }, seed_members.map(|m| if (high(m)) moved(m, 7) else m)),
	case("update_optional_absent", "update", { pg: [pg(q_update_teamless({}))], lite: [lite(q_update_teamless({}))], duck: [duck(q_update_teamless({}))] }, seed_members.map(|m| if (high(m)) teamless(m) else m)),
	case("update_nullable", "update", { pg: [pg(q_update_unled({}))], lite: [lite(q_update_unled({}))], duck: [duck(q_update_unled({}))] }, seed_members.map(|m| if (m.lead.is_ok()) unled(m) else m)),
	returning(case("update_branch_in_field", "update", { pg: [pg(q_update_capped({}))], lite: [lite(q_update_capped({}))], duck: [duck(q_update_capped({}))] }, seed_members.map(capped)), seed_members.map(capped).map(|m| json({ id: m.id, score: m.score })), Bool.False),
	case("update_branch_around_row", "update", { pg: [pg(q_update_admins({}))], lite: [lite(q_update_admins({}))], duck: [duck(q_update_admins({}))] }, seed_members.map(admins_reset)),
	returning(
		case("update_from", "update_from", { pg: [pg(q_update_from({}))], lite: [lite(q_update_from({}))], duck: [duck(q_update_from({}))] }, updated_from(seed_members, seed_teams, on_team, with_bonus)),
		seed_members.keep_if(|m| seed_teams.any(|t| on_team(m, t))).map(|m| updated_from([m], seed_teams, on_team, with_bonus)).join_map(|xs| xs).map(|m| json({ id: m.id, score: m.score })),
		Bool.False,
	),
	# Deletes: plain, with RETURNING, and joined (`WHERE EXISTS`).
	returning(case("delete", "delete", { pg: [pg(q_delete(5))], lite: [lite(q_delete(5))], duck: [duck(q_delete(5))] }, seed_members.drop_if(|m| m.score > 5)), seed_members.keep_if(|m| m.score > 5).map(|m| json({ id: m.id, name: m.name })), Bool.False),
	case("delete_using", "delete_using", { pg: [pg(q_delete_using("red"))], lite: [lite(q_delete_using("red"))], duck: [duck(q_delete_using("red"))] }, seed_members.drop_if(|m| seed_teams.any(|t| on_team(m, t) and t.title == "red"))),
	# `max_params` (07 F-1.5, 05 §11): rows beyond the limit are split into
	# statements, in input order, and RETURNING reads them across the statements.
	pair_case("max_params_at_limit", 3),
	pair_case("max_params_over_limit", 4),
	pair_case("max_params_three_statements", 7),
	returning(
		case("max_params_shapes_returning", "max_params", { pg: [tiny_pg(q_many_returning(new_mixed))], lite: [tiny_lite(q_many_returning(new_mixed))], duck: [tiny_duck(q_many_returning(new_mixed))] }, inserted(seed_members, new_mixed)),
		just_inserted(seed_members, new_mixed).map(|m| json({ id: m.id, name: m.name, team: Sql.null(m.?team), score: m.score })),
		Bool.True,
	),
]

# ---------------------------------------------------------------------------
# Captured values of the package's column types (12 F-5.9): bound through
# `Code.Binds` in `Bind.Format`, as their text, with the column's type.

date : I64, I64, I64 -> Sql.Date
date = |y, m, d| Sql.Date.from_ymd(y, m, d) ?? crash "a date"

clock : I64, I64, I64, I64 -> Sql.Time
clock = |h, m, sec, micro| Sql.Time.from_hms(h, m, sec, micro) ?? crash "a time"

uuid : Str -> Sql.Uuid
uuid = |text| Sql.Uuid.from_str(text) ?? crash "a UUID"

key1 = uuid("0e1a2b3c-4d5e-4f70-8192-a3b4c5d6e7f8")

key2 = uuid("ffffffff-ffff-4fff-bfff-ffffffffffff")

key3 = uuid("00000000-0000-4000-8000-000000000003")

leap : Sql.Date
leap = date(2024, 2, 29)

new_stamps : List(NewStamp)
new_stamps = [
	{ day: leap, clock: clock(12, 34, 56, 500_000), at: Sql.Timestamp.from_micros(1_000_001), key: key1, seen: Err(Null) },
	{ day: date(1999, 12, 31), clock: clock(0, 0, 0, 0), at: Sql.Timestamp.from_date_time(date(2038, 1, 19), clock(3, 14, 8, 0)), key: key2, seen: Ok(leap) },
	{ day: date(1, 1, 1), clock: clock(23, 59, 59, 999_999), at: Sql.Timestamp.from_micros(-1_000_000), key: key3, seen: Ok(date(1, 1, 1)) },
]

## A stamp as the identity numbers it.
stamped : List(NewStamp) -> List(Stamp)
stamped = |news| news.map_with_index(|n, i| { id: i.to_i64_wrap() + 1, day: n.day, clock: n.clock, at: n.at, key: n.key, seen: n.seen })

## What the check reads of a stamp: comparisons with captured values, which
## hold in SQL exactly when the stored value is the one Roc wrote.
StampView : { id : I64, day_is : Bool, day_after : Bool, clock_after : Bool, at_after : Bool, key_is : Bool, seen_is : Bool, seen_null : Bool }

view_stamp : Stamp, Sql.Date, Sql.Time, Sql.Timestamp, Sql.Uuid -> StampView
view_stamp = |t, d, c, at, k| {
	id: t.id,
	day_is: t.day == d,
	day_after: t.day > d,
	clock_after: t.clock >= c,
	at_after: t.at > at,
	key_is: t.key == k,
	seen_is: t.seen == Ok(d),
	seen_null: t.seen.is_err(),
}

probe_day = leap

probe_clock = clock(12, 0, 0, 0)

probe_at = Sql.Timestamp.from_micros(0)

q_check_stamps = |d, c, at, k| Sql.from(stamps({})).select(|t| view_stamp(t, d, c, at, k)).ready()

check_stamps : { pg : R, lite : R, duck : R }
check_stamps = { pg: pg(q_check_stamps(probe_day, probe_clock, probe_at, key1)), lite: lite(q_check_stamps(probe_day, probe_clock, probe_at, key1)), duck: duck(q_check_stamps(probe_day, probe_clock, probe_at, key1)) }

stamp_table : List(Stamp) -> List(Str)
stamp_table = |rows| rows.map(|t| json(view_stamp(t, probe_day, probe_clock, probe_at, key1)))

stamp_case : Str, Str, { pg : List(R), lite : List(R), duck : List(R) }, List(Stamp) -> C
stamp_case = |name, shape, writes, rows| { name, shape, tables: "stamps", on: ["postgres", "sqlite", "duckdb"], writes, returning: Err(None), ordered: Bool.False, check: check_stamps, want: stamp_table(rows) }

q_stamp = |n| stamps_new({}).insert(n).returning(|t| { id: t.id }).ready()

q_stamps = |ns| stamp_new({}).insert_many(ns).ready()

rekeyed : Stamp, Sql.Uuid -> Stamp
rekeyed = |t, k| { ..t, key: k }

q_rekey = |id, k| Sql.update(stamps({}), |t| t.id == id, |t| rekeyed(t, k)).ready()

q_before = |d| Sql.delete(stamps({}), |t| t.day < d).ready()

## An upsert keyed by the UUID whose patch sets a captured date.
redated : Stamp, Sql.Date -> Stamp
redated = |old, d| { ..old, day: d, seen: Err(Null) }

q_redate = |ns, d| stamp_new({}).insert_many(ns).on_conflict(|t| t.key, |old, _new| redated(old, d)).ready()

again : NewStamp
again = { day: date(2000, 1, 1), clock: clock(1, 2, 3, 4), at: Sql.Timestamp.from_micros(5), key: key1, seen: Ok(leap) }

body1 : Body
body1 = { a: 1, tags: ["x", "y\"z", "é ✓"] }

body2 : Body
body2 = { a: -2, tags: [] }

q_docs = |ns| doc_new({}).insert_many(ns).ready()

q_check_docs = |{}| Sql.from(docs({})).select(|d| { id: d.id, doc: d.doc }).ready()

lite_json : Sql.Prepared(LiteJson, out) -> R
lite_json = |p| { steps: p.to_sql(), params: p.params() }

## A document as the check reads it: its JSON text, which tests/writes.py
## compares as JSON (PostgreSQL's `JSONB` text spaces it differently).
doc_text : I64, Body -> Str
doc_text = |id, body| "{\"id\":${id.to_str()},\"doc\":${js(Encoding.Json.to_str(body))}}"

column_type_cases : List(C)
column_type_cases = [
	stamp_case("insert_column_types", "column_types", { pg: [pg(q_stamps(new_stamps))], lite: [lite(q_stamps(new_stamps))], duck: [duck(q_stamps(new_stamps))] }, stamped(new_stamps)),
	returning(
		stamp_case("insert_column_types_one", "column_types", { pg: [pg(q_stamp(new_stamps.first() ?? again))], lite: [lite(q_stamp(new_stamps.first() ?? again))], duck: [duck(q_stamp(new_stamps.first() ?? again))] }, stamped(new_stamps.take_first(1))),
		[json({ id: 1 })],
		Bool.True,
	),
	stamp_case("update_captured_uuid", "column_types", { pg: [pg(q_stamps(new_stamps)), pg(q_rekey(2, uuid("12345678-9abc-4def-8123-456789abcdef")))], lite: [lite(q_stamps(new_stamps)), lite(q_rekey(2, uuid("12345678-9abc-4def-8123-456789abcdef")))], duck: [duck(q_stamps(new_stamps)), duck(q_rekey(2, uuid("12345678-9abc-4def-8123-456789abcdef")))] }, stamped(new_stamps).map(|t| if (t.id == 2) rekeyed(t, uuid("12345678-9abc-4def-8123-456789abcdef")) else t)),
	stamp_case("delete_captured_date", "column_types", { pg: [pg(q_stamps(new_stamps)), pg(q_before(leap))], lite: [lite(q_stamps(new_stamps)), lite(q_before(leap))], duck: [duck(q_stamps(new_stamps)), duck(q_before(leap))] }, stamped(new_stamps).drop_if(|t| t.day < leap)),
	stamp_case("upsert_captured_date", "column_types", { pg: [pg(q_stamps(new_stamps)), pg(q_redate([again], date(2001, 2, 3)))], lite: [lite(q_stamps(new_stamps)), lite(q_redate([again], date(2001, 2, 3)))], duck: [duck(q_stamps(new_stamps)), duck(q_redate([again], date(2001, 2, 3)))] }, stamped(new_stamps).map(|t| if (t.key == key1) redated(t, date(2001, 2, 3)) else t)),
	{
		name: "insert_json",
		shape: "column_types",
		tables: "docs",
		on: ["postgres", "sqlite+json1", "duckdb"],
		writes: { pg: [pg(q_docs([{ doc: Sql.JsonOf.of(body1) }, { doc: Sql.JsonOf.of(body2) }]))], lite: [lite_json(q_docs([{ doc: Sql.JsonOf.of(body1) }, { doc: Sql.JsonOf.of(body2) }]))], duck: [duck(q_docs([{ doc: Sql.JsonOf.of(body1) }, { doc: Sql.JsonOf.of(body2) }]))] },
		returning: Err(None),
		ordered: Bool.False,
		check: { pg: pg(q_check_docs({})), lite: lite_json(q_check_docs({})), duck: duck(q_check_docs({})) },
		want: [doc_text(1, body1), doc_text(2, body2)],
	},
]

tz : Str -> Postgres.Timestamptz
tz = |text| match Postgres.Timestamptz.from_str(text) {
	Ok(t) => t
	Err(_) => crash "a fixture timestamptz does not parse: ${text}"
}

## Three instants written at three offsets.
new_zoned : List(NewZoned)
new_zoned = [
	{ at: tz("2024-02-29T05:30:00+05:30"), seen: Err(Null) },
	{ at: tz("1969-12-31T23:59:59.999999-01:00"), seen: Ok(Postgres.Timestamptz.from_micros(0)) },
	{ at: tz("2038-01-19 03:14:08+00"), seen: Ok(tz("2024-02-29T00:00:00Z")) },
]

zoned_rows : List(NewZoned) -> List(Zoned)
zoned_rows = |news| news.map_with_index(|n, i| { id: i.to_i64_wrap() + 1, at: n.at, seen: n.seen })

## What the check reads of a row: comparisons with a captured instant, which
## hold in SQL exactly when the stored instant is the one Roc wrote.
ZonedView : { id : I64, at_is : Bool, at_after : Bool, at_before : Bool, seen_is : Bool, seen_null : Bool }

view_zoned : Zoned, Postgres.Timestamptz -> ZonedView
view_zoned = |z, t| { id: z.id, at_is: z.at == t, at_after: z.at > t, at_before: z.at <= t, seen_is: z.seen == Ok(t), seen_null: z.seen.is_err() }

## The probe: midnight UTC on 2024-02-29, written at another offset.
zoned_probe : Postgres.Timestamptz
zoned_probe = tz("2024-02-29T05:30:00+05:30")

q_check_zoned = |t| Sql.from(zoned({})).select(|z| view_zoned(z, t)).ready()

q_zoned = |ns| zoned_new({}).insert_many(ns).ready()

reseen : Zoned, Postgres.Timestamptz -> Zoned
reseen = |z, t| { ..z, seen: Ok(t) }

q_reseen = |id, t| Sql.update(zoned({}), |z| z.id == id, |z| reseen(z, t)).ready()

q_zoned_before = |t| Sql.delete(zoned({}), |z| z.at < t).ready()

zoned_case : Str, { pg : List(R), duck : List(R) }, List(Zoned) -> C
zoned_case = |name, writes, rows| {
	name,
	shape: "column_types",
	tables: "zoned",
	on: ["postgres", "duckdb"],
	writes: { pg: writes.pg, lite: [], duck: writes.duck },
	returning: Err(None),
	ordered: Bool.False,
	check: { pg: pg(q_check_zoned(zoned_probe)), lite: pg(q_check_zoned(zoned_probe)), duck: duck(q_check_zoned(zoned_probe)) },
	want: rows.map(|z| json(view_zoned(z, zoned_probe))),
}

zoned_cases : List(C)
zoned_cases = [
	zoned_case("insert_timestamptz", { pg: [pg(q_zoned(new_zoned))], duck: [duck(q_zoned(new_zoned))] }, zoned_rows(new_zoned)),
	zoned_case("update_captured_timestamptz", { pg: [pg(q_zoned(new_zoned)), pg(q_reseen(1, tz("2024-02-28T16:00:00-08:00")))], duck: [duck(q_zoned(new_zoned)), duck(q_reseen(1, tz("2024-02-28T16:00:00-08:00")))] }, zoned_rows(new_zoned).map(|z| if (z.id == 1) reseen(z, tz("2024-02-28T16:00:00-08:00")) else z)),
	zoned_case("delete_captured_timestamptz", { pg: [pg(q_zoned(new_zoned)), pg(q_zoned_before(zoned_probe))], duck: [duck(q_zoned(new_zoned)), duck(q_zoned_before(zoned_probe))] }, zoned_rows(new_zoned).drop_if(|z| z.at < zoned_probe)),
]

# A captured `Timestamptz` binds as its text with the offset, cast to `TIMESTAMPTZ` (03 R88).
expect golden("update_captured_timestamptz", "postgres") == "INSERT INTO \"zoned\" AS \"t1\" (\"at\", \"seen\") VALUES ($1::TIMESTAMPTZ, $2::TIMESTAMPTZ), ($3::TIMESTAMPTZ, $4::TIMESTAMPTZ), ($5::TIMESTAMPTZ, $6::TIMESTAMPTZ); UPDATE \"zoned\" AS \"t1\" SET \"seen\" = $1::TIMESTAMPTZ WHERE (\"t1\".\"id\" = $2::BIGINT)"
expect pg(q_reseen(1, tz("2024-02-28T16:00:00-08:00"))).params == Ok([[Text("2024-02-28T16:00:00.000000-08:00"), Int(1)]])

# The bound values: each column type as its text, with its SQL type in the
# placeholder on PostgreSQL; a `Try(Sql.Date, [Null])` as the date or NULL.
expect golden("insert_column_types_one", "postgres") == "INSERT INTO \"stamps\" AS \"t1\" (\"at\", \"clock\", \"day\", \"key\", \"seen\") VALUES ($1::TIMESTAMP, $2::TIME, $3::DATE, $4::UUID, $5::DATE) RETURNING \"id\" AS \"id\""
expect pg(q_stamps(new_stamps.take_first(1))).params == Ok([[Text("1970-01-01T00:00:01.000001Z"), Text("12:34:56.500000"), Text("2024-02-29"), Text("0e1a2b3c-4d5e-4f70-8192-a3b4c5d6e7f8"), Null]])
expect golden("update_captured_uuid", "postgres") == "INSERT INTO \"stamps\" AS \"t1\" (\"at\", \"clock\", \"day\", \"key\", \"seen\") VALUES ($1::TIMESTAMP, $2::TIME, $3::DATE, $4::UUID, $5::DATE), ($6::TIMESTAMP, $7::TIME, $8::DATE, $9::UUID, $10::DATE), ($11::TIMESTAMP, $12::TIME, $13::DATE, $14::UUID, $15::DATE); UPDATE \"stamps\" AS \"t1\" SET \"key\" = $1::UUID WHERE (\"t1\".\"id\" = $2::BIGINT)"
expect golden("delete_captured_date", "sqlite") == "INSERT INTO \"stamps\" AS \"t1\" (\"at\", \"clock\", \"day\", \"key\", \"seen\") VALUES (?1, ?2, ?3, ?4, ?5), (?6, ?7, ?8, ?9, ?10), (?11, ?12, ?13, ?14, ?15); DELETE FROM \"stamps\" AS \"t1\" WHERE (\"t1\".\"day\" < ?1)"
expect lite(q_rekey(2, key3)).params == Ok([[Text("00000000-0000-4000-8000-000000000003"), Int(2)]])
expect lite_json(q_docs([{ doc: Sql.JsonOf.of(body2) }])).params == Ok([[Text("{\"a\":-2,\"tags\":[]}")]])

# A document that JSON cannot write is refused when it is bound.
NanDoc : { id : I64, doc : Sql.JsonOf({ f : F64 }) }

nan_docs : {} -> Sql.Table(db, NanDoc)
nan_docs = |{}| Sql.table("docs")

q_nan = |x| nan_docs_new({}).insert({ doc: Sql.JsonOf.of({ f: x }) }).ready()

expect
	match pg(q_nan(F64.nan)).params {
		Err(Db(Bind(b))) => b.message == "a `Sql.JsonOf` value that JSON cannot write (a NaN or an infinite float)"
		_ => Bool.False
	}

# ---------------------------------------------------------------------------
# Captured upserts with a repeated key, `NULL` keys and the `RETURNING` order
# (03 R147, R150), on PostgreSQL and DuckDB: a nullable unique key.

Coded : { id : I64, code : Try(Str, [Null]), n : I64 }

NewCoded : { code : Try(Str, [Null]), n : I64 }

codes : {} -> Sql.Table(db, Coded)
codes = |{}| Sql.table("codes")

code_new = |{}| codes({}).without(|{ id: _, ..r }| r)

code_def = |{}| codes({}).define().identity(|c| c.id).unique(|c| c.code).done()

pg_code_schema : List(Sql.Defined(Pg))
pg_code_schema = [code_def({})]

lite_code_schema : List(Sql.Defined(Lite))
lite_code_schema = [code_def({})]

duck_code_create : Sql.Prepared(Duck, {})
duck_code_create = Sql.create([code_def({})])

## The patch: the counts added.
added : Coded, Coded -> Coded
added = |old, new| { ..old, n: old.n + new.n }

q_codes = |ns| code_new({}).insert_many(ns).ready()

q_code_up = |ns| code_new({}).insert_many(ns).on_conflict(|c| c.code, added).ready()

q_code_up_returning = |ns| code_new({}).insert_many(ns).on_conflict(|c| c.code, added).returning(|c| { code: c.code, n: c.n }).ready()

q_code_ignore_returning = |ns| code_new({}).insert_many(ns).on_conflict_ignore(|c| c.code).returning(|c| { code: c.code }).ready()

q_check_codes = |{}| Sql.from(codes({})).select(|c| { code: c.code, n: c.n }).ready()

## Rendered upserts of several rows (multi-row `VALUES`, 03 R136, R168): the
## rows are in the statement, not captured.
q_lit_repeated = |{}| code_new({}).insert_many([{ code: Ok("a"), n: 1 }, { code: Err(Null), n: 2 }, { code: Ok("b"), n: 3 }, { code: Ok("a"), n: 4 }]).on_conflict(|c| c.code, added).ready()

q_lit_distinct = |{}| code_new({}).insert_many([{ code: Ok("b"), n: 10 }, { code: Ok("c"), n: 3 }, { code: Err(Null), n: 7 }, { code: Ok("a"), n: 5 }]).on_conflict(|c| c.code, added).ready()

q_lit_nulls = |{}| code_new({}).insert_many([{ code: Err(Null), n: 1 }, { code: Err(Null), n: 2 }, { code: Ok("a"), n: 3 }, { code: Err(Null), n: 4 }]).on_conflict(|c| c.code, added).ready()

q_lit_returning = |{}| code_new({}).insert_many([{ code: Ok("b"), n: 10 }, { code: Ok("a"), n: 5 }]).on_conflict(|c| c.code, added).returning(|c| { code: c.code, n: c.n }).ready()

## `insert_from` upserts: the source is the table `codes` itself, read back
## with the key repeated or not.
q_from_codes = |min| code_new({}).insert_from(Sql.from(codes({})).filter(|c| c.n > min).select(|c| { code: c.code, n: c.n })).on_conflict(|c| c.code, added).ready()

## Plain Roc: the patch where a non-NULL code is there, else the new row.
code_upserted : List(NewCoded), List(NewCoded) -> List(NewCoded)
code_upserted = |rows, news| news.fold(
	rows,
	|acc, x| match acc.find_first_index(|r| r.code.is_ok() and r.code == x.code) {
		Ok(i) => acc.update(i, |old| { ..old, n: old.n + x.n }) ?? acc
		Err(_) => acc.append(x)
	},
)

code_ignored : List(NewCoded), List(NewCoded) -> List(NewCoded)
code_ignored = |rows, news| news.fold(rows, |acc, x| if (x.code.is_ok() and acc.any(|r| r.code == x.code)) acc else acc.append(x))

code : Str, I64 -> NewCoded
code = |c, n| { code: Ok(c), n }

null_code : I64 -> NewCoded
null_code = |n| { code: Err(Null), n }

code_json : NewCoded -> Str
code_json = |c| json({ code: c.code, n: c.n })

## 25 codes there (`k1`, `k3`, .. `k49`), and 50 rows in a shuffled order
## (`k(17 j mod 50 + 1)`): half of them conflict.
odd_codes : List(NewCoded)
odd_codes = Iter.fold(U64.to(0, 24), [], |acc, i| acc.append(code("k${(2 * i + 1).to_str()}", 0)))

shuffled_codes : List(NewCoded)
shuffled_codes = Iter.fold(U64.to(0, 49), [], |acc, j| acc.append(code("k${((17 * j) % 50 + 1).to_str()}", 1000 + j.to_i64_wrap())))

## The rows the upsert returns, in input order: the patched row where the code was there.
upsert_returned : List(NewCoded), List(NewCoded) -> List(NewCoded)
upsert_returned = |rows, news| news.map(
	|x| match rows.find_first(|r| r.code == x.code) {
		Ok(old) => { ..old, n: old.n + x.n }
		Err(_) => x
	},
)

CodeCase : { c : C, fails : Bool }

code_case : Str, { pg : List(R), lite : List(R), duck : List(R) }, List(NewCoded) -> C
code_case = |name, writes, rows| {
	name,
	shape: "upsert_keys",
	tables: "codes",
	on: ["postgres", "sqlite", "duckdb"],
	writes,
	returning: Err(None),
	ordered: Bool.False,
	check: { pg: pg(q_check_codes({})), lite: lite(q_check_codes({})), duck: duck(q_check_codes({})) },
	want: rows.map(code_json),
}

repeated : List(NewCoded)
repeated = [code("a", 1), null_code(2), code("b", 3), code("a", 4)]

nulls : List(NewCoded)
nulls = [null_code(1), null_code(2), code("a", 3), null_code(4)]

distinct : List(NewCoded)
distinct = [code("b", 10), code("c", 3), null_code(7), code("a", 5)]

## With 7 placeholders a statement, 5 rows of 2 values are two statements
## (3 rows, 2 rows): `b` is in both (03 R167).
split_repeated : List(NewCoded)
split_repeated = [code("b", 1), code("c", 2), code("d", 3), code("a", 4), code("b", 5)]

## Two shapes (`score` left out in the second), `zed` in both.
shapes_repeated : List(NewMember)
shapes_repeated = [{ name: "zed", score: 1, kind: Admin, lead: Err(Null) }, { name: "zed", kind: Member, lead: Ok(1) }]

## A rendered upsert of literal rows by `name` (03 R176): a row without
## `score` is a second shape, so two statements on SQLite.
shapes_upsert : List(NewMember) -> Ast.Stmt
shapes_upsert = |news| {
	score = |n| match n.?score {
		Ok(v) => lit_int(v)
		Err(_) => Default
	}
	sets = [
		{ column: "lead", value: Column({ source: "excluded", name: "lead" }) },
		{ column: "score", value: Arith({ op: Add, left: Column({ source: "t1", name: "score" }), right: Column({ source: "excluded", name: "score" }) }) },
	]
	rows = news.map(|n| [Value(Literal(Text(n.name))), score(n), Value(Literal(Text(kind_text(n.kind)))), lit_opt(n.lead)])
	Insert({ ctes: [], schema: "", table: "members", alias: "t1", columns: ["name", "score", "kind", "lead"], conflict: Ok({ target: ["name"], action: Set(sets), filter: Err(None) }), returning: [], rows: Values(rows) })
}

## `zed` is new and leaves out `score`; `ann` is taken (after `zed`, as an
## upsert that updates uses up an identity number on PostgreSQL).
shapes_distinct : List(NewMember)
shapes_distinct = [{ name: "zed", kind: Member, lead: Ok(1) }, { name: "ann", score: 5, kind: Admin, lead: Err(Null) }]

split_distinct : List(NewCoded)
split_distinct = [code("b", 10), code("c", 3), code("d", 7), code("a", 5), code("e", 1)]

code_cases : List(CodeCase)
code_cases = [
	# A repeated key: an error on both engines (PostgreSQL 21000; DuckDB
	# `Unsupported` before any statement), and nothing kept.
	{ c: code_case("upsert_repeated_key", { pg: [pg(q_codes([code("a", 0)])), pg(q_code_up(repeated))], lite: [lite(q_codes([code("a", 0)])), lite(q_code_up(repeated))], duck: [duck(q_codes([code("a", 0)])), duck(q_code_up(repeated))] }, [code("a", 0)]), fails: Bool.True },
	{ c: code_case("upsert_repeated_key_returning", { pg: [pg(q_code_up_returning(repeated))], lite: [lite(q_code_up_returning(repeated))], duck: [duck(q_code_up_returning(repeated))] }, []), fails: Bool.True },
	# `NULL` keys never conflict; distinct keys: the same rows on both.
	{ c: code_case("upsert_null_keys", { pg: [pg(q_code_up(nulls))], lite: [lite(q_code_up(nulls))], duck: [duck(q_code_up(nulls))] }, code_upserted([], nulls)), fails: Bool.False },
	{ c: code_case("upsert_distinct_keys", { pg: [pg(q_codes([code("a", 1), code("b", 2)])), pg(q_code_up(distinct))], lite: [lite(q_codes([code("a", 1), code("b", 2)])), lite(q_code_up(distinct))], duck: [duck(q_codes([code("a", 1), code("b", 2)])), duck(q_code_up(distinct))] }, code_upserted([code("a", 1), code("b", 2)], distinct)), fails: Bool.False },
	# The RETURNING order of 50 shuffled rows, half of them conflicts (03 R150).
	{
		c: returning(
			code_case("upsert_returning_order", { pg: [pg(q_codes(odd_codes)), pg(q_code_up_returning(shuffled_codes))], lite: [lite(q_codes(odd_codes)), lite(q_code_up_returning(shuffled_codes))], duck: [duck(q_codes(odd_codes)), duck(q_code_up_returning(shuffled_codes))] }, code_upserted(odd_codes, shuffled_codes)),
			upsert_returned(odd_codes, shuffled_codes).map(code_json),
			Bool.True,
		),
		fails: Bool.False,
	},
	{
		c: returning(
			code_case("upsert_ignore_returning_order", { pg: [pg(q_codes(odd_codes)), pg(q_code_ignore_returning(shuffled_codes))], lite: [lite(q_codes(odd_codes)), lite(q_code_ignore_returning(shuffled_codes))], duck: [duck(q_codes(odd_codes)), duck(q_code_ignore_returning(shuffled_codes))] }, code_ignored(odd_codes, shuffled_codes)),
			shuffled_codes.drop_if(|x| odd_codes.any(|r| r.code == x.code)).map(|x| json({ code: x.code })),
			Bool.True,
		),
		fails: Bool.False,
	},
	# Rows split into two statements (03 R167): a key repeated across them is
	# refused before any statement, as in one statement; distinct keys give
	# the same rows as one statement.
	{ c: code_case("upsert_split_repeated_key", { pg: [pg(q_codes([code("a", 0)])), tiny_pg(q_code_up(split_repeated))], lite: [lite(q_codes([code("a", 0)])), tiny_lite(q_code_up(split_repeated))], duck: [duck(q_codes([code("a", 0)])), tiny_duck(q_code_up(split_repeated))] }, [code("a", 0)]), fails: Bool.True },
	# Rendered rows (03 R136, R168): the same answers as captured rows.
	{ c: code_case("upsert_rendered_repeated_key", { pg: [pg(q_codes([code("a", 0)])), pg(q_lit_repeated({}))], lite: [lite(q_codes([code("a", 0)])), lite(q_lit_repeated({}))], duck: [duck(q_codes([code("a", 0)])), duck(q_lit_repeated({}))] }, [code("a", 0)]), fails: Bool.True },
	{ c: code_case("upsert_rendered_distinct_keys", { pg: [pg(q_codes([code("a", 1), code("b", 2)])), pg(q_lit_distinct({}))], lite: [lite(q_codes([code("a", 1), code("b", 2)])), lite(q_lit_distinct({}))], duck: [duck(q_codes([code("a", 1), code("b", 2)])), duck(q_lit_distinct({}))] }, code_upserted([code("a", 1), code("b", 2)], distinct)), fails: Bool.False },
	{ c: code_case("upsert_rendered_null_keys", { pg: [pg(q_lit_nulls({}))], lite: [lite(q_lit_nulls({}))], duck: [duck(q_lit_nulls({}))] }, code_upserted([], nulls)), fails: Bool.False },
	# `insert_from` of the table into itself: every source row conflicts once.
	{ c: code_case("upsert_from_distinct_keys", { pg: [pg(q_codes([code("a", 1), code("b", 2)])), pg(q_from_codes(0))], lite: [lite(q_codes([code("a", 1), code("b", 2)])), lite(q_from_codes(0))], duck: [duck(q_codes([code("a", 1), code("b", 2)])), duck(q_from_codes(0))] }, [code("a", 2), code("b", 4)]), fails: Bool.False },
	# A rendered upsert with RETURNING on SQLite: the input order (03 R168 (3) c).
	{
		c: { ..returning(code_case("upsert_rendered_returning", { pg: [pg(q_codes([code("a", 1)])), pg(q_lit_returning({}))], lite: [lite(q_codes([code("a", 1)])), lite(q_lit_returning({}))], duck: [] }, [code("a", 6), code("b", 10)]), [code_json(code("b", 10)), code_json(code("a", 6))], Bool.True), on: ["postgres", "sqlite"] },
		fails: Bool.False,
	},
	# A captured list of two shapes with a key repeated across them (03 R167):
	# two statements on SQLite, one on PostgreSQL and DuckDB; refused on all.
	{ c: case("upsert_shapes_repeated_key", "upsert_keys", { pg: [pg(q_upsert(shapes_repeated))], lite: [lite(q_upsert(shapes_repeated))], duck: [duck(q_upsert(shapes_repeated))] }, seed_members), fails: Bool.True },
	# Rendered rows of two shapes (03 R176): one statement on PostgreSQL, as
	# before; two on SQLite, so refused before any statement, whether the keys
	# repeat or not. DuckDB refuses the form at render with its own text (the
	# R136 guard has no `DEFAULT`), so it is not a target here.
	{ c: { ..case("upsert_rendered_shapes_repeated_key", "upsert_keys", { pg: [pg(Sql.from_ast(shapes_upsert(shapes_repeated), no_read))], lite: [lite(Sql.from_ast(shapes_upsert(shapes_repeated), no_read))], duck: [] }, seed_members), on: ["postgres", "sqlite"] }, fails: Bool.True },
	{ c: { ..case("upsert_rendered_shapes_distinct_keys", "upsert_keys", { pg: [pg(Sql.from_ast(shapes_upsert(shapes_distinct), no_read))], lite: [], duck: [] }, upserted(seed_members, shapes_distinct, merged_score)), on: ["postgres"] }, fails: Bool.False },
	{ c: { ..case("upsert_rendered_shapes_refused", "upsert_keys", { pg: [], lite: [lite(Sql.from_ast(shapes_upsert(shapes_distinct), no_read))], duck: [] }, seed_members), on: ["sqlite"] }, fails: Bool.True },
	{ c: code_case("upsert_split_distinct_keys", { pg: [pg(q_codes([code("a", 1), code("b", 2)])), tiny_pg(q_code_up(split_distinct))], lite: [lite(q_codes([code("a", 1), code("b", 2)])), tiny_lite(q_code_up(split_distinct))], duck: [duck(q_codes([code("a", 1), code("b", 2)])), tiny_duck(q_code_up(split_distinct))] }, code_upserted([code("a", 1), code("b", 2)], split_distinct)), fails: Bool.False },
]

# DuckDB: a captured upsert with RETURNING is one row per step (03 R150); without, one statement.
expect (duck(q_code_up_returning(distinct)).steps ?? []).len() == 4 and (duck(q_code_up(distinct)).steps ?? []).len() == 1
expect (pg(q_code_up_returning(distinct)).steps ?? []).len() == 1
# The check runs before the split: a repeated key is refused on DuckDB, not on PostgreSQL.
expect
	match duck(q_code_up_returning(repeated)).steps {
		Err(Db(Unsupported(why))) => why == "reify: ON CONFLICT DO UPDATE would change one row twice"
		_ => Bool.False
	}
expect pg(q_code_up(repeated)).steps.is_ok()
# Rendered rows of two shapes with `DO UPDATE` (03 R176): refused on SQLite, one statement on PostgreSQL.
expect
	match lite(Sql.from_ast(shapes_upsert(shapes_distinct), no_read)).steps {
		Err(Db(Unsupported(why))) => why == "an upsert whose rows become more than one statement; give the rows as a list has no form on sqlite"
		_ => Bool.False
	}
expect (pg(Sql.from_ast(shapes_upsert(shapes_repeated), no_read)).steps ?? []).len() == 1
# PostgreSQL, rows split (03 R167): distinct keys are two statements, a repeat is refused.
expect (tiny_pg(q_code_up(split_distinct)).steps ?? []).len() == 2
expect
	match tiny_pg(q_code_up(split_repeated)).steps {
		Err(Db(Unsupported(why))) => why == "reify: ON CONFLICT DO UPDATE would change one row twice"
		_ => Bool.False
	}

# ---------------------------------------------------------------------------
# Golden SQL of each write shape, per dialect (05 §5.5: `DEFAULT` or the
# column left out, one statement per run of a shape on SQLite, `excluded`,
# `WHERE EXISTS` for a joined delete, an unaliased target for `UPDATE .. FROM`).

golden : Str, Str -> Str
golden = |name, target| match cases.find_first(|c| c.name == name) {
	Ok(c) => {
		writes = if (target == "postgres") c.writes.pg else c.writes.lite
		Str.join_with(writes.join_map(|r| (r.steps ?? []).map(|s| s.sql)), "; ")
	}
	Err(_) => "no case ${name}"
}

expect golden("insert_one", "postgres") == "INSERT INTO \"members\" AS \"t1\" (\"id\", \"kind\", \"lead\", \"name\", \"score\", \"team\") VALUES (DEFAULT, $1::TEXT, $2::BIGINT, $3::TEXT, $4::BIGINT, $5::BIGINT)"
expect golden("insert_one", "sqlite") == "INSERT INTO \"members\" AS \"t1\" (\"kind\", \"lead\", \"name\", \"score\", \"team\") VALUES (?1, ?2, ?3, ?4, ?5)"
expect golden("insert_absent_fields", "postgres") == "INSERT INTO \"members\" AS \"t1\" (\"id\", \"kind\", \"lead\", \"name\", \"score\", \"team\") VALUES (DEFAULT, $1::TEXT, $2::BIGINT, $3::TEXT, DEFAULT, DEFAULT)"
expect golden("insert_absent_fields", "sqlite") == "INSERT INTO \"members\" AS \"t1\" (\"kind\", \"lead\", \"name\") VALUES (?1, ?2, ?3)"
expect golden("insert_literal", "postgres") == "INSERT INTO \"members\" AS \"t1\" (\"id\", \"kind\", \"lead\", \"name\", \"score\", \"team\") VALUES (DEFAULT, 'Admin', NULL, 'lit', DEFAULT, 2)"
expect golden("insert_literal", "sqlite") == "INSERT INTO \"members\" AS \"t1\" (\"kind\", \"lead\", \"name\", \"team\") VALUES ('Admin', NULL, 'lit', 2)"
expect golden("insert_many_shapes", "postgres") == "INSERT INTO \"members\" AS \"t1\" (\"id\", \"kind\", \"lead\", \"name\", \"score\", \"team\") VALUES (DEFAULT, $1::TEXT, $2::BIGINT, $3::TEXT, DEFAULT, DEFAULT), (DEFAULT, $4::TEXT, $5::BIGINT, $6::TEXT, $7::BIGINT, $8::BIGINT), (DEFAULT, $9::TEXT, $10::BIGINT, $11::TEXT, DEFAULT, DEFAULT), (DEFAULT, $12::TEXT, $13::BIGINT, $14::TEXT, DEFAULT, DEFAULT), (DEFAULT, $15::TEXT, $16::BIGINT, $17::TEXT, $18::BIGINT, DEFAULT) RETURNING \"id\" AS \"id\", \"name\" AS \"name\", \"score\" AS \"score\", \"team\" AS \"team\""
expect golden("insert_many_shapes", "sqlite") == "INSERT INTO \"members\" AS \"t1\" (\"kind\", \"lead\", \"name\") VALUES (?1, ?2, ?3) RETURNING \"id\" AS \"id\", \"name\" AS \"name\", \"score\" AS \"score\", \"team\" AS \"team\"; INSERT INTO \"members\" AS \"t1\" (\"kind\", \"lead\", \"name\", \"score\", \"team\") VALUES (?1, ?2, ?3, ?4, ?5) RETURNING \"id\" AS \"id\", \"name\" AS \"name\", \"score\" AS \"score\", \"team\" AS \"team\"; INSERT INTO \"members\" AS \"t1\" (\"kind\", \"lead\", \"name\") VALUES (?1, ?2, ?3), (?4, ?5, ?6) RETURNING \"id\" AS \"id\", \"name\" AS \"name\", \"score\" AS \"score\", \"team\" AS \"team\"; INSERT INTO \"members\" AS \"t1\" (\"kind\", \"lead\", \"name\", \"score\") VALUES (?1, ?2, ?3, ?4) RETURNING \"id\" AS \"id\", \"name\" AS \"name\", \"score\" AS \"score\", \"team\" AS \"team\""
expect golden("insert_from", "postgres") == "INSERT INTO \"members\" AS \"t1\" (\"kind\", \"lead\", \"name\", \"score\") SELECT 'Member' AS \"kind\", \"t2\".\"id\" AS \"lead\", \"t2\".\"title\" AS \"name\", \"t2\".\"bonus\" AS \"score\" FROM \"teams\" AS \"t2\" WHERE ($1::BIGINT < \"t2\".\"bonus\") RETURNING \"name\" AS \"name\", \"score\" AS \"score\""
expect golden("insert_from", "sqlite") == "INSERT INTO \"members\" AS \"t1\" (\"kind\", \"lead\", \"name\", \"score\") SELECT 'Member' AS \"kind\", \"t2\".\"id\" AS \"lead\", \"t2\".\"title\" AS \"name\", \"t2\".\"bonus\" AS \"score\" FROM \"teams\" AS \"t2\" WHERE (?1 < \"t2\".\"bonus\") RETURNING \"name\" AS \"name\", \"score\" AS \"score\""
expect golden("upsert", "postgres") == "INSERT INTO \"members\" AS \"t1\" (\"id\", \"kind\", \"lead\", \"name\", \"score\", \"team\") VALUES (DEFAULT, $1::TEXT, $2::BIGINT, $3::TEXT, $4::BIGINT, $5::BIGINT), (DEFAULT, $6::TEXT, $7::BIGINT, $8::TEXT, $9::BIGINT, DEFAULT) ON CONFLICT (\"name\") DO UPDATE SET \"lead\" = \"excluded\".\"lead\", \"score\" = (\"t1\".\"score\" + \"excluded\".\"score\") RETURNING \"name\" AS \"name\", \"score\" AS \"score\""
expect golden("upsert", "sqlite") == "INSERT INTO \"members\" AS \"t1\" (\"kind\", \"lead\", \"name\", \"score\", \"team\") VALUES (?1, ?2, ?3, ?4, ?5) ON CONFLICT (\"name\") DO UPDATE SET \"lead\" = \"excluded\".\"lead\", \"score\" = (\"t1\".\"score\" + \"excluded\".\"score\") RETURNING \"name\" AS \"name\", \"score\" AS \"score\"; INSERT INTO \"members\" AS \"t1\" (\"kind\", \"lead\", \"name\", \"score\") VALUES (?1, ?2, ?3, ?4) ON CONFLICT (\"name\") DO UPDATE SET \"lead\" = \"excluded\".\"lead\", \"score\" = (\"t1\".\"score\" + \"excluded\".\"score\") RETURNING \"name\" AS \"name\", \"score\" AS \"score\""
expect golden("upsert_ignore", "postgres") == "INSERT INTO \"members\" AS \"t1\" (\"id\", \"kind\", \"lead\", \"name\", \"score\", \"team\") VALUES (DEFAULT, $1::TEXT, $2::BIGINT, $3::TEXT, $4::BIGINT, $5::BIGINT), (DEFAULT, $6::TEXT, $7::BIGINT, $8::TEXT, DEFAULT, DEFAULT) ON CONFLICT (\"name\") DO NOTHING RETURNING \"name\" AS \"name\""
expect golden("upsert_ignore", "sqlite") == "INSERT INTO \"members\" AS \"t1\" (\"kind\", \"lead\", \"name\", \"score\", \"team\") VALUES (?1, ?2, ?3, ?4, ?5) ON CONFLICT (\"name\") DO NOTHING RETURNING \"name\" AS \"name\"; INSERT INTO \"members\" AS \"t1\" (\"kind\", \"lead\", \"name\") VALUES (?1, ?2, ?3) ON CONFLICT (\"name\") DO NOTHING RETURNING \"name\" AS \"name\""
expect golden("update_captures", "postgres") == "UPDATE \"members\" AS \"t1\" SET \"kind\" = 'Admin', \"name\" = $1::TEXT WHERE (\"t1\".\"id\" = $2::BIGINT)"
expect golden("update_captures", "sqlite") == "UPDATE \"members\" AS \"t1\" SET \"kind\" = 'Admin', \"name\" = ?1 WHERE (\"t1\".\"id\" = ?2)"
expect golden("update_optional_absent", "postgres") == "UPDATE \"members\" AS \"t1\" SET \"team\" = NULL WHERE (2 < \"t1\".\"score\")"
expect golden("update_optional_absent", "sqlite") == "UPDATE \"members\" AS \"t1\" SET \"team\" = NULL WHERE (2 < \"t1\".\"score\")"
expect golden("update_branch_around_row", "postgres") == "UPDATE \"members\" AS \"t1\" SET \"score\" = CASE WHEN (2 < \"t1\".\"score\") THEN 100 ELSE \"t1\".\"score\" END WHERE TRUE"
expect golden("update_branch_around_row", "sqlite") == "UPDATE \"members\" AS \"t1\" SET \"score\" = CASE WHEN (2 < \"t1\".\"score\") THEN 100 ELSE \"t1\".\"score\" END WHERE 1"
expect golden("update_from", "postgres") == "UPDATE \"members\" SET \"score\" = (\"members\".\"score\" + \"t2\".\"bonus\") FROM \"teams\" AS \"t2\" WHERE (\"members\".\"team\" = \"t2\".\"id\") RETURNING \"members\".\"id\" AS \"id\", \"members\".\"score\" AS \"score\""
expect golden("update_from", "sqlite") == "UPDATE \"members\" SET \"score\" = (\"members\".\"score\" + \"t2\".\"bonus\") FROM \"teams\" AS \"t2\" WHERE (\"members\".\"team\" = \"t2\".\"id\") RETURNING \"members\".\"id\" AS \"id\", \"members\".\"score\" AS \"score\""
expect golden("delete", "postgres") == "DELETE FROM \"members\" AS \"t1\" WHERE ($1::BIGINT < \"t1\".\"score\") RETURNING \"id\" AS \"id\", \"name\" AS \"name\""
expect golden("delete", "sqlite") == "DELETE FROM \"members\" AS \"t1\" WHERE (?1 < \"t1\".\"score\") RETURNING \"id\" AS \"id\", \"name\" AS \"name\""
expect golden("delete_using", "postgres") == "DELETE FROM \"members\" AS \"t1\" WHERE EXISTS (SELECT 1 FROM \"teams\" AS \"t2\" WHERE ((\"t1\".\"team\" = \"t2\".\"id\") AND (\"t2\".\"title\" = $1::TEXT)))"
expect golden("delete_using", "sqlite") == "DELETE FROM \"members\" AS \"t1\" WHERE EXISTS (SELECT 1 FROM \"teams\" AS \"t2\" WHERE ((\"t1\".\"team\" = \"t2\".\"id\") AND (\"t2\".\"title\" = ?1)))"
expect golden("max_params_over_limit", "postgres") == "INSERT INTO \"pairs\" AS \"t1\" (\"a\", \"b\") VALUES ($1::BIGINT, $2::BIGINT), ($3::BIGINT, $4::BIGINT), ($5::BIGINT, $6::BIGINT); INSERT INTO \"pairs\" AS \"t1\" (\"a\", \"b\") VALUES ($1::BIGINT, $2::BIGINT)"
expect golden("max_params_over_limit", "sqlite") == "INSERT INTO \"pairs\" AS \"t1\" (\"a\", \"b\") VALUES (?1, ?2), (?3, ?4), (?5, ?6); INSERT INTO \"pairs\" AS \"t1\" (\"a\", \"b\") VALUES (?1, ?2)"

# No statement of the 7-placeholder dialects has more than 7 placeholders.
expect cases.all(
	|c| (c.writes.pg.concat(c.writes.lite)).all(
		|r| match r.params {
			Ok(steps) => c.shape != "max_params" or steps.all(|ps| ps.len() <= 7)
			Err(_) => Bool.False
		},
	),
)

# ---------------------------------------------------------------------------
# Refactor tests (05 §13): spellings of one Roc meaning give one SQL text and
# the same values.

same : R, R -> Bool
same = |a, b| match (a.steps, b.steps, a.params, b.params) {
	(Ok(x), Ok(y), Ok(p), Ok(q)) => x.map(|s| s.sql) == y.map(|s| s.sql) and p == q
	_ => Bool.False
}

# One row inserted, or a list of one row.
expect same(pg(q_insert(new_ann)), pg(q_many([new_ann]))) and same(lite(q_insert(new_bare)), lite(q_many([new_bare])))

# A named patch, and the same lambda inline.
r_inline = |t| Sql.update(members({}), |m| m.?team == Ok(t), |m| { ..m, score: m.score + 1 }).ready()
expect same(pg(q_update(1)), pg(r_inline(1))) and same(lite(q_update(1)), lite(r_inline(1)))

# Two record updates in a row, and one; a field set to itself is not written.
r_nested = |id, n| Sql.update(members({}), |m| m.id == id, |m| { ..{ ..m, name: n }, kind: Admin }).ready()

r_itself = |id, n| Sql.update(members({}), |m| m.id == id, |m| { ..m, name: n, kind: Admin, score: m.score }).ready()
expect same(pg(q_update_capture(3, "x")), pg(r_nested(3, "x"))) and same(lite(q_update_capture(3, "x")), lite(r_itself(3, "x")))

# `a > b` and `b < a` in a delete.
r_lt = |min| Sql.delete(members({}), |m| min < m.score).returning(|m| { id: m.id, name: m.name }).ready()
expect same(pg(q_delete(5)), pg(r_lt(5))) and same(lite(q_delete(5)), lite(r_lt(5)))

# A conflict key as a column, or as a one-field record of it.
r_key = |ns| member_new({}).insert_many(ns).on_conflict_ignore(|m| { name: m.name }).returning(|m| { name: m.name }).ready()
expect same(pg(q_upsert_ignore([new_ann])), pg(r_key([new_ann]))) and same(lite(q_upsert_ignore([new_ann])), lite(r_key([new_ann])))

# ---------------------------------------------------------------------------
# MySQL 8.4 (12.3): no RETURNING, so the cases read the table only; the upsert
# is `on_duplicate_key`, which fires on any unique key (19 §8.1, DOC31).

my : Sql.Prepared(My, out) -> R
my = |p| { steps: p.to_sql(), params: p.params() }

tiny_my : Sql.Prepared(TMy, out) -> R
tiny_my = |p| { steps: p.to_sql(), params: p.params() }

## A MySQL case: its tables, writes, the check query and the rows it reads.
M : { name : Str, shape : Str, tables : Str, writes : List(R), check : R, want : List(Str) }

my_case : Str, Str, List(R), List(Member) -> M
my_case = |name, shape, writes, rows| { name, shape, tables: "members", writes, check: my(q_check({})), want: table(rows) }

my_stamp_case : Str, List(R), List(Stamp) -> M
my_stamp_case = |name, writes, rows| { name, shape: "column_types", tables: "stamps", writes, check: my(q_check_stamps(probe_day, probe_clock, probe_at, key1)), want: stamp_table(rows) }

my_pair_case : Str, U64 -> M
my_pair_case = |name, n| {
	ps = pairs_of(n)
	{ name, shape: "max_params", tables: "members", writes: [tiny_my(q_pairs(ps))], check: my(q_check_pairs({})), want: [json({ n: ps.len(), sum_a: ps.map(|p| p.a).sum(), sum_b: ps.map(|p| p.b).sum() })] }
}

q_from_plain = |min| member_new({}).insert_from(Sql.from(teams({})).filter(|t| t.bonus > min).select(from_team)).ready()

q_duplicate = |ns| member_new({}).insert_many(ns).on_duplicate_key(merged_score).ready()

## A new row with a taken id and a free name: the update fires on the
## primary key, not only on `name` (DOC31).
taken_id : NewMember
taken_id = { id: 1, name: "new", score: 4, kind: Member, lead: Ok(5) }

q_update_capped_plain = |{}| Sql.update(members({}), |_| Bool.True, capped).ready()

q_update_from_plain = |{}| Sql.update_from(members({}), teams({}), on_team, with_bonus).ready()

q_delete_plain = |min| Sql.delete(members({}), |m| m.score > min).ready()

q_redate_duplicate = |ns, d| stamp_new({}).insert_many(ns).on_duplicate_key(|old, _new| redated(old, d)).ready()

bob50 : NewMember
bob50 = { name: "bob", score: 50, kind: Admin, lead: Ok(9) }

my_cases : List(M)
my_cases = [
	my_case("insert_one", "insert", [my(q_insert(new_ann))], inserted(seed_members, [new_ann])),
	my_case("insert_absent_fields", "insert", [my(q_insert(new_bare))], inserted(seed_members, [new_bare])),
	my_case("insert_literal", "insert", [my(q_literal({}))], inserted(seed_members, [{ name: "lit", team: 2, kind: Admin, lead: Err(Null) }])),
	my_case("insert_many_same_shape", "insert_many", [my(q_many(new_same))], inserted(seed_members, new_same)),
	my_case("insert_many_shapes", "insert_many", [my(q_many(new_mixed))], inserted(seed_members, new_mixed)),
	my_case("insert_many_empty", "insert_many", [my(q_many([]))], seed_members),
	my_case("insert_from", "insert_from", [my(q_from_plain(6))], inserted(seed_members, seed_teams.keep_if(|t| t.bonus > 6).map(from_team))),
	my_case("on_duplicate_key", "upsert", [my(q_duplicate([new_ann, bob50]))], upserted(seed_members, [new_ann, bob50], merged_score)),
	my_case("on_duplicate_key_any_unique", "upsert", [my(q_duplicate([taken_id]))], seed_members.map(|m| if (m.id == 1) merged_score(m, stored(taken_id, 1)) else m)),
	my_case("update", "update", [my(q_update(1))], seed_members.map(|m| if (is_team(m, 1)) bump(m) else m)),
	my_case("update_captures", "update", [my(q_update_capture(3, "cee"))], seed_members.map(|m| if (m.id == 3) renamed(m, "cee") else m)),
	my_case("update_optional_set", "update", [my(q_update_move(7))], seed_members.map(|m| if (high(m)) moved(m, 7) else m)),
	my_case("update_optional_absent", "update", [my(q_update_teamless({}))], seed_members.map(|m| if (high(m)) teamless(m) else m)),
	my_case("update_nullable", "update", [my(q_update_unled({}))], seed_members.map(|m| if (m.lead.is_ok()) unled(m) else m)),
	my_case("update_branch_in_field", "update", [my(q_update_capped_plain({}))], seed_members.map(capped)),
	my_case("update_branch_around_row", "update", [my(q_update_admins({}))], seed_members.map(admins_reset)),
	my_case("update_from", "update_from", [my(q_update_from_plain({}))], updated_from(seed_members, seed_teams, on_team, with_bonus)),
	my_case("delete", "delete", [my(q_delete_plain(5))], seed_members.drop_if(|m| m.score > 5)),
	my_case("delete_using", "delete_using", [my(q_delete_using("red"))], seed_members.drop_if(|m| seed_teams.any(|t| on_team(m, t) and t.title == "red"))),
	my_pair_case("max_params_at_limit", 3),
	my_pair_case("max_params_over_limit", 4),
	my_pair_case("max_params_three_statements", 7),
	my_case("max_params_shapes", "max_params", [tiny_my(q_many(new_mixed))], inserted(seed_members, new_mixed)),
	my_stamp_case("insert_column_types", [my(q_stamps(new_stamps))], stamped(new_stamps)),
	my_stamp_case("update_captured_uuid", [my(q_stamps(new_stamps)), my(q_rekey(2, uuid("12345678-9abc-4def-8123-456789abcdef")))], stamped(new_stamps).map(|t| if (t.id == 2) rekeyed(t, uuid("12345678-9abc-4def-8123-456789abcdef")) else t)),
	my_stamp_case("delete_captured_date", [my(q_stamps(new_stamps)), my(q_before(leap))], stamped(new_stamps).drop_if(|t| t.day < leap)),
	my_stamp_case("on_duplicate_key_captured_date", [my(q_stamps(new_stamps)), my(q_redate_duplicate([again], date(2001, 2, 3)))], stamped(new_stamps).map(|t| if (t.key == key1) redated(t, date(2001, 2, 3)) else t)),
	{ name: "insert_json", shape: "column_types", tables: "docs", writes: [my(q_docs([{ doc: Sql.JsonOf.of(body1) }, { doc: Sql.JsonOf.of(body2) }]))], check: my(q_check_docs({})), want: [doc_text(1, body1), doc_text(2, body2)] },
]

my_golden : Str -> Str
my_golden = |name| match my_cases.find_first(|c| c.name == name) {
	Ok(c) => Str.join_with(c.writes.join_map(|r| (r.steps ?? []).map(|s| s.sql)), "; ")
	Err(_) => "no case ${name}"
}

# The upsert: `VALUES .. AS new`, the row there by the table's name (19 §4).
expect my_golden("on_duplicate_key") == "INSERT INTO `members` (`id`, `kind`, `lead`, `name`, `score`, `team`) VALUES (DEFAULT, ?, ?, ?, ?, ?), (DEFAULT, ?, ?, ?, ?, DEFAULT) AS `new` ON DUPLICATE KEY UPDATE `lead` = `new`.`lead`, `score` = (`members`.`score` + `new`.`score`)"
# A joined update names both tables after UPDATE.
expect my_golden("update_from") == "UPDATE `members`, `teams` AS `t2` SET `members`.`score` = (`members`.`score` + `t2`.`bonus`) WHERE (`members`.`team` = `t2`.`id`)"
# No statement of the 7-placeholder MySQL dialect has more than 7 placeholders.
expect my_cases.all(|c| c.shape != "max_params" or c.writes.all(|r| (r.params ?? []).all(|ps| ps.len() <= 7)))

# ---------------------------------------------------------------------------
# SQL Server 2022 (12.4): `OUTPUT` for RETURNING, `MERGE .. WITH (HOLDLOCK)`
# for an upsert (19 G27, G29). A captured upsert writes its rows as the
# `MERGE` source (`Batch` layout `Source`, 20 Q-12.4.1); an insert with
# RETURNING is one row per step, so its rows come back in input order (03 R145).

ms : Sql.Prepared(Ms, out) -> R
ms = |p| { steps: p.to_sql(), params: p.params() }

tiny_ms : Sql.Prepared(TMs, out) -> R
tiny_ms = |p| { steps: p.to_sql(), params: p.params() }

## A SQL Server case: the rows the last write returns, and whether it must fail.
MsCase : { m : M, returned : Try(List(Str), [None]), ordered : Bool, fails : Bool }

ms_case : Str, Str, List(R), List(Member) -> MsCase
ms_case = |name, shape, writes, rows| { m: { name, shape, tables: "members", writes, check: ms(q_check({})), want: table(rows) }, returned: Err(None), ordered: Bool.False, fails: Bool.False }

ms_stamp_case : Str, List(R), List(Stamp) -> MsCase
ms_stamp_case = |name, writes, rows| { m: { name, shape: "column_types", tables: "stamps", writes, check: ms(q_check_stamps(probe_day, probe_clock, probe_at, key1)), want: stamp_table(rows) }, returned: Err(None), ordered: Bool.False, fails: Bool.False }

ms_code_case : Str, List(R), List(NewCoded) -> MsCase
ms_code_case = |name, writes, rows| { m: { name, shape: "upsert_keys", tables: "codes", writes, check: ms(q_check_codes({})), want: rows.map(code_json) }, returned: Err(None), ordered: Bool.False, fails: Bool.False }

ms_pair_case : Str, U64 -> MsCase
ms_pair_case = |name, n| {
	ps = pairs_of(n)
	{ m: { name, shape: "max_params", tables: "members", writes: [tiny_ms(q_pairs(ps))], check: ms(q_check_pairs({})), want: [json({ n: ps.len(), sum_a: ps.map(|p| p.a).sum(), sum_b: ps.map(|p| p.b).sum() })] }, returned: Err(None), ordered: Bool.False, fails: Bool.False }
}

## The same on the SQL Server type itself (2,098 placeholders, 1,000 rows a
## statement, 03 R184).
ms_rows_case : Str, U64 -> MsCase
ms_rows_case = |name, n| {
	ps = pairs_of(n)
	{ m: { name, shape: "max_rows", tables: "members", writes: [ms(q_pairs(ps))], check: ms(q_check_pairs({})), want: [json({ n: ps.len(), sum_a: ps.map(|p| p.a).sum(), sum_b: ps.map(|p| p.b).sum() })] }, returned: Err(None), ordered: Bool.False, fails: Bool.False }
}

## `n` distinct codes `k1` .. `kn`, then `k1` again (a key repeated across the
## split of 03 R184 and R167).
codes_repeated_at_end : U64 -> List(NewCoded)
codes_repeated_at_end = |n| Iter.fold(U64.to(1, n), [], |acc, i| acc.append(code("k${i.to_str()}", i.to_i64_wrap()))).append(code("k1", 0))

ms_returning : MsCase, List(Str), Bool -> MsCase
ms_returning = |c, rows, ordered| { ..c, returned: Ok(rows), ordered }

ms_fails : MsCase -> MsCase
ms_fails = |c| { ..c, fails: Bool.True }

## A rendered insert of literal rows with RETURNING (03 R145): one row per step.
q_lit_many_returning = |{}| member_new({}).insert_many([{ name: "r1", team: 1, score: 1, kind: Member, lead: Err(Null) }, { name: "r2", team: 2, score: 4, kind: Admin, lead: Ok(1) }, { name: "r3", team: 3, score: 0, kind: Admin, lead: Err(Null) }]).returning(|m| { id: m.id, name: m.name }).ready()

lit_many : List(NewMember)
lit_many = [{ name: "r1", team: 1, score: 1, kind: Member, lead: Err(Null) }, { name: "r2", team: 2, score: 4, kind: Admin, lead: Ok(1) }, { name: "r3", team: 3, score: 0, kind: Admin, lead: Err(Null) }]

## The stamp upsert with RETURNING: one row per step (03 R150).
q_redate_returning = |ns, d| stamp_new({}).insert_many(ns).on_conflict(|t| t.key, |old, _new| redated(old, d)).returning(|t| { id: t.id }).ready()

ms_cases : List(MsCase)
ms_cases = [
	ms_case("insert_one", "insert", [ms(q_insert(new_ann))], inserted(seed_members, [new_ann])),
	ms_case("insert_absent_fields", "insert", [ms(q_insert(new_bare))], inserted(seed_members, [new_bare])),
	ms_case("insert_literal", "insert", [ms(q_literal({}))], inserted(seed_members, [{ name: "lit", team: 2, kind: Admin, lead: Err(Null) }])),
	ms_returning(ms_case("insert_returning", "returning", [ms(q_insert_returning(new_bare))], inserted(seed_members, [new_bare])), just_inserted(seed_members, [new_bare]).map(|m| json({ id: m.id, name: m.name, score: m.score })), Bool.True),
	ms_returning(ms_case("insert_returning_one", "returning", [ms(q_insert_returning_one(new_bare))], inserted(seed_members, [new_bare])), just_inserted(seed_members, [new_bare]).map(|m| json({ id: m.id, name: m.name, score: m.score })), Bool.True),
	ms_case("insert_many_same_shape", "insert_many", [ms(q_many(new_same))], inserted(seed_members, new_same)),
	# A captured list with RETURNING: one row per step, so the input order (03 R145).
	ms_returning(ms_case("insert_many_shapes", "insert_many", [ms(q_many_returning(new_mixed))], inserted(seed_members, new_mixed)), just_inserted(seed_members, new_mixed).map(|m| json({ id: m.id, name: m.name, team: Sql.null(m.?team), score: m.score })), Bool.True),
	ms_returning(ms_case("insert_many_rendered_returning", "insert_many", [ms(q_lit_many_returning({}))], inserted(seed_members, lit_many)), just_inserted(seed_members, lit_many).map(|m| json({ id: m.id, name: m.name })), Bool.True),
	ms_case("insert_many_empty", "insert_many", [ms(q_many([]))], seed_members),
	ms_returning(ms_case("insert_from", "insert_from", [ms(q_from(6))], inserted(seed_members, seed_teams.keep_if(|t| t.bonus > 6).map(from_team))), seed_teams.keep_if(|t| t.bonus > 6).map(|t| json({ name: t.title, score: t.bonus })), Bool.False),
	ms_case("update", "update", [ms(q_update(1))], seed_members.map(|m| if (is_team(m, 1)) bump(m) else m)),
	ms_case("update_captures", "update", [ms(q_update_capture(3, "cee"))], seed_members.map(|m| if (m.id == 3) renamed(m, "cee") else m)),
	ms_case("update_optional_set", "update", [ms(q_update_move(7))], seed_members.map(|m| if (high(m)) moved(m, 7) else m)),
	ms_case("update_optional_absent", "update", [ms(q_update_teamless({}))], seed_members.map(|m| if (high(m)) teamless(m) else m)),
	ms_case("update_nullable", "update", [ms(q_update_unled({}))], seed_members.map(|m| if (m.lead.is_ok()) unled(m) else m)),
	ms_returning(ms_case("update_branch_in_field", "update", [ms(q_update_capped({}))], seed_members.map(capped)), seed_members.map(capped).map(|m| json({ id: m.id, score: m.score })), Bool.False),
	ms_case("update_branch_around_row", "update", [ms(q_update_admins({}))], seed_members.map(admins_reset)),
	ms_returning(
		ms_case("update_from", "update_from", [ms(q_update_from({}))], updated_from(seed_members, seed_teams, on_team, with_bonus)),
		seed_members.keep_if(|m| seed_teams.any(|t| on_team(m, t))).map(|m| updated_from([m], seed_teams, on_team, with_bonus)).join_map(|xs| xs).map(|m| json({ id: m.id, score: m.score })),
		Bool.False,
	),
	ms_returning(ms_case("delete", "delete", [ms(q_delete(5))], seed_members.drop_if(|m| m.score > 5)), seed_members.keep_if(|m| m.score > 5).map(|m| json({ id: m.id, name: m.name })), Bool.False),
	ms_case("delete_using", "delete_using", [ms(q_delete_using("red"))], seed_members.drop_if(|m| seed_teams.any(|t| on_team(m, t) and t.title == "red"))),
	ms_pair_case("max_params_at_limit", 3),
	ms_pair_case("max_params_over_limit", 4),
	ms_pair_case("max_params_three_statements", 7),
	ms_case("max_params_shapes", "max_params", [tiny_ms(q_many(new_mixed))], inserted(seed_members, new_mixed)),
	# 03 R184: 1,500 captured rows of two columns are two statements of 1,000
	# and 500 rows (10738 above 1,000); a captured upsert of 1,500 rows with a
	# key repeated across the split is refused before any statement (R167).
	ms_rows_case("max_rows_insert_1500", 1500),
	ms_fails(ms_code_case("max_rows_upsert_split_repeated_key", [ms(q_codes([code("a", 0)])), ms(q_code_up(codes_repeated_at_end(1499)))], [code("a", 0)])),
	# Bound dates, times, timestamps and UUIDs (03 R157).
	ms_stamp_case("insert_column_types", [ms(q_stamps(new_stamps))], stamped(new_stamps)),
	ms_stamp_case("update_captured_uuid", [ms(q_stamps(new_stamps)), ms(q_rekey(2, uuid("12345678-9abc-4def-8123-456789abcdef")))], stamped(new_stamps).map(|t| if (t.id == 2) rekeyed(t, uuid("12345678-9abc-4def-8123-456789abcdef")) else t)),
	ms_stamp_case("delete_captured_date", [ms(q_stamps(new_stamps)), ms(q_before(leap))], stamped(new_stamps).drop_if(|t| t.day < leap)),
	# A captured MERGE keyed by a UUID, the patch a captured date.
	ms_stamp_case("upsert_captured_date", [ms(q_stamps(new_stamps)), ms(q_redate([again], date(2001, 2, 3)))], stamped(new_stamps).map(|t| if (t.key == key1) redated(t, date(2001, 2, 3)) else t)),
	ms_returning(
		ms_stamp_case("upsert_captured_date_returning", [ms(q_stamps(new_stamps)), ms(q_redate_returning([again], date(2001, 2, 3)))], stamped(new_stamps).map(|t| if (t.key == key1) redated(t, date(2001, 2, 3)) else t)),
		[json({ id: 1 })],
		Bool.True,
	),
	{ m: { name: "insert_json", shape: "column_types", tables: "docs", writes: [ms(q_docs([{ doc: Sql.JsonOf.of(body1) }, { doc: Sql.JsonOf.of(body2) }]))], check: ms(q_check_docs({})), want: [doc_text(1, body1), doc_text(2, body2)] }, returned: Err(None), ordered: Bool.False, fails: Bool.False },
	# Captured upserts (03 R136, R147, R166, R167, R172): a repeated key fails
	# on the engine (8672 or 2627) or before it, and nothing is kept.
	ms_fails(ms_code_case("upsert_repeated_key", [ms(q_codes([code("a", 0)])), ms(q_code_up(repeated))], [code("a", 0)])),
	ms_fails(ms_code_case("upsert_repeated_key_returning", [ms(q_code_up_returning(repeated))], [])),
	ms_code_case("upsert_distinct_keys", [ms(q_codes([code("a", 1), code("b", 2)])), ms(q_code_up(distinct))], code_upserted([code("a", 1), code("b", 2)], distinct)),
	# 50 shuffled rows, half of them conflicts, returned in input order (03 R172).
	ms_returning(ms_code_case("upsert_returning_order", [ms(q_codes(odd_codes)), ms(q_code_up_returning(shuffled_codes))], code_upserted(odd_codes, shuffled_codes)), upsert_returned(odd_codes, shuffled_codes).map(code_json), Bool.True),
	ms_returning(
		ms_code_case("upsert_ignore_returning_order", [ms(q_codes(odd_codes)), ms(q_code_ignore_returning(shuffled_codes))], code_ignored(odd_codes, shuffled_codes)),
		shuffled_codes.drop_if(|x| odd_codes.any(|r| r.code == x.code)).map(|x| json({ code: x.code })),
		Bool.True,
	),
	# Rows split into two statements (03 R167): a key repeated across them is refused before any statement.
	ms_fails(ms_code_case("upsert_split_repeated_key", [ms(q_codes([code("a", 0)])), tiny_ms(q_code_up(split_repeated))], [code("a", 0)])),
	ms_code_case("upsert_split_distinct_keys", [ms(q_codes([code("a", 1), code("b", 2)])), tiny_ms(q_code_up(split_distinct))], code_upserted([code("a", 1), code("b", 2)], split_distinct)),
	ms_fails(ms_code_case("upsert_rendered_repeated_key", [ms(q_codes([code("a", 0)])), ms(q_lit_repeated({}))], [code("a", 0)])),
	ms_code_case("upsert_rendered_distinct_keys", [ms(q_codes([code("a", 1), code("b", 2)])), ms(q_lit_distinct({}))], code_upserted([code("a", 1), code("b", 2)], distinct)),
	ms_code_case("upsert_from_distinct_keys", [ms(q_codes([code("a", 1), code("b", 2)])), ms(q_from_codes(0))], [code("a", 2), code("b", 4)]),
]

ms_golden : Str -> Str
ms_golden = |name| match ms_cases.find_first(|c| c.m.name == name) {
	Ok(c) => Str.join_with(c.m.writes.join_map(|r| (r.steps ?? []).map(|s| s.sql)), "; ")
	Err(_) => "no case ${name}"
}

# A captured upsert: the rows are the MERGE source (Batch layout `Source`, 20 Q-12.4.1).
expect ms_golden("upsert_distinct_keys").ends_with("; MERGE INTO [codes] WITH (HOLDLOCK) AS [t1] USING (VALUES (@p1 COLLATE Latin1_General_100_BIN2, @p2), (@p3 COLLATE Latin1_General_100_BIN2, @p4), (@p5 COLLATE Latin1_General_100_BIN2, @p6), (@p7 COLLATE Latin1_General_100_BIN2, @p8)) AS [reify_src] ([code], [n]) ON ([t1].[code] = [reify_src].[code]) WHEN MATCHED THEN UPDATE SET [n] = ([t1].[n] + [reify_src].[n]) WHEN NOT MATCHED THEN INSERT ([code], [n]) VALUES ([reify_src].[code], [reify_src].[n]);")
# A captured insert with RETURNING: `OUTPUT` between the columns and `VALUES` (Batch layout `Output`), one row per step.
expect ms_golden("insert_returning") == "INSERT INTO [members] ([id], [kind], [lead], [name], [score], [team]) OUTPUT INSERTED.[id] AS [id], INSERTED.[name] AS [name], INSERTED.[score] AS [score] VALUES (DEFAULT, @p1 COLLATE Latin1_General_100_BIN2, @p2, @p3 COLLATE Latin1_General_100_BIN2, DEFAULT, DEFAULT)"
expect (ms(q_code_up_returning(distinct)).steps ?? []).len() == 4 and (ms(q_code_up(distinct)).steps ?? []).len() == 1
# The refusals of a captured upsert with a `?:` field and of a rendered upsert of
# several rows with RETURNING stop the build: tests/must-not-compile/mssql_upsert_optional.roc
# and mssql_upsert_rendered_returning.roc.
expect ms_golden("update_from") == "UPDATE [members] SET [score] = ([members].[score] + [t2].[bonus]) OUTPUT INSERTED.[id] AS [id], INSERTED.[score] AS [score] FROM [members] AS [members], [teams] AS [t2] WHERE ([members].[team] = [t2].[id])"
# 03 R184: the 1,500 pairs are two statements, of 1,000 and 500 rows.
expect
	match ms_cases.find_first(|c| c.m.name == "max_rows_insert_1500") {
		Ok(c) => c.m.writes.join_map(|r| (r.params ?? []).map(|ps| ps.len())) == [2000, 1000]
		Err(_) => Bool.False
	}
expect ms_cases.all(|c| c.m.shape != "max_params" or c.m.writes.all(|r| (r.params ?? []).all(|ps| ps.len() <= 7)))

# ---------------------------------------------------------------------------
# Output.

js : Str -> Str
js = |s| {
	escaped = s.replace_each("\\", "\\\\").replace_each("\"", "\\\"").replace_each("\n", "\\n").replace_each("\t", "\\t")
	"\"${escaped}\""
}

json_list : List(Str) -> Str
json_list = |xs| "[${Str.join_with(xs, ",")}]"

param_json : Dialect.Param -> Str
param_json = |p| match p {
	Null => "null"
	Bool(b) => if (b) "true" else "false"
	Int(n) => n.to_str()
	Real(f) => "{\"float\":${f.to_str()}}"
	Text(s) => js(s)
	Bytes(bs) => "{\"bytes\":${json_list(bs.map(|b| b.to_str()))}}"
	Typed(t) => js(t.text)
}

## The steps of a statement with their bound values, or a render error.
steps_json : R -> Str
steps_json = |r| match (r.steps, r.params) {
	(Ok(steps), Ok(params)) => json_list(steps.map_with_index(|s, i| "{\"sql\":${js(s.sql)},\"params\":${json_list((params.get(i) ?? []).map(param_json))}}"))
	(Err(Db(e)), _) | (_, Err(Db(e))) => json_list(["{\"sql\":${js("RENDER ERROR: ${Str.inspect(e)}")},\"params\":[]}"])
}

line : C, Str, Bool -> Str
line = |c, target, fails| {
	writes = if (target == "postgres") c.writes.pg else if (target == "duckdb") c.writes.duck else c.writes.lite
	check = if (target == "postgres") c.check.pg else if (target == "duckdb") c.check.duck else c.check.lite
	line_of({ name: c.name, shape: c.shape, tables: c.tables, writes, check, want: c.want }, target, c.returning, c.ordered, fails)
}

line_of : M, Str, Try(List(Str), [None]), Bool, Bool -> Str
line_of = |c, target, returned, ordered, fails| case_line({
	name: c.name,
	shape: c.shape,
	target,
	setup: setup(target, c.tables),
	seed: if (c.tables == "members") seed(target) else [],
	writes: c.writes,
	returning: returned,
	ordered,
	check: c.check,
	want: c.want,
	fails,
})

## One line of tests/writes.py: a case of this file on one target, or a case
## of tests/writes/SecondCases.roc as it is.
case_line : SecondCases.Case -> Str
case_line = |c| {
	fields = [
		"\"case\":${js(c.name)}",
		"\"shape\":${js(c.shape)}",
		"\"target\":${js(c.target)}",
		"\"setup\":${json_list(c.setup.map(js))}",
		"\"seed\":${json_list(c.seed.map(js))}",
		"\"writes\":${json_list(c.writes.map(steps_json))}",
		"\"returning\":${
			match c.returning {
				Ok(rows) => json_list(rows)
				Err(_) => "null"
			}
		}",
		"\"ordered\":${if (c.ordered) "true" else "false"}",
		"\"check\":${steps_json(c.check)}",
		"\"expect_objects\":${json_list(c.want)}",
	]
		# The last write must fail on the engine or before it, and keep nothing (03 R147).
		.concat(if (c.fails) ["\"fails\":true"] else [])
	"{${Str.join_with(fields, ",")}}\n"
}

main! = |_args| {
	for c in cases {
		for target in c.on {
			echo!(line(c, target, Bool.False))
		}
	}
	for x in code_cases {
		for target in x.c.on {
			echo!(line(x.c, target, x.fails))
		}
	}
	for c in my_cases {
		echo!(line_of(c, "mysql", Err(None), Bool.False, Bool.False))
	}
	for c in ms_cases {
		echo!(line_of(c.m, "mssql", c.returned, c.ordered, c.fails))
	}
	for c in SecondCases.cases {
		echo!(case_line(c))
	}
	Ok({})
}

stamps_new = |{}| stamps({}).without(|{ id: _, ..r }| r)

nan_docs_new = |{}| nan_docs({}).without(|{ id: _, ..r }| r)
