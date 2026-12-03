# The differential cases of Phase 1, rendered for each dialect: one JSON line
# per case and target, read by tests/differential.py, which runs the SQL on
# PostgreSQL 15, SQLite 3.37.2, the system SQLite and DuckDB 2.0.1 (12.2, the
# relay's `--lib` mode) and compares the rows with
# the ones Roc expects. Its output is also the golden file
# tests/expected/differential.jsonl.
# Run: roc tests/differential/main.roc
app [] { sql: "../../src/internal.roc" }

import sql.Ast
import sql.Dialect
import sql.Sql
import sql.Postgres
import sql.Sqlite
import sql.Duckdb
import sql.Mysql
import sql.Mssql
import Case
import Polarity
import Rules
import SecondCases
import Translated

## A test plugin: a node on both dialects, a node on PostgreSQL only, and the
## tenancy transform of 05 §7.5, which asks for the run-time value `tenant`.
demo : Dialect.Plugin
demo = {
	..Dialect.plugin("demo", "demo"),
	extras: [{ name: "tenant", ty: BigInt }],
	nodes: [
		{ name: "twice", dialects: ["postgres", "sqlite", "duckdb", "mysql", "mssql"], render: |_r, _node, args| one_arg(args, |x| Dialect.Pieces.concat([Dialect.Pieces.text("("), x, Dialect.Pieces.text(" * 2)")])) },
		{ name: "pg_abs", dialects: ["postgres"], render: |_r, _node, args| one_arg(args, |x| Dialect.Pieces.concat([Dialect.Pieces.text("abs("), x, Dialect.Pieces.text(")")])) },
	],
	transforms: [|_context, s| Ast.map_selects(s, tenancy)],
}

one_arg : List(Dialect.Pieces), (Dialect.Pieces -> Dialect.Pieces) -> Try(Dialect.Pieces, Dialect.RenderError)
one_arg = |args, f| match args {
	[x] => Ok(f(x))
	_ => Err(Invalid("the node takes one argument"))
}

## Every read of the table `tenanted` (not a CTE of that name) gets `tenant = <tenant>`.
tenancy : Ast.Scope, Ast.Select -> Ast.Select
tenancy = |scope, q| match q.source {
	Ok(Table(t)) if t.name == "tenanted" and !scope.ctes.contains(t.name) => {
		test = Compare({ op: Eq, left: Column({ source: t.alias, name: "tenant" }), right: Extra({ name: "tenant", ty: BigInt }) })
		{
			..q,
			filter: match q.filter {
				Ok(f) => Ok(And([f, test]))
				Err(_) => Ok(test)
			},
		}
	}
	_ => q
}

PgApp :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| pg_config
}

pg_config : Sql.Config
pg_config = Postgres.config([demo])

LiteApp :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| lite_config
}

lite_config : Sql.Config
lite_config = Sqlite.config([demo])

LiteJsonApp :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| lite_json_config
}

lite_json_config : Sql.Config
lite_json_config = Sqlite.config([Sqlite.json1, demo])

DuckApp :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| duck_config
}

duck_config : Sql.Config
duck_config = Duckdb.config([demo])

MyApp :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| my_config
}

my_config : Sql.Config
my_config = Mysql.config([demo])

My : Mysql.Db({})

MsApp :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| ms_config
}

ms_config : Sql.Config
ms_config = Mssql.config([demo])

Ms : Mssql.Db({})

MsT : Sql.Db(MsApp, Mssql.Caps({ demo : {} }))

MyT : Sql.Db(MyApp, Mysql.Caps({ demo : {} }))

Pg : Postgres.Db({})

Duck : Duckdb.Db({})

DuckT : Sql.Db(DuckApp, Duckdb.Caps({ demo : {} }))

Lite : Sqlite.Db({})

PgT : Sql.Db(PgApp, Postgres.Caps({ demo : {} }))

LiteT : Sql.Db(LiteApp, Sqlite.Caps({ demo : {} }))

LiteJsonT : Sql.Db(LiteJsonApp, Sqlite.Caps({ json1 : {}, demo : {} }))

Steps : Try(List(Sql.Step), [Db(Sql.Error)])

no_read : List(Dialect.Reply) -> Try({}, Sql.Error)
no_read = |_| Err(Unsupported("decoding arrives in Phase 4"))

pg_plain : Ast.Stmt -> Sql.Prepared(Pg, {})
pg_plain = |s| Sql.from_ast(s, no_read)

lite_plain : Ast.Stmt -> Sql.Prepared(Lite, {})
lite_plain = |s| Sql.from_ast(s, no_read)

