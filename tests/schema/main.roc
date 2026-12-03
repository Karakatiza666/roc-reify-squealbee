# The DDL cases of Phase 3 (05 §15: "generated DDL creates working tables on
# both engines"). One JSON line per case and target, read by tests/schema.py,
# which creates the schema's tables on PostgreSQL 15, SQLite 3.37.2 without
# JSON1 and the system SQLite, runs the case's statements and compares the
# rows of its last read with the ones Roc expects, or checks that the engine
# refused its last statement for the expected reason (a NOT NULL, unique,
# foreign key or CHECK constraint, or a column type). Its output is also the
# golden file tests/expected/schema.jsonl, so the DDL text of each dialect is
# pinned there.
# Run: roc tests/schema/main.roc
app [] { sql: "../../src/internal.roc" }

import sql.Ast
import sql.Sql
import sql.Postgres
import sql.Sqlite
import sql.Duckdb
import sql.Mysql
import sql.Mssql
import sql.Migrate
import SecondCases

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Duck : Duckdb.Db({})

My : Mysql.Db({})

Ms : Mssql.Db({})

LiteJson : Sql.Db(Sqlite.Json1, Sqlite.Caps({ json1 : {} }))

# ---------------------------------------------------------------------------
# The schema: row types and their definitions, generic over the dialect.

Rank : [Gold, Silver]

Team : { id : I64, name : Str, active : Bool, rank : Rank }

NewTeam : { name : Str, active ?: Bool, rank ?: Rank }

Member : { team : I64, person : Str, role : [Lead, Member], age ?: U8 }

NewMember : { team : I64, person : Str, role ?: [Lead, Member], age ?: U8 }

Post : { id : I64, team : I64, editor ?: I64, title : Str, score : I32 }

NewPost : { team : I64, editor ?: I64, title : Str, score : I32 }

Kinds : { id : I64, b : Bool, i8 : I8, u8 : U8, i16 : I16, u16 : U16, i32 : I32, u32 : U32, i64 : I64, f32 : F32, f64 : F64, s : Str, bytes : List(U8), opt ?: Str, nul : Try(I64, [Null]) }

NewKinds : { b : Bool, i8 : I8, u8 : U8, i16 : I16, u16 : U16, i32 : I32, u32 : U32, i64 : I64, f32 : F32, f64 : F64, s : Str, bytes : List(U8), opt ?: Str, nul : Try(I64, [Null]) }

Dates : { id : I64, day : Sql.Date, at : Sql.Timestamp, clock : Sql.Time, key : Sql.Uuid }

NewDates : { day : Sql.Date, at : Sql.Timestamp, clock : Sql.Time, key : Sql.Uuid }

Money : { id : I64, amount : Dec, tags : List(Str), at : Postgres.Timestamptz, due : Try(Postgres.Timestamptz, [Null]) }

NewMoney : { amount : Dec, tags : List(Str), at : Postgres.Timestamptz, due : Try(Postgres.Timestamptz, [Null]) }

Doc : { id : I64, body : Sql.JsonOf(List(I64)) }

## A table of its own schema (`keys_setup`): two `unique_index` keys over
## nullable columns (03 R192).
Contact : { id : I64, name : Str, phone ?: Str, area ?: I64, ext ?: I64 }

NewContact : { name : Str, phone ?: Str, area ?: I64, ext ?: I64 }

NewDoc : { body : Sql.JsonOf(List(I64)) }

## The table `stamps` before and after a column with the clock as its
## default (`Def.default_now`), for the schema `Stamps`.
Stamp0 : { id : I64, note : Str }

Stamp : { id : I64, note : Str, at : Sql.Timestamp }

NewStamp : { note : Str, at ?: Sql.Timestamp }

teams : {} -> Sql.Table(db, Team, NewTeam)
teams = |{}| Sql.table("teams")

members : {} -> Sql.Table(db, Member, NewMember)
members = |{}| Sql.table("members")

posts : {} -> Sql.Table(db, Post, NewPost)
posts = |{}| Sql.table("posts")

kinds : {} -> Sql.Table(db, Kinds, NewKinds)
kinds = |{}| Sql.table("kinds")

dates : {} -> Sql.Table(db, Dates, NewDates)
dates = |{}| Sql.table("dates")

money : Sql.Table(Pg, Money, NewMoney)
money = Sql.table("money")

Ledger : { id : I64, amount : Sql.Numeric, fee : Sql.Numeric, note : Try(Sql.Numeric, [Null]) }

NewLedger : { amount : Sql.Numeric, fee : Sql.Numeric, note : Try(Sql.Numeric, [Null]) }

ledger : Sql.Table(Pg, Ledger, NewLedger)
ledger = Sql.table("ledger")

docs : {} -> Sql.Table(db, Doc, NewDoc)
docs = |{}| Sql.table("docs")

contacts : {} -> Sql.Table(db, Contact, NewContact)
contacts = |{}| Sql.table("contacts")

stamps0 : {} -> Sql.Table(db, Stamp0, { note : Str })
stamps0 = |{}| Sql.table("stamps")

stamps : {} -> Sql.Table(db, Stamp, NewStamp)
stamps = |{}| Sql.table("stamps")

team_def = |{}|
	teams({}).define()
		.identity(|t| t.id)
		.unique(|t| t.name)
		.default(|t| t.active, Bool.True)
		.default(|t| t.rank, Silver)
		.done()

