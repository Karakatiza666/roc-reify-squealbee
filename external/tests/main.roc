# The engine cases of the external plugins and the toy dialect (05 §15
# Phase 9). One JSON line per case and target, in the format of the
# package's write runner (tests/writes.py in the package's repository): the
# tables (`setup`), seed rows (`seed`, plain SQL), the statements under test
# with the values `run!` would bind (`writes`), and a read afterwards
# (`check`) whose rows must equal `expect_objects`. A read whose order
# matters is the last "write", and its rows are `returning` (`ordered`).
#
# Targets: `postgres` and `sqlite` run on the engines, `postgres+pgvector` on
# PostgreSQL with the extension `vector` (03 R69); `golden` lines (the
# pgvector SQL, the toy dialect's migration plan, and the refusals) are only
# compared with the golden file.
#
# The expected rows are written by hand: the cases test what each plugin
# does to a statement, not the translation of builtins.
# Run: roc tests/main.roc
app [] { ext: "../src/main.roc", sql: "../../src/main.roc" }

import sql.Ast
import sql.Dialect
import sql.Postgres
import sql.Sql
import sql.Sqlite
import ext.CamelCase
import ext.Fts5
import ext.Pgvector
import ext.SoftDelete
import ext.Tenancy
import ext.Toy

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

# ---------------------------------------------------------------------------
# Soft delete. The config lists the tables' shapes; the plugin finds the ones
# with `deleted_at` itself.

User : { id : I64, name : Str, deleted_at ?: Sql.Timestamp }

Post : { id : I64, author : I64, title : Str, deleted_at ?: Sql.Timestamp }

Tag : { id : I64, name : Str }

users : {} -> Sql.Table(db, User)
users = |{}| Sql.table("users")

posts : {} -> Sql.Table(db, Post)
posts = |{}| Sql.table("posts")

tags : {} -> Sql.Table(db, Tag)
tags = |{}| Sql.table("tags")

shape_users : Sql.Table(Pg, User)
shape_users = users({})

shape_posts : Sql.Table(Pg, Post)
shape_posts = posts({})

shape_tags : Sql.Table(Pg, Tag)
shape_tags = tags({})

soft_shapes : List(Dialect.TableShape)
soft_shapes = [Sql.shape(shape_users), Sql.shape(shape_posts), Sql.shape(shape_tags)]

SoftPgT :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| soft_pg_config
}

soft_pg_config : Sql.Config
soft_pg_config = Postgres.config_with([SoftDelete.plugin("deleted_at")], soft_shapes)

SoftLiteT :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| soft_lite_config
}

soft_lite_config : Sql.Config
soft_lite_config = Sqlite.config_with([SoftDelete.plugin("deleted_at")], soft_shapes)

SoftPg : Sql.Db(SoftPgT, Postgres.Caps({ soft_delete : {} }))

SoftLite : Sql.Db(SoftLiteT, Sqlite.Caps({ soft_delete : {} }))

user_def = |{}| users({}).define().identity(|u| u.id).done()

post_def = |{}| posts({}).define().primary_key(|p| p.id).done()

pg_soft_schema : List(Sql.Defined(Pg))
pg_soft_schema = [user_def({}), post_def({})]

lite_soft_schema : List(Sql.Defined(Lite))
lite_soft_schema = [user_def({}), post_def({})]

soft_seed : List(Str)
soft_seed = [
	"INSERT INTO users (id, name, deleted_at) VALUES (1, 'ann', NULL), (2, 'bob', '2024-01-01T00:00:00.000000Z'), (3, 'cy', NULL)",
	"INSERT INTO posts (id, author, title, deleted_at) VALUES (1, 1, 'a1', NULL), (2, 1, 'a2', '2024-01-01T00:00:00.000000Z'), (3, 2, 'b1', NULL), (4, 3, 'c1', '2024-01-01T00:00:00.000000Z')",
]

q_names = |{}| Sql.from(users({})).select(|u| { id: u.id, name: u.name }).ready()

q_left = |{}| Sql.from(users({})).left_join(posts({}), |u, p| p.author == u.id).select(|(u, p)| { name: u.name, title: p.map_ok(|x| x.title) }).ready()

q_exists = |{}| Sql.from(users({})).filter_with(|s, u| posts({}).rows(s).any(|p| p.author == u.id)).select(|u| { name: u.name }).ready()