pg_app : Ast.Stmt -> Sql.Prepared(PgT, {})
pg_app = |s| Sql.from_ast(s, no_read)

lite_app : Ast.Stmt -> Sql.Prepared(LiteT, {})
lite_app = |s| Sql.from_ast(s, no_read)

duck_plain : Ast.Stmt -> Sql.Prepared(Duck, {})
duck_plain = |s| Sql.from_ast(s, no_read)

duck_app : Ast.Stmt -> Sql.Prepared(DuckT, {})
duck_app = |s| Sql.from_ast(s, no_read)

my_plain : Ast.Stmt -> Sql.Prepared(My, {})
my_plain = |s| Sql.from_ast(s, no_read)

my_app : Ast.Stmt -> Sql.Prepared(MyT, {})
my_app = |s| Sql.from_ast(s, no_read)

ms_plain : Ast.Stmt -> Sql.Prepared(Ms, {})
ms_plain = |s| Sql.from_ast(s, no_read)

ms_app : Ast.Stmt -> Sql.Prepared(MsT, {})
ms_app = |s| Sql.from_ast(s, no_read)

lite_json_app : Ast.Stmt -> Sql.Prepared(LiteJsonT, {})
lite_json_app = |s| Sql.from_ast(s, no_read)

## The finished steps of one statement for one target.
render : Str, Bool, Ast.Stmt -> Steps
render = |target, plain, s| match (target, plain) {
	("postgres", Bool.True) => pg_plain(s).to_sql()
	("postgres", Bool.False) => pg_app(s).to_sql()
	("sqlite", Bool.True) => lite_plain(s).to_sql()
	("sqlite", Bool.False) => lite_app(s).to_sql()
	("sqlite+json1", _) => lite_json_app(s).to_sql()
	("duckdb", Bool.True) => duck_plain(s).to_sql()
	("duckdb", Bool.False) => duck_app(s).to_sql()
	("mysql", Bool.True) => my_plain(s).to_sql()
	("mysql", Bool.False) => my_app(s).to_sql()
	("mssql", Bool.True) => ms_plain(s).to_sql()
	("mssql", Bool.False) => ms_app(s).to_sql()
	_ => Err(Db(Unsupported("unknown target ${target}")))
}

ty_json : Ast.SqlType -> Str
ty_json = |ty| Case.js(Str.inspect(ty))

step_json : Sql.Step -> Str
step_json = |step| {
	plan = step.plan.map(
		|slot| match slot.from {
			Input(k) => "{\"input\":${k.to_str()},\"type\":${ty_json(slot.ty)}}"
			Pre(k) => "{\"pre\":${k.to_str()},\"type\":${ty_json(slot.ty)}}"
			Extra(name) => "{\"extra\":${Case.js(name)},\"type\":${ty_json(slot.ty)}}"
		},
	)
	"{\"sql\":${Case.js(step.sql)},\"plan\":${Case.json_list(plan)}}"
}

error_text : Sql.Error -> Str
error_text = |e| match e {
	Unsupported(why) => why
	other => Str.inspect(other)
}

## One JSON line for a case on one target.
line : Case.T, Str -> Str
line = |c, target| {
	rendered = c.stmts.map_try(|s| render(target, c.plain, s)).map_ok(|xs| xs.join_map(|x| x))
	steps = match rendered {
		Ok(xs) => Case.json_list(xs.map(step_json))
		Err(_) => "[]"
	}
	error = match rendered {
		Ok(_) => "null"
		Err(Db(e)) => Case.js(error_text(e))
	}
	extras = Case.json_list(c.extras.map(|x| "[${Case.js(x.name)},${Case.value_json(x.value)}]"))
	expect_rows = Case.json_list(c.want.map(|row| Case.json_list(row.map(Case.js))))
	fields = [
		"\"case\":${Case.js(c.name)}",
		"\"rule\":${Case.js(c.rule)}",
		"\"target\":${Case.js(target)}",
		"\"fixture\":${Case.js(c.fixture)}",
		"\"steps\":${steps}",
		"\"render_error\":${error}",
		"\"expect_error\":${if (c.error == "") "null" else Case.js(c.error)}",
		"\"inputs\":${Case.json_list(c.inputs.map(Case.value_json))}",
		"\"extras\":${extras}",
		"\"check\":${if (c.check == "") "null" else Case.js(c.check)}",
		"\"ordered\":${if (c.ordered) "true" else "false"}",
		"\"expect\":${expect_rows}",
	]
	"{${Str.join_with(fields, ",")}}\n"
}