member_def = |{}|
	members({}).define()
		.primary_key(|m| (m.team, m.person))
		.references(|m| m.team, teams({}), |t| t.id, Cascade)
		.default(|m| m.role, Member)
		.check("person_named", |m| !m.person.is_empty())
		.done()

post_def = |{}|
	posts({}).define()
		.identity(|p| p.id)
		.references(|p| p.team, teams({}), |t| t.id, Cascade)
		.references(|p| p.?editor, teams({}), |t| t.id, SetNull)
		.index(|p| (p.team, p.score))
		.done()

kinds_def = |{}| kinds({}).define().identity(|k| k.id).done()

dates_def = |{}| dates({}).define().identity(|d| d.id).unique(|d| d.key).done()

money_def : Sql.Defined(Pg)
money_def = money.define().identity(|m| m.id).check("positive", |m| m.amount > 0).done()

docs_def = |{}| docs({}).define().identity(|d| d.id).done()

## `Sql.Numeric` (03 R298): `NUMERIC`, and `NUMERIC(30, 2)` with `Def.numeric`.
ledger_def : Sql.Defined(Pg)
ledger_def = ledger.define().identity(|l| l.id).numeric(|l| l.fee, 30, 2).done()

## SQL Server refuses two paths of actions from one table to another (1785,
## 20 F-12.4.6): its posts reference the editor's team with `NO ACTION`.
ms_post_def = |{}|
	posts({}).define()
		.identity(|p| p.id)
		.references(|p| p.team, teams({}), |t| t.id, Cascade)
		.references(|p| p.?editor, teams({}), |t| t.id, NoAction)
		.index(|p| (p.team, p.score))
		.done()

## DuckDB has only `NO ACTION` (19 G38): its members and posts reference teams with it.
duck_member_def = |{}|
	members({}).define()
		.primary_key(|m| (m.team, m.person))
		.references(|m| m.team, teams({}), |t| t.id, NoAction)
		.default(|m| m.role, Member)
		.check("person_named", |m| !m.person.is_empty())
		.done()

duck_post_def = |{}|
	posts({}).define()
		.identity(|p| p.id)
		.references(|p| p.team, teams({}), |t| t.id, NoAction)
		.references(|p| p.?editor, teams({}), |t| t.id, NoAction)
		.index(|p| (p.team, p.score))
		.done()

pg_schema : List(Sql.Defined(Pg))
pg_schema = [team_def({}), member_def({}), post_def({}), kinds_def({}), dates_def({}), money_def, docs_def({})]

lite_schema : List(Sql.Defined(Lite))
lite_schema = [team_def({}), member_def({}), post_def({}), kinds_def({}), dates_def({})]

lite_json_schema : List(Sql.Defined(LiteJson))
lite_json_schema = [team_def({}), member_def({}), post_def({}), kinds_def({}), dates_def({}), docs_def({})]

duck_schema : List(Sql.Defined(Duck))
duck_schema = [team_def({}), duck_member_def({}), duck_post_def({}), kinds_def({}), dates_def({}), docs_def({})]

## DuckDB's statements are those of `Sql.create`: its snapshot text keeps the
## identity that the executed DDL writes as a sequence (R143, G36).
duck_create : Sql.Prepared(Duck, {})
duck_create = Sql.create(duck_schema)

my_schema : List(Sql.Defined(My))
my_schema = [team_def({}), member_def({}), post_def({}), kinds_def({}), dates_def({}), docs_def({})]

## MySQL's statements are those of `Sql.create`: `Sql.schema_text` is the
## canonical snapshot, not MySQL DDL (03 R151).
my_create : Sql.Prepared(My, {})
my_create = Sql.create(my_schema)

ms_schema : List(Sql.Defined(Ms))
ms_schema = [team_def({}), member_def({}), ms_post_def({}), kinds_def({}), dates_def({}), docs_def({})]

## SQL Server's statements are those of `Sql.create`, as MySQL's (03 R151).
ms_create : Sql.Prepared(Ms, {})
ms_create = Sql.create(ms_schema)

## `unique_index` (03 R192): unique among the rows whose key columns are all
## present; on SQL Server a filtered index.
contact_def = |{}| contacts({}).define().identity(|c| c.id).unique_index(|c| c.?phone).unique_index(|c| (c.?area, c.?ext)).done()

pg_keys : List(Sql.Defined(Pg))
pg_keys = [contact_def({})]

lite_keys : List(Sql.Defined(Lite))
lite_keys = [contact_def({})]

duck_keys_create : Sql.Prepared(Duck, {})
duck_keys_create = Sql.create([contact_def({})])

my_keys_create : Sql.Prepared(My, {})
my_keys_create = Sql.create([contact_def({})])

ms_keys_create : Sql.Prepared(Ms, {})
ms_keys_create = Sql.create([contact_def({})])

## The statements of the schema `contacts` for a target, one per line.
keys_setup : Str -> List(Str)
keys_setup = |target| {
	text = match target {
		"duckdb" => Str.join_with((duck_keys_create.to_sql() ?? []).map(|x| x.sql), "\n")
		"mysql" => Str.join_with((my_keys_create.to_sql() ?? []).map(|x| x.sql), "\n")
		"mssql" => Str.join_with((ms_keys_create.to_sql() ?? []).map(|x| x.sql), "\n")
		"postgres" => Sql.schema_text(pg_keys)
		_ => Sql.schema_text(lite_keys)
	}
	text.split_on("\n").keep_if(|l| !l.is_empty())
}