q_delete = |id| Sql.delete(users({}), |u| u.id == id).ready()

q_rename = |{}| Sql.update(users({}), |u| u.id > 0, |u| { ..u, name: "x" }).ready()

soft_cases : List(C)
soft_cases = [
	both("soft_read", "read", soft_setup, soft_seed, [], { pg: soft_pg(q_names({})), lite: soft_lite(q_names({})) }, ["{\"id\":1,\"name\":\"ann\"}", "{\"id\":3,\"name\":\"cy\"}"]),
	both("soft_left_join", "read", soft_setup, soft_seed, [], { pg: soft_pg(q_left({})), lite: soft_lite(q_left({})) }, ["{\"name\":\"ann\",\"title\":\"a1\"}", "{\"name\":\"cy\",\"title\":null}"]),
	both("soft_exists", "read", soft_setup, soft_seed, [], { pg: soft_pg(q_exists({})), lite: soft_lite(q_exists({})) }, ["{\"name\":\"ann\"}"]),
	both("soft_delete", "delete", soft_setup, soft_seed, [{ pg: soft_pg(q_delete(1)), lite: soft_lite(q_delete(1)) }], { pg: soft_pg(q_names({})), lite: soft_lite(q_names({})) }, ["{\"id\":3,\"name\":\"cy\"}"]),
	both("soft_delete_kept", "delete", soft_setup, soft_seed, [{ pg: soft_pg(q_delete(1)), lite: soft_lite(q_delete(1)) }], { pg: pg(q_names({})), lite: lite(q_names({})) }, ["{\"id\":1,\"name\":\"ann\"}", "{\"id\":2,\"name\":\"bob\"}", "{\"id\":3,\"name\":\"cy\"}"]),
	both("soft_update", "update", soft_setup, soft_seed, [{ pg: soft_pg(q_rename({})), lite: soft_lite(q_rename({})) }], { pg: pg(q_names({})), lite: lite(q_names({})) }, ["{\"id\":1,\"name\":\"x\"}", "{\"id\":2,\"name\":\"bob\"}", "{\"id\":3,\"name\":\"x\"}"]),
]

soft_setup : { pg : List(Str), lite : List(Str) }
soft_setup = { pg: lines(Sql.schema_text(pg_soft_schema)), lite: lines(Sql.schema_text(lite_soft_schema)) }

soft_pg : Sql.Prepared(SoftPg, out) -> R
soft_pg = |p| rep(p, [])

soft_lite : Sql.Prepared(SoftLite, out) -> R
soft_lite = |p| rep(p, [])

# ---------------------------------------------------------------------------
# Tenancy. The tenant exists only when the program runs: the statements bind
# it as an extra (`Tenancy.extras(7)`, as `Tenancy.scoped(conn, 7)` does).

Note : { id : I64, tenant_id : I64, body : Str }

NewNote : { id ?: I64, body : Str }

notes : {} -> Sql.Table(db, Note)
notes = |{}| Sql.table("notes")

note_new : {} -> Sql.Into(db, Note, NewNote)
note_new = |{}| notes({}).into()

shape_notes : Sql.Table(Pg, Note)
shape_notes = notes({})

TenantPgT :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| tenant_pg_config
}

tenant_pg_config : Sql.Config
tenant_pg_config = Postgres.config_with([Tenancy.plugin("tenant_id")], [Sql.shape(shape_notes)])

TenantLiteT :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| tenant_lite_config
}

tenant_lite_config : Sql.Config
tenant_lite_config = Sqlite.config_with([Tenancy.plugin("tenant_id")], [Sql.shape(shape_notes)])

TenantPg : Sql.Db(TenantPgT, Postgres.Caps({ tenancy : {} }))

TenantLite : Sql.Db(TenantLiteT, Sqlite.Caps({ tenancy : {} }))

note_def = |{}| notes({}).define().identity(|n| n.id).default(|n| n.tenant_id, 0).insert_type(note_new({})).done()

pg_note_schema : List(Sql.Defined(Pg))
pg_note_schema = [note_def({})]

lite_note_schema : List(Sql.Defined(Lite))
lite_note_schema = [note_def({})]

note_setup : { pg : List(Str), lite : List(Str) }
note_setup = { pg: lines(Sql.schema_text(pg_note_schema)), lite: lines(Sql.schema_text(lite_note_schema)) }