## One JSON line for a translated case on one target (Phase 2): the rows are
## JSON objects, as plain Roc encodes the result records.
tr_line : Case.Tr, Case.R -> Str
tr_line = |c, r| {
	steps = match r.steps {
		Ok(xs) => Case.json_list(xs.map_with_index(|step, i| step_values_json(step, r.params.get(i) ?? [])))
		Err(_) => "[]"
	}
	error = match r.steps {
		Ok(_) => "null"
		Err(Db(e)) => Case.js(error_text(e))
	}
	fields = [
		"\"case\":${Case.js(c.name)}",
		"\"rule\":${Case.js(c.rule)}",
		"\"target\":${Case.js(r.target)}",
		"\"fixture\":${Case.js(c.fixture)}",
		"\"steps\":${steps}",
		"\"render_error\":${error}",
		"\"expect_error\":null",
		"\"inputs\":${Case.json_list(r.inputs.map(Case.input_json))}",
		"\"extras\":[]",
		"\"check\":null",
		"\"ordered\":${if (c.ordered) "true" else "false"}",
		"\"expect_objects\":[${Str.join_with(c.want, ",")}]",
	]
	paged = if (c.all_steps) ["\"all_steps\":true"] else []
	"{${Str.join_with(fields.concat(paged), ",")}}\n"
}

## A step, with its bound values when its plan reads values bound before it
## (`Pre(k)`: a dynamic statement, built when the program runs).
step_values_json : Sql.Step, List(Dialect.Param) -> Str
step_values_json = |step, values| {
	pre = step.plan.any(
		|slot| match slot.from {
			Pre(_) => Bool.True
			_ => Bool.False
		},
	)
	if pre {
		"${step_json(step).drop_suffix("}")},\"values\":${Case.json_list(values.map(Case.param_json))}}"
	} else {
		step_json(step)
	}
}

main! = |_args| {
	for c in Polarity.cases.concat(Rules.cases).concat(SecondCases.rules) {
		for target in c.on {
			echo!(line(c, target))
		}
	}
	for c in Translated.cases.concat(SecondCases.translated) {
		for r in c.renders {
			echo!(tr_line(c, r))
		}
	}
	Ok({})
}

# Golden texts of the rendering rules (05 §5.5) that the JSON lines do not show at a glance.
sql_of : Steps -> Str
sql_of = |steps| match steps {
	Ok(xs) => Str.join_with(xs.map(|x| x.sql), "; ")
	Err(Db(e)) => "ERROR: ${error_text(e)}"
}

first_sql : Str, Str -> Str
first_sql = |name, target| match Polarity.cases.concat(Rules.cases).concat(SecondCases.rules).find_first(|c| c.name == name) {
	Ok(c) => match c.stmts.last() {
		Ok(s) => sql_of(render(target, c.plain, s))
		Err(_) => "no statement"
	}
	Err(_) => "no case ${name}"
}