stamp0_def = |{}| stamps0({}).define().identity(|x| x.id).done()

stamp_def = |{}| stamps({}).define().identity(|x| x.id).default_now(|x| x.at).done()

## The statements of a plan from the snapshot of `before` to `after`, in order.
planned : List(Sql.Defined(Sql.Db(d, c))), List(Sql.Defined(Sql.Db(d, c))) -> Steps where [d.Sql.Dialect]
planned = |before, after| match Sql.plan(Sql.schema_text(before), after) {
	Ok(p) => p.statements(KeepData).join().map(|sql| { sql, plan: [], columns: [], kind: Write })
	Err(_) => [{ sql: "PLAN ERROR", plan: [], columns: [], kind: Write }]
}

pg_stamps0 : List(Sql.Defined(Pg))
pg_stamps0 = [stamp0_def({})]

pg_stamps : List(Sql.Defined(Pg))
pg_stamps = [stamp_def({})]

lite_stamps0 : List(Sql.Defined(Lite))
lite_stamps0 = [stamp0_def({})]

lite_stamps : List(Sql.Defined(Lite))
lite_stamps = [stamp_def({})]

duck_stamps0 : List(Sql.Defined(Duck))
duck_stamps0 = [stamp0_def({})]

duck_stamps : List(Sql.Defined(Duck))
duck_stamps = [stamp_def({})]

my_stamps0 : List(Sql.Defined(My))
my_stamps0 = [stamp0_def({})]

my_stamps : List(Sql.Defined(My))
my_stamps = [stamp_def({})]

ms_stamps0 : List(Sql.Defined(Ms))
ms_stamps0 = [stamp0_def({})]

ms_stamps : List(Sql.Defined(Ms))
ms_stamps = [stamp_def({})]

## The schema `stamps` before its clock column, one statement per line.
stamps_setup : Str -> List(Str)
stamps_setup = |target| {
	steps = match target {
		"duckdb" => Sql.create(duck_stamps0).to_sql()
		"mysql" => Sql.create(my_stamps0).to_sql()
		"mssql" => Sql.create(ms_stamps0).to_sql()
		"postgres" => Sql.create(pg_stamps0).to_sql()
		_ => Sql.create(lite_stamps0).to_sql()
	}
	(steps ?? []).map(|x| x.sql)
}

## The schema of a target, one statement per line.
setup : Str -> List(Str)
setup = |target| {
	text = match target {
		"duckdb" => Str.join_with((duck_create.to_sql() ?? []).map(|x| x.sql), "\n")
		"mysql" => Str.join_with((my_create.to_sql() ?? []).map(|x| x.sql), "\n")
		"mssql" => Str.join_with((ms_create.to_sql() ?? []).map(|x| x.sql), "\n")
		"postgres" => Sql.schema_text(pg_schema)
		"sqlite" => Sql.schema_text(lite_schema)
		_ => Sql.schema_text(lite_json_schema)
	}
	text.split_on("\n").keep_if(|l| !l.is_empty())
}

# ---------------------------------------------------------------------------
# Statements: hand-built writes (the write builders are Phase 5), rendered for
# each target, and reads the translator builds.

Steps : List(Sql.Step)

ins : Str, List(Str), List(List(Ast.Literal)) -> Ast.Stmt
ins = |table, columns, rows| Insert({ ctes: [], schema: "", table, alias: "t1", columns, rows: Values(rows.map(|r| r.map(|l| Value(Literal(l))))), conflict: Err(None), returning: [] })

del : Str, I128 -> Ast.Stmt
del = |table, id| Delete({ ctes: [], schema: "", table, alias: "t1", using: Err(None), filter: Ok(Compare({ op: Eq, left: Column({ source: "t1", name: "id" }), right: Literal(Int(id)) })), returning: [] })

no_read : List(_) -> Try({}, Sql.Error)
no_read = |_| Err(NotFound)

pg_stmt : Ast.Stmt -> Sql.Prepared(Pg, {})
pg_stmt = |s| Sql.from_ast(s, no_read)

lite_stmt : Ast.Stmt -> Sql.Prepared(Lite, {})
lite_stmt = |s| Sql.from_ast(s, no_read)

duck_stmt : Ast.Stmt -> Sql.Prepared(Duck, {})
duck_stmt = |s| Sql.from_ast(s, no_read)

my_stmt : Ast.Stmt -> Sql.Prepared(My, {})
my_stmt = |s| Sql.from_ast(s, no_read)

ms_stmt : Ast.Stmt -> Sql.Prepared(Ms, {})
ms_stmt = |s| Sql.from_ast(s, no_read)

lite_json_stmt : Ast.Stmt -> Sql.Prepared(LiteJson, {})
lite_json_stmt = |s| Sql.from_ast(s, no_read)

steps_of : Try(List(Sql.Step), [Db(Sql.Error)]) -> Steps
steps_of = |t| match t {
	Ok(xs) => xs
	Err(Db(Unsupported(why))) => [{ sql: "RENDER ERROR: ${why}", plan: [], columns: [], kind: Write }]
	Err(_) => [{ sql: "RENDER ERROR", plan: [], columns: [], kind: Write }]
}