note_seed : List(Str)
note_seed = ["INSERT INTO notes (tenant_id, body) VALUES (7, 'a'), (8, 'b'), (7, 'c')"]

q_bodies = |{}| Sql.from(notes({})).select(|n| { body: n.body }).ready()

q_all_notes = |{}| Sql.from(notes({})).select(|n| { id: n.id, tenant_id: n.tenant_id, body: n.body }).ready()

q_add_note = |body| note_new({}).insert({ body: body }).ready()

q_clear = |{}| Sql.delete(notes({}), |n| n.id > 0).ready()

## `INSERT .. SELECT`: the copies read only the tenant's rows and get its id (16 F-9.6).
copy_note : Note -> NewNote
copy_note = |n| { body: n.body }

q_copy_notes = |{}| note_new({}).insert_from(Sql.from(notes({})).select(copy_note)).ready()

tenant_pg : Sql.Prepared(TenantPg, out) -> R
tenant_pg = |p| rep(p, Tenancy.extras(7))

tenant_lite : Sql.Prepared(TenantLite, out) -> R
tenant_lite = |p| rep(p, Tenancy.extras(7))

tenant_cases : List(C)
tenant_cases = [
	both("tenant_read", "read", note_setup, note_seed, [], { pg: tenant_pg(q_bodies({})), lite: tenant_lite(q_bodies({})) }, ["{\"body\":\"a\"}", "{\"body\":\"c\"}"]),
	both("tenant_insert", "insert", note_setup, note_seed, [{ pg: tenant_pg(q_add_note("d")), lite: tenant_lite(q_add_note("d")) }], { pg: pg(q_all_notes({})), lite: lite(q_all_notes({})) }, ["{\"body\":\"a\",\"id\":1,\"tenant_id\":7}", "{\"body\":\"b\",\"id\":2,\"tenant_id\":8}", "{\"body\":\"c\",\"id\":3,\"tenant_id\":7}", "{\"body\":\"d\",\"id\":4,\"tenant_id\":7}"]),
	both("tenant_insert_from", "insert_from", note_setup, note_seed, [{ pg: tenant_pg(q_copy_notes({})), lite: tenant_lite(q_copy_notes({})) }], { pg: pg(q_all_notes({})), lite: lite(q_all_notes({})) }, ["{\"body\":\"a\",\"id\":1,\"tenant_id\":7}", "{\"body\":\"b\",\"id\":2,\"tenant_id\":8}", "{\"body\":\"c\",\"id\":3,\"tenant_id\":7}", "{\"body\":\"a\",\"id\":4,\"tenant_id\":7}", "{\"body\":\"c\",\"id\":5,\"tenant_id\":7}"]),
	both("tenant_delete", "delete", note_setup, note_seed, [{ pg: tenant_pg(q_clear({})), lite: tenant_lite(q_clear({})) }], { pg: pg(q_all_notes({})), lite: lite(q_all_notes({})) }, ["{\"body\":\"b\",\"id\":2,\"tenant_id\":8}"]),
	# A statement that needs the tenant, bound with no tenant: a `Bind` error that names it.
	golden("tenant_missing", "refusal", { ..case_of("tenant_missing", "refusal"), check: { steps: q_bodies_pg.to_sql(), params: q_bodies_pg.params() } }),
]

q_bodies_pg : Sql.Prepared(TenantPg, List({ body : Str }))
q_bodies_pg = q_bodies({})

# ---------------------------------------------------------------------------
# camelCase: Roc fields `userId` and `displayName` over the columns `user_id`
# and `display_name`. The package's DDL goes through the transform too.

Member : { userId : I64, displayName : Str }

members : {} -> Sql.Table(db, Member)
members = |{}| Sql.table("camel_users")

CamelPgT :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| camel_pg_config
}

## camelCase reads no shape, but a plugin with transforms needs the shape of
## every table of the schema list (03 R61).
shape_members : Sql.Table(Pg, Member)
shape_members = members({})

camel_pg_config : Sql.Config
camel_pg_config = Postgres.config_with([CamelCase.plugin], [Sql.shape(shape_members)])

CamelLiteT :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| camel_lite_config
}

camel_lite_config : Sql.Config
camel_lite_config = Sqlite.config_with([CamelCase.plugin], [Sql.shape(shape_members)])