expect first_sql("c08", "postgres") == "SELECT \"t1\".\"id\" AS \"id\" FROM \"t\" AS \"t1\" WHERE ((\"t1\".\"a\" = \"t1\".\"c\") OR (NOT (\"t1\".\"b\" IS NOT DISTINCT FROM \"t1\".\"c\")))"
expect first_sql("c08", "sqlite") == "SELECT \"t1\".\"id\" AS \"id\" FROM \"t\" AS \"t1\" WHERE ((\"t1\".\"a\" = \"t1\".\"c\") OR (NOT (\"t1\".\"b\" IS \"t1\".\"c\")))"
expect first_sql("compound_nested_left", "postgres") == "SELECT * FROM (SELECT \"t1\".\"id\" AS \"id\" FROM \"p\" AS \"t1\" WHERE (\"t1\".\"id\" IN (1, 2)) UNION SELECT \"t1\".\"id\" AS \"id\" FROM \"p\" AS \"t1\" WHERE (\"t1\".\"id\" IN (3))) AS \"arm\" INTERSECT SELECT \"t1\".\"id\" AS \"id\" FROM \"p\" AS \"t1\" WHERE (\"t1\".\"id\" IN (2, 3, 4))"
expect first_sql("compound_arm_limit", "sqlite") == "SELECT * FROM (SELECT \"t1\".\"id\" AS \"id\" FROM \"p\" AS \"t1\" ORDER BY \"t1\".\"score\" DESC LIMIT 2) AS \"arm\" UNION SELECT \"t1\".\"id\" AS \"id\" FROM \"p\" AS \"t1\" WHERE (\"t1\".\"id\" IN (1))"
expect first_sql("compound_order_names", "postgres").ends_with(" ORDER BY \"n\" DESC")
expect first_sql("compound_order_expression", "sqlite") == "ERROR: ORDER BY on a set operation names output columns only"
expect first_sql("returning_unqualified", "sqlite") == "UPDATE \"p\" AS \"t1\" SET \"score\" = (\"t1\".\"score\" + 1) WHERE (\"t1\".\"id\" = 1) RETURNING \"id\" AS \"id\", \"score\" AS \"score\""
expect first_sql("insert_select_conflict", "sqlite") == "INSERT INTO \"w\" AS \"t1\" (\"id\", \"a\") SELECT \"t2\".\"id\" AS \"id\", \"t2\".\"score\" AS \"a\" FROM \"p\" AS \"t2\" WHERE 1 ON CONFLICT (\"id\") DO NOTHING"
expect first_sql("insert_select_conflict", "postgres").contains(" WHERE TRUE ON CONFLICT")
expect first_sql("joined_delete", "postgres") == "DELETE FROM \"w\" AS \"t1\" WHERE EXISTS (SELECT 1 FROM \"p\" AS \"t2\" WHERE ((\"t1\".\"id\" = \"t2\".\"id\") AND (\"t2\".\"team\" = 1)))"
expect first_sql("upsert_target", "postgres") == "INSERT INTO \"w\" AS \"t1\" (\"id\", \"a\") VALUES (1, 100), (9, 9) ON CONFLICT (\"id\") DO UPDATE SET \"a\" = (\"excluded\".\"a\" + \"t1\".\"a\")"
expect first_sql("upsert_no_target", "postgres") == "ERROR: ON CONFLICT DO UPDATE needs a conflict target"
expect first_sql("absent_fields", "postgres") == "INSERT INTO \"w\" AS \"t1\" (\"id\", \"a\", \"b\") VALUES (10, DEFAULT, 'x'), (11, 5, DEFAULT), (12, DEFAULT, 'y'), (13, DEFAULT, DEFAULT)"
# One statement per run of consecutive rows of a shape, so rows keep input order (12 F-5.4).
expect first_sql("absent_fields", "sqlite") == "INSERT INTO \"w\" AS \"t1\" (\"id\", \"b\") VALUES (10, 'x'); INSERT INTO \"w\" AS \"t1\" (\"id\", \"a\") VALUES (11, 5); INSERT INTO \"w\" AS \"t1\" (\"id\", \"b\") VALUES (12, 'y'); INSERT INTO \"w\" AS \"t1\" (\"id\") VALUES (13)"
expect first_sql("typed_output_literal", "postgres") == "WITH RECURSIVE \"r\"(\"n\") AS (SELECT CAST(0 AS BIGINT) AS \"n\" UNION ALL SELECT (\"r1\".\"n\" + $1::BIGINT) AS \"n\" FROM \"r\" AS \"r1\" WHERE (\"r1\".\"n\" < 3)) SELECT \"r2\".\"n\" AS \"n\" FROM \"r\" AS \"r2\""
expect first_sql("sum_avg", "postgres") == "SELECT COALESCE(CAST(sum(\"t1\".\"score\") AS BIGINT), 0) AS \"s\", CAST(avg(\"t1\".\"score\") AS DOUBLE PRECISION) AS \"a\", count(*) AS \"n\" FROM \"p\" AS \"t1\" WHERE (\"t1\".\"team\" = 1)"
expect first_sql("sum_avg", "sqlite") == "SELECT COALESCE(CAST(sum(\"t1\".\"score\") AS INTEGER), 0) AS \"s\", CAST(avg(\"t1\".\"score\") AS REAL) AS \"a\", count(*) AS \"n\" FROM \"p\" AS \"t1\" WHERE (\"t1\".\"team\" = 1)"
# 200 nested conditions render as one flat list: one opening parenthesis for the list.
expect first_sql("flat_and", "postgres").contains("WHERE ((\"t1\".\"id\" <> 1000) AND (\"t1\".\"id\" <> 1001) AND ")
expect first_sql("not_in_null_set", "postgres") == "SELECT \"t1\".\"x\" AS \"x\" FROM \"vals\" AS \"t1\" WHERE (NOT EXISTS (SELECT 1 FROM (SELECT \"t2\".\"team\" AS \"team\" FROM \"p\" AS \"t2\") AS \"nin\" WHERE (\"nin\".\"team\" IS NOT DISTINCT FROM \"t1\".\"x\")))"
expect first_sql("offset_without_limit", "sqlite").ends_with(" ORDER BY \"t1\".\"id\" ASC LIMIT -1 OFFSET ?1")
expect first_sql("offset_without_limit", "postgres").ends_with(" ORDER BY \"t1\".\"id\" ASC OFFSET $1::BIGINT")
expect first_sql("order_by_param", "postgres") == "ERROR: ORDER BY a parameter or a literal sorts by a constant"
expect first_sql("typed_slot", "postgres") == "SELECT $1::TEXT AS \"v\""
expect first_sql("typed_slot", "sqlite") == "SELECT ?1 AS \"v\""
expect first_sql("jsonb_exists", "postgres") == "SELECT jsonb_exists(CAST('{\"k\": 1}' AS JSONB), $1::TEXT) AS \"v\""
expect first_sql("identifier_quoting", "sqlite") == "SELECT \"t 1\".\"we\"\"ird\" AS \"o\"\"k\", \"t 1\".\"select\" AS \"from\" FROM \"q\"\"t\" AS \"t 1\""
expect first_sql("placeholder_numbering", "postgres").ends_with("WHERE ((\"t1\".\"score\" > $1::BIGINT) AND (\"t1\".\"id\" < $2::BIGINT) AND (\"t1\".\"score\" <> $1::BIGINT))")
expect first_sql("literals", "postgres") == "SELECT NULL AS \"null\", TRUE AS \"yes\", FALSE AS \"no\", 'it''s ✓' AS \"text\", CAST(-5 AS BIGINT) AS \"int\", 2.25 AS \"dec\", 1.5 AS \"float\", ('\\x00ff27'::BYTEA = $1::BYTEA) AS \"bytes\""
expect first_sql("literals_no_dec", "sqlite") == "SELECT NULL AS \"null\", 1 AS \"yes\", 0 AS \"no\", 'it''s ✓' AS \"text\", CAST(-5 AS INTEGER) AS \"int\", 1.5 AS \"float\", (X'00ff27' = ?1) AS \"bytes\""
expect first_sql("literal_dec_refused", "sqlite") == "ERROR: Dec (SQLite has no exact decimal type; until the Dec storage choices of 05 §8 exist, store an I64 in fixed units or an F64) has no form on sqlite"
expect first_sql("list_param", "sqlite+json1").ends_with("WHERE (\"t1\".\"id\" IN (SELECT value FROM json_each(?1)))")
expect first_sql("list_param", "postgres").ends_with("WHERE (\"t1\".\"id\" = ANY($1::BIGINT[]))")
expect first_sql("list_param_refused", "sqlite") == "ERROR: a list bound as one parameter (`IN` over a captured list) needs the capability `json1`, which this sqlite database type does not declare"
expect first_sql("extra_from_transform", "postgres").ends_with("WHERE ((\"t1\".\"id\" > $1::BIGINT) AND (\"t1\".\"tenant\" = $2::BIGINT))")
expect first_sql("ext_node", "sqlite").starts_with("SELECT (\"t1\".\"score\" * 2) AS \"v\"")
# SQL Server (19 §4): contexts, MERGE, OFFSET .. FETCH, OUTPUT.
expect first_sql("c08", "mssql") == "SELECT [t1].[id] AS [id] FROM [t] AS [t1] WHERE (([t1].[a] = [t1].[c]) OR (NOT ([t1].[b] IS NOT DISTINCT FROM [t1].[c])))"
expect first_sql("upsert_target", "mssql") == "MERGE INTO [w] WITH (HOLDLOCK) AS [t1] USING (VALUES (1, 100), (9, 9)) AS [reify_src] ([id], [a]) ON ([t1].[id] = [reify_src].[id]) WHEN MATCHED THEN UPDATE SET [a] = ([reify_src].[a] + [t1].[a]) WHEN NOT MATCHED THEN INSERT ([id], [a]) VALUES ([reify_src].[id], [reify_src].[a]);"
expect first_sql("offset_without_limit", "mssql").ends_with(" ORDER BY [t1].[id] ASC OFFSET @p1 ROWS")
expect first_sql("returning_unqualified", "mssql") == "UPDATE [t1] SET [score] = ([t1].[score] + 1) OUTPUT INSERTED.[id] AS [id], INSERTED.[score] AS [score] FROM [p] AS [t1] WHERE ([t1].[id] = 1)"
expect first_sql("list_param", "mssql").ends_with("WHERE ([t1].[id] IN (SELECT [j].[v] FROM OPENJSON(@p1) WITH ([v] BIGINT '$') AS [j]))")