## Hand-built statements for one target.
written : Str, List(Ast.Stmt) -> Steps
written = |target, stmts| stmts.join_map(
	|s| match target {
		"postgres" => steps_of(pg_stmt(s).to_sql())
		"sqlite" => steps_of(lite_stmt(s).to_sql())
		"duckdb" => steps_of(duck_stmt(s).to_sql())
		"mysql" => steps_of(my_stmt(s).to_sql())
		"mssql" => steps_of(ms_stmt(s).to_sql())
		_ => steps_of(lite_json_stmt(s).to_sql())
	},
)

## A translated read for one target.
Read : { pg : Steps, lite : Steps, lite_json : Steps, duck : Steps, my : Steps, ms : Steps }

read_at : Str, Read -> Steps
read_at = |target, r| match target {
	"postgres" => r.pg
	"sqlite" => r.lite
	"duckdb" => r.duck
	"mysql" => r.my
	"mssql" => r.ms
	_ => r.lite_json
}

pg : Sql.Prepared(Pg, out) -> Steps
pg = |p| steps_of(p.to_sql())

lite : Sql.Prepared(Lite, out) -> Steps
lite = |p| steps_of(p.to_sql())

duck : Sql.Prepared(Duck, out) -> Steps
duck = |p| steps_of(p.to_sql())

my : Sql.Prepared(My, out) -> Steps
my = |p| steps_of(p.to_sql())

ms : Sql.Prepared(Ms, out) -> Steps
ms = |p| steps_of(p.to_sql())

lite_json : Sql.Prepared(LiteJson, out) -> Steps
lite_json = |p| steps_of(p.to_sql())

q_teams = |{}| Sql.from(teams({})).ready()

q_members = |{}| Sql.from(members({})).select(|m| { team: m.team, person: m.person, role: m.role, age: Sql.null(m.?age) }).ready()

q_posts = |{}| Sql.from(posts({})).select(|p| { id: p.id, team: p.team, editor: Sql.null(p.?editor), score: p.score }).ready()

q_kinds = |{}| Sql.from(kinds({})).select(|k| { id: k.id, b: k.b, i8: k.i8, u8: k.u8, i16: k.i16, u16: k.u16, i32: k.i32, u32: k.u32, i64: k.i64, f32: k.f32, f64: k.f64, s: k.s, opt: Sql.null(k.?opt), nul: k.nul }).ready()

q_date_ids = |{}| Sql.from(dates({})).select(|d| { id: d.id }).ready()

q_doc_ids = |{}| Sql.from(docs({})).select(|d| { id: d.id }).ready()

q_contacts = |{}| Sql.from(contacts({})).select(|c| { id: c.id, phone: Sql.null(c.?phone), area: Sql.null(c.?area), ext: Sql.null(c.?ext) }).ready()

contacts_read : Read
contacts_read = { pg: pg(q_contacts({})), lite: lite(q_contacts({})), lite_json: [], duck: duck(q_contacts({})), my: my(q_contacts({})), ms: ms(q_contacts({})) }

## The names and phones: an upsert that skips its row may still take an id
## (PostgreSQL's identity), so the read leaves the id out.
q_phones = |{}| Sql.from(contacts({})).select(|c| { name: c.name, phone: Sql.null(c.?phone) }).ready()

phones_read : Read
phones_read = { pg: pg(q_phones({})), lite: lite(q_phones({})), lite_json: [], duck: duck(q_phones({})), my: my(q_phones({})), ms: ms(q_phones({})) }

named_phone : Str, Try(Str, [Null]) -> Str
named_phone = |name, p| {
	row : { name : Str, phone : Try(Str, [Null]) }
	row = { name, phone: p }
	json(row)
}

## An upsert on the `unique_index` key `phone`: a taken phone keeps its row.
upsert_phone : Str, Str -> Ast.Stmt
upsert_phone = |name, phone| Insert({ ctes: [], schema: "", table: "contacts", alias: "t1", columns: ["name", "phone"], rows: Values([[Value(Literal(Text(name))), Value(Literal(Text(phone)))]]), conflict: Ok({ target: ["phone"], action: Nothing, filter: Err(None) }), returning: [] })

q_money = |{}| Sql.from(money).select(|m| { id: m.id, amount: m.amount }).ready()

q_ledger = |{}| Sql.from(ledger).select(|l| { id: l.id, amount: l.amount, fee: l.fee }).ready()

## Two `TIMESTAMPTZ` values of a row compared by instant: the read does not
## depend on the session's time zone.
MoneyTimes : { id : I64, same : Bool, after : Bool }

money_times : Money -> MoneyTimes
money_times = |m| { id: m.id, same: m.due == Ok(m.at), after: m.at > (m.due ?? m.at) }

q_money_times = |{}| Sql.from(money).select(money_times).ready()

tz : Str -> Postgres.Timestamptz
tz = |text| match Postgres.Timestamptz.from_str(text) {
	Ok(t) => t
	Err(_) => crash "a fixture timestamptz does not parse: ${text}"
}

## The rows of the case `money_timestamptz`, as Roc values: the text written is the text parsed.
money_times_rows : List(Money)
money_times_rows = [
	{ id: 1, amount: 1, tags: [], at: tz("2024-01-01 10:00:00+02"), due: Ok(tz("2024-01-01T08:00:00Z")) },
	{ id: 2, amount: 2, tags: [], at: tz("2024-01-01 07:00:00-02"), due: Ok(tz("2024-01-01 08:30:00+00:00")) },
	{ id: 3, amount: 3, tags: [], at: tz("2024-01-01 09:00:00+05:30"), due: Err(Null) },
]