CamelPg : Sql.Db(CamelPgT, Postgres.Caps({ camel_case : {} }))

CamelLite : Sql.Db(CamelLiteT, Sqlite.Caps({ camel_case : {} }))

member_def = |{}| members({}).define().primary_key(|m| m.userId).unique(|m| m.displayName).done()

pg_member_schema : List(Sql.Defined(CamelPg))
pg_member_schema = [member_def({})]

lite_member_schema : List(Sql.Defined(CamelLite))
lite_member_schema = [member_def({})]

member_setup : { pg : List(Str), lite : List(Str) }
member_setup = { pg: lines(Sql.schema_text(pg_member_schema)), lite: lines(Sql.schema_text(lite_member_schema)) }

member_seed : List(Str)
member_seed = ["INSERT INTO camel_users (user_id, display_name) VALUES (1, 'ann'), (2, 'bob')"]

q_member = |name| Sql.from(members({})).filter(|m| m.displayName == name).select(|m| { userId: m.userId, displayName: m.displayName }).ready()

q_members = |{}| Sql.from(members({})).select(|m| { userId: m.userId, displayName: m.displayName }).ready()

q_add_member = |id, name| Sql.insert(members({}), { userId: id, displayName: name }).on_conflict(|m| m.userId, |old, new| { ..old, displayName: new.displayName }).returning(|m| { userId: m.userId }).ready()

camel_pg : Sql.Prepared(CamelPg, out) -> R
camel_pg = |p| rep(p, [])

camel_lite : Sql.Prepared(CamelLite, out) -> R
camel_lite = |p| rep(p, [])

camel_cases : List(C)
camel_cases = [
	both("camel_read", "read", member_setup, member_seed, [], { pg: camel_pg(q_member("ann")), lite: camel_lite(q_member("ann")) }, ["{\"displayName\":\"ann\",\"userId\":1}"]),
	both("camel_upsert", "upsert", member_setup, member_seed, [{ pg: camel_pg(q_add_member(2, "bo")), lite: camel_lite(q_add_member(2, "bo")) }], { pg: camel_pg(q_members({})), lite: camel_lite(q_members({})) }, ["{\"displayName\":\"ann\",\"userId\":1}", "{\"displayName\":\"bo\",\"userId\":2}"]),
]

# ---------------------------------------------------------------------------
# FTS5 on SQLite: the virtual table is the plugin's setup DDL.

Doc : { title : Str, body : Str }

docs : {} -> Sql.Table(db, Doc)
docs = |{}| Sql.table("docs")

shape_docs : Sql.Table(Lite, Doc)
shape_docs = docs({})

FtsT :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| fts_config
}

fts_config : Sql.Config
fts_config = Sqlite.config([Fts5.plugin([Sql.shape(shape_docs)])])

Fts : Sql.Db(FtsT, Sqlite.Caps({ fts5 : {} }))

fts_setup_stmt : Sql.Prepared(Fts, {})
fts_setup_stmt = Sql.setup({})

fts_seed : List(Str)
fts_seed = ["INSERT INTO docs (title, body) VALUES ('Roc language', 'fast and friendly'), ('Rust', 'a systems language'), ('Roc tutorial', 'learn roc and roc again')"]

q_match = |q| Sql.from(docs({})).filter_with(|s, d| Fts5.matches(s, d, q)).select(|d| { title: d.title }).ready()

q_ranked = |q| Sql.from(docs({})).filter_with(|s, d| Fts5.matches(s, d, q)).select_with(|s, d| { title: d.title, rank: Fts5.bm25(s, d) }).order_by(|r| r.rank, Asc).ready()

q_marked = |q| Sql.from(docs({})).filter_with(|s, d| Fts5.matches(s, d, q)).select_with(|s, d| { mark: Fts5.highlight(s, d, 0, "[", "]") }).ready()

fts : Sql.Prepared(Fts, out) -> R
fts = |p| rep(p, [])

fts_setup : { pg : List(Str), lite : List(Str) }
fts_setup = { pg: [], lite: (fts_setup_stmt.to_sql() ?? []).map(|s| s.sql) }

fts_cases : List(C)
fts_cases = [
	lite_only("fts_match", "read", fts_setup, fts_seed, [], fts(q_match("language")), ["{\"title\":\"Roc language\"}", "{\"title\":\"Rust\"}"]),
	{ ..lite_only("fts_rank", "read", fts_setup, fts_seed, [fts(q_ranked("roc"))], fts(q_match("roc")), ["{\"title\":\"Roc language\"}", "{\"title\":\"Roc tutorial\"}"]), returning: Ok(["{\"rank\":-1.4728033472803347e-06,\"title\":\"Roc tutorial\"}", "{\"rank\":-1.0262390670553938e-06,\"title\":\"Roc language\"}"]), ordered: Bool.True },
	lite_only("fts_highlight", "read", fts_setup, fts_seed, [], fts(q_marked("friendly")), ["{\"mark\":\"fast and [friendly]\"}"]),
]

# ---------------------------------------------------------------------------
# pgvector: the golden SQL, and on PostgreSQL 15 with the extension (target
# `postgres+pgvector`, the image `pgvector/pgvector:pg15`, 03 R69).

Item : { id : I64, embedding : Pgvector.Vector }

items : {} -> Sql.Table(db, Item)
items = |{}| Sql.table("items")

VecT :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| vec_config
}

vec_config : Sql.Config
vec_config = Postgres.config([Pgvector.plugin])

Vec : Sql.Db(VecT, Postgres.Caps({ pgvector : {} }))

## SQLite with the pgvector plugin in its config, its dialects cleared (else
## the config is a conflict): the plugin's nodes list only PostgreSQL, so
## rendering one here is refused (`NoForm`).
VecLiteT :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| vec_lite_config
}

vec_lite_config : Sql.Config
vec_lite_config = Sqlite.config([{ ..Pgvector.plugin, dialects: [] }])

VecLite : Sql.Db(VecLiteT, Sqlite.Caps({ pgvector : {} }))

vec_items : Sql.Table(Vec, Item)
vec_items = items({})

q_knn = |target, k| Sql.from(vec_items).select_with(|s, i| { id: i.id, dist: Pgvector.cosine_distance(s, i.embedding, target) }).order_by(|r| r.dist, Asc).limit(k).ready()

q_near = |target| Sql.from(vec_items).filter_with(|s, i| Pgvector.l2_distance(s, i.embedding, target) < 0.5 and Pgvector.negative_inner_product(s, i.embedding, target) < 0).select(|i| { id: i.id }).ready()

q_add_item = |v| Sql.insert(vec_items, { id: 1, embedding: v }).ready()

vec_setup : Sql.Prepared(Vec, {})
vec_setup = Sql.setup({})

vec_lite_node : Sql.Prepared(VecLite, {})
vec_lite_node = Sql.from_ast(Select({ ..Ast.select, outputs: [{ alias: "d", value: Ext({ plugin: "pgvector", name: "cosine", args: [Literal(Text("[1]")), Literal(Text("[1]"))], attrs: [] }) }] }), |_| Ok({}))

probe : Pgvector.Vector
probe = Pgvector.Vector.from_list([1, 0.5])

vec : Sql.Prepared(Vec, out) -> R
vec = |p| rep(p, [])

vec_schema : List(Sql.Defined(Vec))
vec_schema = [vec_items.define().primary_key(|i| i.id).done()]

## The extension, then the table: `Sql.create` runs the setup statement first.
vec_engine_setup : { pg : List(Str), lite : List(Str) }
vec_engine_setup = { pg: (Sql.create(vec_schema).to_sql() ?? []).map(|st| st.sql), lite: [] }

## Three unit vectors, so each distance to `axis` is exact.
vec_seed : List(Str)
vec_seed = ["INSERT INTO items (id, embedding) VALUES (1, '[1,0]'), (2, '[0,1]'), (3, '[-1,0]')"]

axis : Pgvector.Vector
axis = Pgvector.Vector.from_list([1, 0])

vec_only : Str, Str, { pg : List(Str), lite : List(Str) }, List(Str), List(R), R, List(Str) -> C
vec_only = |name, shape, setup, seed, writes, check, want| { ..case_of(name, shape), on: ["postgres+pgvector"], setup, seed, writes: writes.map(|w| { pg: w, lite: nothing }), check, check_lite: nothing, want }