## Every row of `stamps`, with whether its time is not after the clock.
q_stamps = |{}| Sql.from(stamps({})).select_with(|sc, x| { id: x.id, note: x.note, fresh: x.at <= Sql.now(sc) }).ready()

## Every row's time set to the clock (`update_with`).
touch_stamps = |{}| Sql.update_with(stamps({}), |sc, x| x.at <= Sql.now(sc), |sc, x| { ..x, at: Sql.now(sc) }).ready()

## The clock column added to a table with a row (the migration plan: a
## rebuild on SQLite, whose runner then swaps the tables: `Migrate.swap`), a
## row inserted without it, then the read; then all
## rows touched and read again.
stamps_read : Read
stamps_read = {
	pg: written("postgres", [ins("stamps", ["note"], [[Text("old")]])]).concat(planned(pg_stamps0, pg_stamps)).concat(written("postgres", [ins("stamps", ["note"], [[Text("new")]])])).concat(pg(q_stamps({}))).concat(pg(touch_stamps({}))).concat(pg(q_stamps({}))),
	lite: written("sqlite", [ins("stamps", ["note"], [[Text("old")]])]).concat(planned(lite_stamps0, lite_stamps)).concat(Migrate.swap("stamps").map(|sql| { sql, plan: [], columns: [], kind: Write })).concat(written("sqlite", [ins("stamps", ["note"], [[Text("new")]])])).concat(lite(q_stamps({}))).concat(lite(touch_stamps({}))).concat(lite(q_stamps({}))),
	lite_json: [],
	duck: written("duckdb", [ins("stamps", ["note"], [[Text("old")]])]).concat(planned(duck_stamps0, duck_stamps)).concat(written("duckdb", [ins("stamps", ["note"], [[Text("new")]])])).concat(duck(q_stamps({}))).concat(duck(touch_stamps({}))).concat(duck(q_stamps({}))),
	my: written("mysql", [ins("stamps", ["note"], [[Text("old")]])]).concat(planned(my_stamps0, my_stamps)).concat(written("mysql", [ins("stamps", ["note"], [[Text("new")]])])).concat(my(q_stamps({}))).concat(my(touch_stamps({}))).concat(my(q_stamps({}))),
	ms: written("mssql", [ins("stamps", ["note"], [[Text("old")]])]).concat(planned(ms_stamps0, ms_stamps)).concat(written("mssql", [ins("stamps", ["note"], [[Text("new")]])])).concat(ms(q_stamps({}))).concat(ms(touch_stamps({}))).concat(ms(q_stamps({}))),
}

StampRow : { id : I64, note : Str, fresh : Bool }

stamp_row : I64, Str -> Str
stamp_row = |id, note| {
	row : StampRow
	row = { id, note, fresh: Bool.True }
	json(row)
}

reads : { teams : Read, members : Read, posts : Read, kinds : Read, dates : Read, docs : Read }
reads = {
	teams: { pg: pg(q_teams({})), lite: lite(q_teams({})), lite_json: lite_json(q_teams({})), duck: duck(q_teams({})), my: my(q_teams({})), ms: ms(q_teams({})) },
	members: { pg: pg(q_members({})), lite: lite(q_members({})), lite_json: lite_json(q_members({})), duck: duck(q_members({})), my: my(q_members({})), ms: ms(q_members({})) },
	posts: { pg: pg(q_posts({})), lite: lite(q_posts({})), lite_json: lite_json(q_posts({})), duck: duck(q_posts({})), my: my(q_posts({})), ms: ms(q_posts({})) },
	kinds: { pg: pg(q_kinds({})), lite: lite(q_kinds({})), lite_json: lite_json(q_kinds({})), duck: duck(q_kinds({})), my: my(q_kinds({})), ms: ms(q_kinds({})) },
	dates: { pg: pg(q_date_ids({})), lite: lite(q_date_ids({})), lite_json: lite_json(q_date_ids({})), duck: duck(q_date_ids({})), my: my(q_date_ids({})), ms: ms(q_date_ids({})) },
	docs: { pg: pg(q_doc_ids({})), lite: [], lite_json: lite_json(q_doc_ids({})), duck: duck(q_doc_ids({})), my: my(q_doc_ids({})), ms: ms(q_doc_ids({})) },
}

# ---------------------------------------------------------------------------
# The rows: written as literals, expected as the Roc values they are.

int : I128 -> Ast.Literal
int = |n| Int(n)

base : List(Ast.Stmt)
base = [
	ins("teams", ["name", "active", "rank"], [[Text("red"), Bool(Bool.False), Text("Gold")]]),
	# `active` and `rank` take their defaults.
	ins("teams", ["name"], [[Text("blue")]]),
	ins("members", ["team", "person", "role", "age"], [[int(1), Text("ann"), Text("Lead"), int(30)], [int(2), Text("cy"), Text("Member"), Null]]),
	# `role` takes its default, `age` is absent.
	ins("members", ["team", "person"], [[int(1), Text("bob")]]),
	ins("posts", ["team", "editor", "title", "score"], [[int(1), int(2), Text("hello"), int(5)], [int(2), Null, Text("second"), int(-7)]]),
]

kinds_row : List(Ast.Literal)
kinds_row = [Bool(Bool.True), int(-128), int(255), int(-32768), int(65535), int(2147483647), int(4294967295), int(9223372036854775807), Float(1.5), Float(-2.25), Text("Zoë ✓"), Bytes([0, 255]), Null, int(7)]