vec_cases : List(C)
vec_cases = [
	{ ..vec_only("pgvector_knn_engine", "read", vec_engine_setup, vec_seed, [vec(q_knn(axis, 2))], vec(q_near(axis)), ["{\"id\":1}"]), returning: Ok(["{\"dist\":0,\"id\":1}", "{\"dist\":1,\"id\":2}"]), ordered: Bool.True },
	vec_only("pgvector_insert_engine", "insert", vec_engine_setup, [], [vec(q_add_item(axis))], vec(q_knn(axis, 5)), ["{\"dist\":0,\"id\":1}"]),
	golden("pgvector_knn", "read", { ..case_of("pgvector_knn", "read"), check: vec(q_knn(probe, 3)) }),
	golden("pgvector_filter", "read", { ..case_of("pgvector_filter", "read"), check: vec(q_near(probe)) }),
	golden("pgvector_insert", "insert", { ..case_of("pgvector_insert", "insert"), check: vec(q_add_item(probe)) }),
	golden("pgvector_setup", "setup", { ..case_of("pgvector_setup", "setup"), check: vec(vec_setup) }),
	golden("pgvector_node_on_sqlite", "refusal", { ..case_of("pgvector_node_on_sqlite", "refusal"), check: rep(vec_lite_node, []) }),
]

# ---------------------------------------------------------------------------
# The toy dialect, a third dialect outside the package: its SQL runs on
# SQLite (`:p1` placeholders), and its migration plan is the SQLite kind
# (`Adapter.alter: Rebuild`).

ToyDb : Toy.Db({})

Score : { id : I64, player : Str, points : I64, bonus : Try(I64, [Null]) }

NewScore : { id ?: I64, player : Str, points ?: I64, bonus : Try(I64, [Null]) }

scores : {} -> Sql.Table(db, Score)
scores = |{}| Sql.table("scores")

score_new : {} -> Sql.Into(db, Score, NewScore)
score_new = |{}| scores({}).into()

score_def = |{}| scores({}).define().identity(|s| s.id).default(|s| s.points, 0).insert_type(score_new({})).done()

toy_schema : List(Sql.Defined(ToyDb))
toy_schema = [score_def({})]

toy_schema_v2 : List(Sql.Defined(ToyDb))
toy_schema_v2 = [scores({}).define().identity(|s| s.id).default(|s| s.points, 0).index(|s| s.player).insert_type(score_new({})).done()]

toy_setup : { pg : List(Str), lite : List(Str) }
toy_setup = { pg: [], lite: lines(Sql.schema_text(toy_schema)) }

q_high = |min| Sql.from(scores({})).filter(|s| s.points >= min and (s.bonus == Ok(min) or s.points > min)).select(|s| { player: s.player }).ready()

q_add_scores = |rows| score_new({}).insert_many(rows).ready()

new_scores : List(NewScore)
new_scores = [{ player: "ann", points: 5, bonus: Err(Null) }, { player: "bob", bonus: Ok(2) }, { player: "cy", points: 9, bonus: Ok(1) }]

q_players = |{}| Sql.from(scores({})).select(|s| { player: s.player, points: s.points }).ready()

toy : Sql.Prepared(ToyDb, out) -> R
toy = |p| rep(p, [])

toy_plan : List(Str)
toy_plan = match Sql.plan("", toy_schema) {
	Ok(first) =>
		match Sql.plan(first.snapshot(KeepData), toy_schema_v2) {
			Ok(second) => lines(first.to_file("0001_init", KeepData)).concat(lines(second.to_file("0002_index", KeepData)))
			Err(Db(e)) => ["PLAN ERROR: ${Str.inspect(e)}"]
		}
	Err(Db(e)) => ["PLAN ERROR: ${Str.inspect(e)}"]
}

toy_cases : List(C)
toy_cases = [
	lite_only("toy_read", "read", toy_setup, ["INSERT INTO scores (player, points, bonus) VALUES ('ann', 5, NULL), ('bob', 3, 3), ('cy', 9, 1)"], [], toy(q_high(3)), ["{\"player\":\"ann\"}", "{\"player\":\"bob\"}", "{\"player\":\"cy\"}"]),
	lite_only("toy_insert_many", "insert", toy_setup, [], [toy(q_add_scores(new_scores))], toy(q_players({})), ["{\"player\":\"ann\",\"points\":5}", "{\"player\":\"bob\",\"points\":0}", "{\"player\":\"cy\",\"points\":9}"]),
	golden("toy_plan", "plan", { ..case_of("toy_plan", "plan"), setup: { pg: [], lite: toy_plan } }),
]