kinds_columns : List(Str)
kinds_columns = ["b", "i8", "u8", "i16", "u16", "i32", "u32", "i64", "f32", "f64", "s", "bytes", "opt", "nul"]

## `kinds_row` with one value changed.
kinds_with : Str, Ast.Literal -> Ast.Stmt
kinds_with = |column, value| ins("kinds", kinds_columns, [kinds_row.map_with_index(|v, i| if (kinds_columns.get(i) == Ok(column)) value else v)])

team_rows : List(Team)
team_rows = [{ id: 1, name: "red", active: Bool.False, rank: Gold }, { id: 2, name: "blue", active: Bool.True, rank: Silver }]

member_rows : List({ team : I64, person : Str, role : [Lead, Member], age : Try(U8, [Null]) })
member_rows = [{ team: 1, person: "ann", role: Lead, age: Ok(30) }, { team: 2, person: "cy", role: Member, age: Err(Null) }, { team: 1, person: "bob", role: Member, age: Err(Null) }]

post_rows : List({ id : I64, team : I64, editor : Try(I64, [Null]), score : I32 })
post_rows = [{ id: 1, team: 1, editor: Ok(2), score: 5 }, { id: 2, team: 2, editor: Err(Null), score: -7 }]

kinds_rows : List({ id : I64, b : Bool, i8 : I8, u8 : U8, i16 : I16, u16 : U16, i32 : I32, u32 : U32, i64 : I64, f32 : F32, f64 : F64, s : Str, opt : Try(Str, [Null]), nul : Try(I64, [Null]) })
kinds_rows = [{ id: 1, b: Bool.True, i8: -128, u8: 255, i16: -32768, u16: 65535, i32: 2147483647, u32: 4294967295, i64: 9223372036854775807, f32: 1.5, f64: -2.25, s: "Zoë ✓", opt: Err(Null), nul: Ok(7) }]

json : a -> Str where [a.Encoding.Json.Encodable(err)]
json = |v| Encoding.Json.to_str_try(v) ?? "\"ENCODE-ERROR\""

# ---------------------------------------------------------------------------
# The cases.

all : List(Str)
all = ["postgres", "sqlite", "duckdb", "mysql", "mssql"]

## The foreign key actions that DuckDB does not have (19 G38).
actions : List(Str)
actions = ["postgres", "sqlite", "mysql"]

C : {
	name : Str,
	on : List(Str),

	## The written statements, then the read whose rows are compared (none for a refusal).
	writes : List(Ast.Stmt),
	read : Try(Read, [None]),

	## The schema: the main one (`setup`), `contacts` (`keys_setup`) or
	## `stamps` before its clock column (`stamps_setup`).
	schema : [Main, Keys, Stamps, Ledger],

	## The reason the engine must refuse the last write for: `not_null`, `unique`,
	## `fk`, `check`, `range` (a CHECK, or a type's own range), `type`, `json`,
	## `long` (a text longer than its column, MySQL).
	refused : Str,
	want : List(Str),
}

ok : Str, List(Str), List(Ast.Stmt), Read, List(Str) -> C
ok = |name, on, writes, r, want| { name, on, writes, read: Ok(r), refused: "", want, schema: Main }

refused : Str, List(Str), List(Ast.Stmt), Str -> C
refused = |name, on, writes, why| { name, on, writes, read: Err(None), refused: why, want: [], schema: Main }

## A case on the schema `contacts`.
on_keys : C -> C
on_keys = |c| { ..c, schema: Keys }

ContactRow : { id : I64, phone : Try(Str, [Null]), area : Try(I64, [Null]), ext : Try(I64, [Null]) }

contact : I64, Try(Str, [Null]), Try(I64, [Null]), Try(I64, [Null]) -> Str
contact = |id, phone, area, ext| {
	row : ContactRow
	row = { id, phone, area, ext }
	json(row)
}

on_conflict_targets : List(Str)
on_conflict_targets = ["postgres", "sqlite", "duckdb", "mssql"]