# ---------------------------------------------------------------------------
# The lines.

## One statement: its steps, and the values `run!` binds.
R : { steps : Try(List(Sql.Step), [Db(Sql.Error)]), params : Try(List(List(Dialect.Param)), [Db(Sql.Error)]) }

rep : Sql.Prepared(Sql.Db(d, c), out), List({ name : Str, value : Dialect.Param }) -> R where [d.Sql.Dialect]
rep = |p, extras| { steps: p.to_sql(), params: p.params_with(extras) }

pg : Sql.Prepared(Pg, out) -> R
pg = |p| rep(p, [])

lite : Sql.Prepared(Lite, out) -> R
lite = |p| rep(p, [])

## A case: per target (`pg` and `lite` in each pair) its statements.
C : {
	name : Str,
	shape : Str,
	on : List(Str),
	setup : { pg : List(Str), lite : List(Str) },
	seed : List(Str),
	writes : List({ pg : R, lite : R }),
	returning : Try(List(Str), [None]),
	ordered : Bool,
	check : R,
	check_lite : R,
	want : List(Str),
}

nothing : R
nothing = { steps: Ok([]), params: Ok([]) }

case_of : Str, Str -> C
case_of = |name, shape| { name, shape, on: ["golden"], setup: { pg: [], lite: [] }, seed: [], writes: [], returning: Err(None), ordered: Bool.False, check: nothing, check_lite: nothing, want: [] }

both : Str, Str, { pg : List(Str), lite : List(Str) }, List(Str), List({ pg : R, lite : R }), { pg : R, lite : R }, List(Str) -> C
both = |name, shape, setup, seed, writes, check, want| { ..case_of(name, shape), on: ["postgres", "sqlite"], setup, seed, writes, check: check.pg, check_lite: check.lite, want }

lite_only : Str, Str, { pg : List(Str), lite : List(Str) }, List(Str), List(R), R, List(Str) -> C
lite_only = |name, shape, setup, seed, writes, check, want| { ..case_of(name, shape), on: ["sqlite"], setup, seed, writes: writes.map(|w| { pg: nothing, lite: w }), check: nothing, check_lite: check, want }

golden : Str, Str, C -> C
golden = |_, _, c| { ..c, check_lite: c.check }

lines : Str -> List(Str)
lines = |text| text.split_on("\n").keep_if(|l| !l.is_empty())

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

steps_json : R -> Str
steps_json = |r| match (r.steps, r.params) {
	(Ok(steps), Ok(params)) => json_list(steps.map_with_index(|s, i| "{\"sql\":${js(s.sql)},\"params\":${json_list((params.get(i) ?? []).map(param_json))}}"))
	(Err(Db(e)), _) | (_, Err(Db(e))) => json_list(["{\"sql\":${js("RENDER ERROR: ${Str.inspect(e)}")},\"params\":[]}"])
}

line : C, Str -> Str
line = |c, target| {
	lite_side = !target.starts_with("postgres")
	writes = c.writes.map(|w| if (lite_side) w.lite else w.pg)
	check = if (lite_side) c.check_lite else c.check
	fields = [
		"\"case\":${js(c.name)}",
		"\"shape\":${js(c.shape)}",
		"\"target\":${js(target)}",
		"\"setup\":${json_list((if (lite_side) c.setup.lite else c.setup.pg).map(js))}",
		"\"seed\":${json_list(c.seed.map(js))}",
		"\"writes\":${json_list(writes.map(steps_json))}",
		"\"returning\":${
			match c.returning {
				Ok(rows) => json_list(rows)
				Err(_) => "null"
			}
		}",
		"\"ordered\":${if (c.ordered) "true" else "false"}",
		"\"check\":${steps_json(check)}",
		"\"expect_objects\":${json_list(c.want)}",
	]
	"{${Str.join_with(fields, ",")}}"
}

cases : List(C)
cases = soft_cases.concat(tenant_cases).concat(camel_cases).concat(fts_cases).concat(vec_cases).concat(toy_cases)

main! = |_args| {
	for c in cases {
		for target in c.on {
			echo!("${line(c, target)}\n")
		}
	}
	Ok({})
}