cases : List(C)
cases = [
	# The tables accept the rows their Roc types describe; identity, defaults.
	ok("teams_identity_defaults", all, base, reads.teams, team_rows.map(json)),
	ok("members_composite_key", all, base, reads.members, member_rows.map(json)),
	ok("posts_nullable_key", all, base, reads.posts, post_rows.map(json)),
	ok("kinds_every_scalar", all, [kinds_with("b", Bool(Bool.True))], reads.kinds, kinds_rows.map(json)),
	ok("dates_uuid", ["postgres", "sqlite", "duckdb"], [ins("dates", ["day", "at", "clock", "key"], [[Text("2024-02-29"), Text("2024-02-29T13:45:00.123456Z"), Text("13:45:00"), Text("a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11")]])], reads.dates, [json({ id: 1 })]),
	# MySQL: a `DATETIME` literal has no `Z` (a bound value is trimmed, 20 F-12.3.x).
	ok("dates_uuid_mysql", ["mysql"], [ins("dates", ["day", "at", "clock", "key"], [[Text("2024-02-29"), Text("2024-02-29 13:45:00.123456"), Text("13:45:00"), Text("a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11")]])], reads.dates, [json({ id: 1 })]),
	ok("money_pg", ["postgres"], [ins("money", ["amount", "tags", "at"], [[Dec(12.345), Text("{a,b}"), Text("2024-01-01 10:00:00+02")]])], { pg: pg(q_money({})), lite: [], lite_json: [], duck: [], my: [], ms: [] }, [json({ id: 1, amount: 12.345 })]),
	ok("money_timestamptz", ["postgres"], [ins("money", ["amount", "tags", "at", "due"], [[Dec(1.0), Text("{}"), Text("2024-01-01 10:00:00+02"), Text("2024-01-01T08:00:00Z")], [Dec(2.0), Text("{}"), Text("2024-01-01 07:00:00-02"), Text("2024-01-01 08:30:00+00:00")], [Dec(3.0), Text("{}"), Text("2024-01-01 09:00:00+05:30"), Null]])], { pg: pg(q_money_times({})), lite: [], lite_json: [], duck: [], my: [], ms: [] }, money_times_rows.map(|m| json(money_times(m)))),
	ok("json_document", ["postgres", "sqlite+json1", "duckdb", "mysql", "mssql"], [ins("docs", ["body"], [[Text("[1, 2]")]])], reads.docs, [json({ id: 1 })]),
	# Foreign key actions.
	ok("cascade_delete", actions.append("mssql"), base.append(del("teams", 1)), reads.members, member_rows.keep_if(|m| m.team != 1).map(json)),
	# DuckDB: a referenced row cannot be deleted (`NO ACTION`).
	refused("no_action_delete", ["duckdb"], base.append(del("teams", 1)), "fk"),
	ok("set_null_on_delete", actions, base.append(del("teams", 2)), reads.posts, post_rows.keep_if(|p| p.id == 1).map(|p| json({ ..p, editor: Err(Null) }))),
	# Constraints refuse what the Roc types and the definition rule out.
	refused("not_null", all, base.append(ins("teams", ["name"], [[Null]])), "not_null"),
	refused("unique", all, base.append(ins("teams", ["name"], [[Text("red")]])), "unique"),
	refused("primary_key", all, base.append(ins("members", ["team", "person"], [[int(1), Text("ann")]])), "unique"),
	refused("foreign_key", all, base.append(ins("members", ["team", "person"], [[int(99), Text("zed")]])), "fk"),
	refused("named_check", all, base.append(ins("members", ["team", "person"], [[int(2), Text("")]])), "check"),
	refused("tag_union", all, base.append(ins("teams", ["name", "rank"], [[Text("x"), Text("Bronze")]])), "check"),
	refused("range_u8", all, base.append(ins("members", ["team", "person", "age"], [[int(1), Text("zed"), int(256)]])), "range"),
	refused("range_u8_negative", all, [kinds_with("u8", int(-1))], "range"),
	refused("range_i8", all, [kinds_with("i8", int(128))], "range"),
	refused("range_i16", all, [kinds_with("i16", int(32768))], "range"),
	refused("range_u16", all, [kinds_with("u16", int(65536))], "range"),
	refused("range_i32", all, [kinds_with("i32", int(-2147483649))], "range"),
	refused("range_u32", all, [kinds_with("u32", int(4294967296))], "range"),
	refused("bool_is_0_or_1", ["sqlite", "mysql"], [kinds_with("b", int(2))], "range"),
	refused("strict_integer", all, [kinds_with("i64", Text("abc"))], "type"),
	refused("strict_real", all, [kinds_with("f64", Text("abc"))], "type"),
	refused("not_null_nullable_type", all, [kinds_with("i64", Null)], "not_null"),
	refused("date_invalid", ["postgres", "duckdb"], [ins("dates", ["day", "at", "clock", "key"], [[Text("2024-02-30"), Text("2024-02-29T13:45:00Z"), Text("13:45:00"), Text("a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11")]])], "type"),
	refused("date_invalid_mysql", ["mysql"], [ins("dates", ["day", "at", "clock", "key"], [[Text("2024-02-30"), Text("2024-02-29 13:45:00"), Text("13:45:00"), Text("a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11")]])], "type"),
	# 03 R156: each foreign key has its own index, so an index of the schema
	# on its columns can be dropped (without it, MySQL error 1553).
	ok("fk_schema_index_dropped", ["mysql"], base.append(Ddl(DropIndex({ schema: "", name: "posts_team_score_index", table: "posts" }))), reads.posts, post_rows.map(json)),
	# 19 G41: a key text longer than its `VARCHAR(255)` is an error, never cut.
	# SQL Server: a `DATETIME2` text may end in `Z` (19 §2.5).
	ok("dates_uuid_mssql", ["mssql"], [ins("dates", ["day", "at", "clock", "key"], [[Text("2024-02-29"), Text("2024-02-29T13:45:00.123456Z"), Text("13:45:00"), Text("a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11")]])], reads.dates, [json({ id: 1 })]),
	refused("date_invalid_mssql", ["mssql"], [ins("dates", ["day", "at", "clock", "key"], [[Text("2024-02-30"), Text("2024-02-29T13:45:00Z"), Text("13:45:00"), Text("a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11")]])], "type"),
	ok("fk_schema_index_dropped_mssql", ["mssql"], base.append(Ddl(DropIndex({ schema: "", name: "posts_team_score_index", table: "posts" }))), reads.posts, post_rows.map(json)),
	refused("long_key_text", ["mysql"], base.append(ins("teams", ["name"], [[Text(Str.repeat("x", 300))]])), "long"),
	# SQL Server: a key text is `NVARCHAR(450)` (2628). A `BIT` stores any non-zero
	# number as 1 (20 F-12.4.7), so `bool_is_0_or_1` is not a SQL Server case.
	refused("long_key_text_mssql", ["mssql"], base.append(ins("teams", ["name"], [[Text(Str.repeat("x", 500))]])), "long"),
	# `NUMERIC(30, 2)` rounds a value with more places, and refuses 29 integer digits.
	{ ..ok("ledger_numeric_pg", ["postgres"], [ins("ledger", ["amount", "fee"], [[Text("-0.000000000000000000000000000001"), Text("12.345")]])], { pg: pg(q_ledger({})), lite: [], lite_json: [], duck: [], my: [], ms: [] }, [json({ id: 1, amount: "-0.000000000000000000000000000001", fee: "12.35" })]), schema: Ledger },
	{ ..refused("ledger_numeric_overflow", ["postgres"], [ins("ledger", ["amount", "fee"], [[Text("0"), Text("10000000000000000000000000000")]])], "range"), schema: Ledger },
	refused("money_check", ["postgres"], [ins("money", ["amount", "tags", "at"], [[Dec(0.0), Text("{}"), Text("2024-01-01 10:00:00+00")]])], "check"),
	refused("json_invalid", ["postgres", "sqlite+json1", "duckdb", "mysql", "mssql"], [ins("docs", ["body"], [[Text("not json")]])], "json"),
	# `unique_index` (03 R192): many rows leave the key absent, wholly or in
	# part, on every engine (SQL Server's unique key alone holds one NULL,
	# 03 R180); a repeated present key is refused.
	on_keys(ok("unique_index_absent", ["postgres", "sqlite", "duckdb", "mysql", "mssql"], [ins("contacts", ["name"], [[Text("a")], [Text("b")]]), ins("contacts", ["name", "area"], [[Text("c"), int(1)], [Text("d"), int(1)]])], contacts_read, [contact(1, Err(Null), Err(Null), Err(Null)), contact(2, Err(Null), Err(Null), Err(Null)), contact(3, Err(Null), Ok(1), Err(Null)), contact(4, Err(Null), Ok(1), Err(Null))])),
	on_keys(refused("unique_index_repeat", ["postgres", "sqlite", "duckdb", "mysql", "mssql"], [ins("contacts", ["name"], [[Text("a")], [Text("b")]]), ins("contacts", ["name", "phone"], [[Text("c"), Text("555")]]), ins("contacts", ["name", "phone"], [[Text("d"), Text("555")]])], "unique")),
	on_keys(refused("unique_index_repeat_pair", ["postgres", "sqlite", "duckdb", "mysql", "mssql"], [ins("contacts", ["name", "area", "ext"], [[Text("a"), int(1), int(2)]]), ins("contacts", ["name", "area", "ext"], [[Text("b"), int(1), int(2)]])], "unique")),
	# The key is a conflict target: a taken phone keeps its row.
	# `Def.default_now` (G4): the plan adds the column to a table with a row
	# (SQLite rebuilds it: `ADD COLUMN` takes no clock), the old row and a
	# new one get the clock, and `update_with` sets it again.
	{ ..ok("default_now_migrated", all, [], stamps_read, [stamp_row(1, "old"), stamp_row(2, "new")]), schema: Stamps },
	on_keys(ok("unique_index_upsert", on_conflict_targets, [ins("contacts", ["name"], [[Text("a")]]), ins("contacts", ["name", "phone"], [[Text("b"), Text("555")]]), upsert_phone("c", "555"), upsert_phone("d", "556")], phones_read, [named_phone("a", Err(Null)), named_phone("b", Ok("555")), named_phone("d", Ok("556"))])),
]

line : C, Str -> Str
line = |c, target| {
	steps = written(target, c.writes).concat(
		match c.read {
			Ok(r) => read_at(target, r)
			Err(_) => []
		},
	)
	setup_lines = match c.schema {
		Keys => keys_setup(target)
		Stamps => stamps_setup(target)
		Ledger => Sql.schema_text([ledger_def]).split_on("\n").keep_if(|l| !l.is_empty())
		Main => setup(target)
	}
	case_line({ name: c.name, target, setup: setup_lines, steps: steps.map(|s| s.sql), refused: c.refused, want: c.want })
}

## One line of tests/schema.py: a case of `cases` on one target, or a case of
## tests/schema/SecondCases.roc as it is.
case_line : SecondCases.Case -> Str
case_line = |c| {
	step_json = |sql| "{\"sql\":${js(sql)},\"plan\":[]}"
	fields = [
		"\"case\":${js(c.name)}",
		"\"target\":${js(c.target)}",
		"\"setup\":${json_list(c.setup.map(js))}",
		"\"steps\":${json_list(c.steps.map(step_json))}",
		"\"refused\":${if (c.refused == "") "null" else js(c.refused)}",
		"\"expect_objects\":${json_list(c.want)}",
	]
	"{${Str.join_with(fields, ",")}}\n"
}

js : Str -> Str
js = |s| {
	escaped = s.replace_each("\\", "\\\\").replace_each("\"", "\\\"").replace_each("\n", "\\n").replace_each("\t", "\\t")
	"\"${escaped}\""
}

json_list : List(Str) -> Str
json_list = |xs| "[${Str.join_with(xs, ",")}]"

main! = |_args| {
	for c in cases {
		for target in c.on {
			echo!(line(c, target))
		}
	}
	for c in SecondCases.cases {
		echo!(case_line(c))
	}
	Ok({})
}
