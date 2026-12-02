## One or more cases for every rendering rule of 05 §5.5, and for the renderer
## features the Phase 1 exit test names: identifier quoting, placeholder
## numbering, literals, list parameters and the `json1` capability, extras from
## a transform, and a plugin's `Ext` node. Every rule has a case that runs on the
## engines; a rule that refuses also has a case that expects the refusal.
##
## The fixture `people` (tests/differential.py) holds:
##   p (id, name, team, score):  (1 ann 1 2) (2 bob 1 3) (3 cy 2 10) (4 di NULL 7) (5 ed 2 1)
##   vals (x):                   1, 3, NULL
##   w (id, a DEFAULT 7, b DEFAULT 'd'):  (1 1 one) (2 2 two) (3 NULL three)
##   tenanted (id, tenant, name): (1 7 x) (2 8 y) (3 7 z)
import sql.Ast
import sql.Bind
import Case

Rules :: {}.{

	cases : List(Case.T)
	cases = [
		# Wrap every nested compound in a derived table: the engines group
		# `A UNION B INTERSECT C` differently.
		{ ..Rules.people, name: "compound_nested_left", rule: "wrap_nested_compound", stmts: [Rules.compound(Intersect, Rules.compound(Union, Rules.ids([1, 2]), Rules.ids([3])), Rules.ids([2, 3, 4]))], want: Rules.rows([[2], [3]]) },
		{ ..Rules.people, name: "compound_nested_right", rule: "wrap_nested_compound", stmts: [Rules.compound(Union, Rules.ids([1]), Rules.compound(Intersect, Rules.ids([2, 3]), Rules.ids([3, 4])))], want: Rules.rows([[1], [3]]) },
		# Wrap an arm with its own ORDER BY or LIMIT.
		{ ..Rules.people, name: "compound_arm_limit", rule: "wrap_arm_order_limit", stmts: [Rules.compound(Union, Rules.select({ ..Ast.select, outputs: [Case.out("id", Rules.p("id"))], source: Rules.from_p, order_by: [Case.desc(Rules.p("score"))], limit: Ok(Case.int(2)) }), Rules.ids([1]))], want: Rules.rows([[1], [3], [4]]) },
		# ORDER BY on a compound uses output names only.
		{ ..Rules.people, name: "compound_order_names", rule: "compound_order_by_names", ordered: Bool.True, stmts: [Rules.names_union([Case.desc(Case.col("", "n"))])], want: [["ed"], ["cy"], ["bob"], ["ann"]] },
		{ ..Rules.people, name: "compound_order_expression", rule: "compound_order_by_names", stmts: [Rules.names_union([Case.desc(Rules.p("name"))])], error: "ORDER BY on a set operation names output columns only" },
		# RETURNING renders unqualified columns.
		{ ..Rules.people, name: "returning_unqualified", on: ["postgres", "sqlite", "duckdb"], rule: "returning_unqualified", stmts: [Update({ ctes: [], schema: "", table: "p", alias: "t1", set: [{ column: "score", value: Arith({ op: Add, left: Rules.p("score"), right: Case.int(1) }) }], from: Err(None), filter: Ok(Case.cmp(Eq, Rules.p("id"), Case.int(1))), returning: [Case.out("id", Rules.p("id")), Case.out("score", Rules.p("score"))] })], want: [["1", "3"]] },
		# INSERT .. SELECT .. ON CONFLICT emits WHERE TRUE.
		{ ..Rules.people, name: "insert_select_conflict", on: ["postgres", "sqlite", "duckdb"], rule: "insert_select_where_true", stmts: [Insert({ ctes: [], schema: "", table: "w", alias: "t1", columns: ["id", "a"], rows: Query(Select({ ..Ast.select, outputs: [Case.out("id", Case.col("t2", "id")), Case.out("a", Case.col("t2", "score"))], source: Case.table("p", "t2") })), conflict: Ok({ target: ["id"], action: Nothing, filter: Err(None) }), returning: [] })], check: "SELECT id, a, b FROM w ORDER BY id", ordered: Bool.True, want: [["1", "1", "one"], ["2", "2", "two"], ["3", "NULL", "three"], ["4", "7", "d"], ["5", "1", "d"]] },
		# A joined delete renders DELETE .. WHERE EXISTS on both.
		{ ..Rules.people, name: "joined_delete", rule: "joined_delete_exists", stmts: [Delete({ ctes: [], schema: "", table: "w", alias: "t1", using: Case.table("p", "t2"), filter: Ok(And([Case.cmp(Eq, Case.col("t1", "id"), Case.col("t2", "id")), Case.cmp(Eq, Case.col("t2", "team"), Case.int(1))])), returning: [] })], check: "SELECT id FROM w ORDER BY id", ordered: Bool.True, want: [["3"]] },
		# DO UPDATE always names a conflict target.
		{ ..Rules.people, name: "upsert_target", on: ["postgres", "sqlite", "duckdb"], rule: "do_update_target", stmts: [Rules.upsert(["id"])], check: "SELECT id, a FROM w ORDER BY id", ordered: Bool.True, want: [["1", "101"], ["2", "2"], ["3", "NULL"], ["9", "9"]] },
		# MySQL (19 G27, G29, 03 R122): no RETURNING, no conflict target, no DO NOTHING; an
		# upsert with no target is ON DUPLICATE KEY UPDATE, which fires on any unique key.
		{ ..Rules.people, name: "returning_refused_mysql", rule: "returning_unqualified", on: ["mysql"], stmts: [Update({ ctes: [], schema: "", table: "p", alias: "t1", set: [{ column: "score", value: Case.int(1) }], from: Err(None), filter: Err(None), returning: [Case.out("id", Rules.p("id"))] })], error: "RETURNING needs the capability `returning`" },
		{ ..Rules.people, name: "upsert_target_mysql", rule: "do_update_target", on: ["mysql"], stmts: [Rules.upsert(["id"])], error: "ON DUPLICATE KEY UPDATE fires on any unique key" },
		{ ..Rules.people, name: "on_duplicate_key", rule: "on_duplicate_key", on: ["mysql"], stmts: [Rules.upsert([])], check: "SELECT id, a FROM w ORDER BY id", ordered: Bool.True, want: [["1", "101"], ["2", "2"], ["3", "NULL"], ["9", "9"]] },
		# MySQL's lowerings (19 G7, G10, G17, G26, G3): a recursion of 2,000
		# levels; LIMIT inside IN; text compares exactly; literals with `\`
		# and `'`; a sum above 2^31 and an average of integers.
		{ ..Case.base, name: "recursion_2000", rule: "mysql_lowerings", stmts: [Rules.deep(2000)], want: [["2001"]] },
		{ ..Rules.people, name: "limit_in_subquery", rule: "mysql_lowerings", stmts: [Rules.select({ ..Ast.select, outputs: [Case.out("id", Rules.p("id"))], source: Rules.from_p, filter: Ok(InQuery({ value: Rules.p("id"), body: Rules.select({ ..Ast.select, outputs: [Case.out("id", Case.col("t2", "id"))], source: Case.table("p", "t2"), order_by: [Case.desc(Case.col("t2", "score"))], limit: Ok(Case.int(2)) }) })) })], want: Rules.rows([[3], [4]]) },
		{ ..Case.base, name: "text_exact", rule: "mysql_lowerings", on: ["postgres", "sqlite", "duckdb", "mysql"], stmts: Rules.texts.concat([Rules.select({ ..Ast.select, outputs: [Case.out("n", Aggregate({ name: "count", args: [Case.col("t1", "s")], distinct: Bool.True, filter: Err(None) })), Case.out("a", Aggregate({ name: "count", args: [], distinct: Bool.False, filter: Ok(Case.cmp(Eq, Case.col("t1", "s"), Literal(Text("a")))) }))], source: Case.table("texts", "t1") })]), want: [["5", "1"]] },
		{ ..Case.base, name: "text_order", rule: "mysql_lowerings", on: ["postgres", "sqlite", "duckdb", "mysql"], ordered: Bool.True, stmts: Rules.texts.concat([Rules.select({ ..Ast.select, outputs: [Case.out("k", Case.col("t1", "k"))], source: Case.table("texts", "t1"), order_by: [Case.asc(Case.col("t1", "s"))] })]), want: [["2"], ["1"], ["3"], ["4"], ["5"]] },
		{ ..Case.base, name: "literal_escapes", rule: "mysql_lowerings", stmts: [Rules.select({ ..Ast.select, outputs: [Case.out("b", Literal(Text("a\\b"))), Case.out("q", Literal(Text("it's \\'x"))), Case.out("eq", Case.cmp(Eq, Literal(Text("a\\b")), Slot({ at: 0, ty: Text })))] })], inputs: [T("a\\b")], want: [["a\\b", "it's \\'x", "1"]] },
		# SQL Server ignores trailing spaces when it compares text (03 R129, the
		# exception to goal 8): `'a '` equals `'a'`; case and accents stay exact.
		{ ..Case.base, name: "text_trailing_space_mssql", rule: "mssql_r129", on: ["mssql"], stmts: Rules.texts.concat([Rules.select({ ..Ast.select, outputs: [Case.out("n", Aggregate({ name: "count", args: [Case.col("t1", "s")], distinct: Bool.True, filter: Err(None) })), Case.out("a", Aggregate({ name: "count", args: [], distinct: Bool.False, filter: Ok(Case.cmp(Eq, Case.col("t1", "s"), Literal(Text("a")))) }))], source: Case.table("texts", "t1") })]), want: [["4", "2"]] },
		{ ..Case.base, name: "big_sum_int_avg", rule: "mysql_lowerings", on: ["postgres", "duckdb", "mysql", "mssql"], stmts: Rules.bigs, want: [["6000000003", "2000000001"]] },
		{ ..Rules.people, name: "upsert_no_target", on: ["postgres", "sqlite", "duckdb"], rule: "do_update_target", stmts: [Rules.upsert([])], error: "ON CONFLICT DO UPDATE needs a conflict target" },
		# Absent ?: fields: DEFAULT on PostgreSQL, one step per row shape on SQLite.
		{ ..Rules.people, name: "absent_fields", rule: "absent_fields_default", stmts: [Insert({ ctes: [], schema: "", table: "w", alias: "t1", columns: ["id", "a", "b"], rows: Values([[Rules.v(10), Default, Value(Literal(Text("x")))], [Rules.v(11), Rules.v(5), Default], [Rules.v(12), Default, Value(Literal(Text("y")))], [Rules.v(13), Default, Default]]), conflict: Err(None), returning: [] })], check: "SELECT id, a, b FROM w WHERE id >= 10 ORDER BY id", ordered: Bool.True, want: [["10", "7", "x"], ["11", "5", "d"], ["12", "7", "y"], ["13", "7", "d"]] },
		# A SQLite identity column is exactly INTEGER PRIMARY KEY.
		{ ..Case.base, name: "identity_column", rule: "identity_column", on: ["postgres", "sqlite", "mysql"], stmts: [Rules.create_items, Insert({ ctes: [], schema: "", table: "items", alias: "t1", columns: ["name"], rows: Values([[Value(Literal(Text("a")))], [Value(Literal(Text("b")))]]), conflict: Err(None), returning: [] })], check: "SELECT id, name FROM items ORDER BY id", ordered: Bool.True, want: [["1", "a"], ["2", "b"]] },
		# An integer literal in an output position is typed: a recursive CTE
		# fixes its column type from the seed.
		{ ..Case.base, name: "typed_output_literal", rule: "typed_output_literal", stmts: [Rules.counter], inputs: [I(1)], want: Rules.rows([[0], [1], [2], [3]]) },
		# SUM is COALESCE(CAST(SUM(x) AS BIGINT), 0); AVG is cast to DOUBLE PRECISION.
		{ ..Rules.people, name: "sum_avg_empty", rule: "sum_avg_casts", stmts: [Rules.sum_avg(99)], want: [["0", "NULL", "0"]] },
		{ ..Rules.people, name: "sum_avg", rule: "sum_avg_casts", stmts: [Rules.sum_avg(1)], want: [["5", "2.5", "2"]] },
		# And and Or stay flat lists.
		{ ..Rules.people, name: "flat_and", rule: "flat_and_or", stmts: [Rules.select({ ..Ast.select, outputs: [Case.out("id", Rules.p("id"))], source: Rules.from_p, filter: Ok(And(Rules.nested_and(200))) })], want: Rules.rows([[1], [2], [3], [4], [5]]) },
		# NOT IN over a possibly-null set renders NOT EXISTS.
		{ ..Rules.people, name: "not_in_null_set", rule: "not_in_not_exists", stmts: [Rules.select({ ..Ast.select, outputs: [Case.out("x", Case.col("t1", "x"))], source: Case.table("vals", "t1"), filter: Ok(Not(InQuery({ value: Case.col("t1", "x"), body: Rules.select({ ..Ast.select, outputs: [Case.out("team", Case.col("t2", "team"))], source: Case.table("p", "t2") }) }))) })], want: [["3"]] },
		# OFFSET without LIMIT renders LIMIT -1 on SQLite.
		{ ..Rules.people, name: "offset_without_limit", rule: "offset_limit_minus_one", stmts: [Rules.select({ ..Ast.select, outputs: [Case.out("id", Rules.p("id"))], source: Rules.from_p, order_by: [Case.asc(Rules.p("id"))], offset: Ok(Slot({ at: 0, ty: BigInt })) })], inputs: [I(3)], ordered: Bool.True, want: [["4"], ["5"]] },
		# A run-time limit is checked against I64 max before binding (Bind.limit).
		{ ..Rules.people, name: "limit_i64_max", rule: "limit_i64_check", stmts: [Rules.select({ ..Ast.select, outputs: [Case.out("id", Rules.p("id"))], source: Rules.from_p, order_by: [Case.asc(Rules.p("id"))], limit: Ok(Slot({ at: 0, ty: BigInt })) })], inputs: [Rules.limit(9223372036854775807)], ordered: Bool.True, want: Rules.rows([[1], [2], [3], [4], [5]]) },
		# ORDER BY a bound parameter is never generated.
		{ ..Rules.people, name: "order_by_param", rule: "order_by_no_param", stmts: [Rules.select({ ..Ast.select, outputs: [Case.out("id", Rules.p("id"))], source: Rules.from_p, order_by: [Case.asc(Slot({ at: 0, ty: BigInt }))] })], inputs: [I(1)], error: "ORDER BY a parameter or a literal sorts by a constant" },
		{ ..Rules.people, name: "order_by_column", rule: "order_by_no_param", stmts: [Rules.select({ ..Ast.select, outputs: [Case.out("name", Rules.p("name"))], source: Rules.from_p, order_by: [Case.desc(Rules.p("score"))] })], ordered: Bool.True, want: [["cy"], ["di"], ["bob"], ["ann"], ["ed"]] },
		# An alias longer than 63 bytes is refused (on PostgreSQL, which truncates it).
		{ ..Rules.people, name: "alias_63_bytes", rule: "alias_max_63", stmts: [Rules.long_alias(63)], want: [["1"]] },
		{ ..Rules.people, name: "alias_64_bytes_pg", rule: "alias_max_63", on: ["postgres"], stmts: [Rules.long_alias(64)], error: "PostgreSQL truncates names longer than 63 bytes" },
		# SQL Server allows 128 characters and refuses a longer name (19 G23).
		{ ..Rules.people, name: "alias_128_mssql", rule: "alias_max_63", on: ["mssql"], stmts: [Rules.long_alias(128)], want: [["1"]] },
		{ ..Rules.people, name: "alias_129_mssql", rule: "alias_max_63", on: ["mssql"], stmts: [Rules.long_alias(129)], error: "SQL Server allows 128" },
		{ ..Rules.people, name: "alias_64_bytes_lite", rule: "alias_max_63", on: ["sqlite"], stmts: [Rules.long_alias(64)], want: [["1"]] },
		# A PostgreSQL slot carries its type: `SELECT $1` alone has no type.
		{ ..Case.base, name: "typed_slot", rule: "typed_placeholder", stmts: [Rules.select({ ..Ast.select, outputs: [Case.out("v", Slot({ at: 0, ty: Text }))] })], inputs: [T("hi")], want: [["hi"]] },
		# jsonb_exists(a, b) instead of the `?` operator.
		{ ..Case.base, name: "jsonb_exists", rule: "jsonb_exists_not_question", on: ["postgres"], stmts: [Rules.select({ ..Ast.select, outputs: [Case.out("v", Call({ name: "jsonb_exists", args: [Cast({ value: Literal(Text("{\"k\": 1}")), to: Jsonb }), Slot({ at: 0, ty: Text })], distinct: Bool.False }))] })], inputs: [T("k")], want: [["1"]] },
		{ ..Case.base, name: "question_operator", rule: "jsonb_exists_not_question", stmts: [Rules.select({ ..Ast.select, outputs: [Case.out("v", Call({ name: "?", args: [Literal(Text("{}")), Literal(Text("k"))], distinct: Bool.False }))] })], error: "is written `jsonb_exists`" },
		# Identifier quoting: a quote, a keyword and a space in names.
		{ ..Case.base, name: "identifier_quoting", rule: "identifier_quoting", stmts: [Rules.create_quoted, Insert({ ctes: [], schema: "", table: "q\"t", alias: "t 1", columns: ["we\"ird", "select"], rows: Values([[Rules.v(1), Value(Literal(Text("a")))]]), conflict: Err(None), returning: [] }), Rules.select({ ..Ast.select, outputs: [Case.out("o\"k", Case.col("t 1", "we\"ird")), Case.out("from", Case.col("t 1", "select"))], source: Case.table("q\"t", "t 1") })], want: [["1", "a"]] },
		# Placeholder numbering: dense, by first use; a reused input is one
		# placeholder; an unused one is not sent.
		{ ..Rules.people, name: "placeholder_numbering", rule: "placeholder_numbering", stmts: [Rules.select({ ..Ast.select, outputs: [Case.out("id", Rules.p("id"))], source: Rules.from_p, filter: Ok(And([Case.cmp(Gt, Rules.p("score"), Slot({ at: 1, ty: BigInt })), Case.cmp(Lt, Rules.p("id"), Slot({ at: 0, ty: BigInt })), Case.cmp(Ne, Rules.p("score"), Slot({ at: 1, ty: BigInt }))])) })], inputs: [I(5), I(1), I(99)], want: Rules.rows([[1], [2], [3], [4]]) },
		# Literal rendering. A `Dec` literal has no form on SQLite (03 R5): the
		# case runs on PostgreSQL, SQLite gets the same literals without it, and
		# the `Dec` literal alone is refused there.
		{ ..Case.base, name: "literals", rule: "literals", on: ["postgres", "mysql", "mssql"], stmts: [Rules.literals], inputs: [By([0, 255, 39])], want: [["NULL", "1", "0", "it's ✓", "-5", "2.25", "1.5", "1"]] },
		{ ..Case.base, name: "literals_no_dec", rule: "literals", on: ["sqlite"], stmts: [Rules.literals_no_dec], inputs: [By([0, 255, 39])], want: [["NULL", "1", "0", "it's ✓", "-5", "1.5", "1"]] },
		{ ..Case.base, name: "literal_dec_refused", rule: "literals", on: ["sqlite"], stmts: [Rules.select({ ..Ast.select, outputs: [Case.out("dec", Literal(Dec(2.25)))] })], error: "Dec (SQLite has no exact decimal type" },
		# A list bound as one parameter: `= ANY` on PostgreSQL, `json_each` on
		# SQLite with `json1`, refused on SQLite without it (03 P1).
		{ ..Rules.people, name: "list_param", rule: "json1_list_param", on: ["postgres", "sqlite+json1", "duckdb", "mysql", "mssql"], stmts: [Rules.in_slot], inputs: [Is([2, 4, 9])], want: Rules.rows([[2], [4]]) },
		{ ..Rules.people, name: "list_param_empty", rule: "json1_list_param", on: ["postgres", "sqlite+json1", "duckdb", "mysql", "mssql"], stmts: [Rules.in_slot], inputs: [Is([])], want: [] },
		{ ..Rules.people, name: "list_param_refused", rule: "json1_list_param", on: ["sqlite"], stmts: [Rules.in_slot], inputs: [Is([2])], error: "needs the capability `json1`" },
		# An empty IN list is false, never `IN ()`.
		{ ..Rules.people, name: "in_list_empty", rule: "in_list_empty", stmts: [Rules.select({ ..Ast.select, outputs: [Case.out("id", Rules.p("id"))], source: Rules.from_p, filter: Ok(InList({ value: Rules.p("id"), items: [] })) })], want: [] },
		# A transform's extra: the tenancy transform of the test plugin.
		{ ..Rules.people, name: "extra_from_transform", rule: "extras", stmts: [Rules.select({ ..Ast.select, outputs: [Case.out("name", Case.col("t1", "name"))], source: Case.table("tenanted", "t1"), filter: Ok(Case.cmp(Gt, Case.col("t1", "id"), Slot({ at: 0, ty: BigInt }))) })], inputs: [I(0)], extras: [{ name: "tenant", value: I(7) }], want: [["x"], ["z"]] },
		# A plugin's Ext node, and the same node on a dialect it does not list.
		{ ..Rules.people, name: "ext_node", rule: "ext_node", stmts: [Rules.select({ ..Ast.select, outputs: [Case.out("v", Ext({ plugin: "demo", name: "twice", args: [Rules.p("score")], attrs: [] }))], source: Rules.from_p, filter: Ok(Case.cmp(Eq, Rules.p("id"), Case.int(3))) })], want: [["20"]] },
		{ ..Rules.people, name: "ext_node_no_form", rule: "ext_node", on: ["sqlite"], stmts: [Rules.select({ ..Ast.select, outputs: [Case.out("v", Ext({ plugin: "demo", name: "pg_abs", args: [Rules.p("score")], attrs: [] }))], source: Rules.from_p })], error: "the node demo.pg_abs has no form on sqlite" },
		# A window function and a niladic keyword.
		{ ..Rules.people, name: "window_row_number", rule: "window", stmts: [Rules.select({ ..Ast.select, outputs: [Case.out("id", Rules.p("id")), Case.out("rn", Window({ call: Call({ name: "row_number", args: [], distinct: Bool.False }), over: { base: Err(None), partition: [Rules.p("team")], order_by: [Case.desc(Rules.p("score"))], frame: Err(None) } }))], source: Rules.from_p })], want: Rules.rows([[1, 2], [2, 1], [3, 1], [4, 1], [5, 2]]) },
		{ ..Case.base, name: "keyword_current_date", rule: "keyword", stmts: [Rules.select({ ..Ast.select, outputs: [Case.out("v", Not(IsNull(Keyword(CurrentDate))))] })], want: [["1"]] },
	]

	people : Case.T
	people = { ..Case.base, fixture: "people" }

	select : Ast.Select -> Ast.Stmt
	select = |q| Select(q)

	p : Str -> Ast.Expr
	p = |name| Case.col("t1", name)

	from_p : Try(Ast.Source, [None])
	from_p = Case.table("p", "t1")

	v : I128 -> Ast.Cell
	v = |n| Value(Case.int(n))

	rows : List(List(I64)) -> List(List(Str))
	rows = |xs| xs.map(|row| row.map(|n| n.to_str()))

	limit : U64 -> Case.V
	limit = |n| match Bind.limit(n) {
		Ok(Int(i)) => I(i)
		_ => N
	}

	## `SELECT id FROM p WHERE id IN (..)`.
	ids : List(I128) -> Ast.Stmt
	ids = |xs| Rules.select({ ..Ast.select, outputs: [Case.out("id", Rules.p("id"))], source: Rules.from_p, filter: Ok(InList({ value: Rules.p("id"), items: xs.map(Case.int) })) })

	compound : [Union, UnionAll, Intersect, IntersectAll, Except, ExceptAll], Ast.Stmt, Ast.Stmt -> Ast.Stmt
	compound = |op, left, right| Compound({ op, left, right, order_by: [], limit: Err(None), offset: Err(None) })

	names_union : List(Ast.Ordering) -> Ast.Stmt
	names_union = |order_by| {
		team = |k| Rules.select({ ..Ast.select, outputs: [Case.out("n", Rules.p("name"))], source: Rules.from_p, filter: Ok(Case.cmp(Eq, Rules.p("team"), Case.int(k))) })
		Compound({ op: UnionAll, left: team(1), right: team(2), order_by, limit: Err(None), offset: Err(None) })
	}

	upsert : List(Str) -> Ast.Stmt
	upsert = |target| Insert({
		ctes: [],
		schema: "",
		table: "w",
		alias: "t1",
		columns: ["id", "a"],
		rows: Values([[Rules.v(1), Rules.v(100)], [Rules.v(9), Rules.v(9)]]),
		conflict: Ok({ target, action: Set([{ column: "a", value: Arith({ op: Add, left: Case.col("excluded", "a"), right: Case.col("t1", "a") }) }]), filter: Err(None) }),
		returning: [],
	})

	create_items : Ast.Stmt
	create_items = Ddl(
		CreateTable({
			schema: "",
			name: "items",
			if_absent: Bool.False,
			columns: [
				{ name: "id", ty: BigInt, nullable: Bool.False, default: Err(None), generated: Identity, checks: [], keyed: Bool.True },
				{ name: "name", ty: Text, nullable: Bool.False, default: Err(None), generated: No, checks: [], keyed: Bool.False },
			],
			constraints: [PrimaryKey(["id"])],
		}),
	)

	create_quoted : Ast.Stmt
	create_quoted = Ddl(
		CreateTable({
			schema: "",
			name: "q\"t",
			if_absent: Bool.False,
			columns: [
				{ name: "we\"ird", ty: BigInt, nullable: Bool.False, default: Err(None), generated: No, checks: [], keyed: Bool.False },
				{ name: "select", ty: Text, nullable: Bool.True, default: Err(None), generated: No, checks: [], keyed: Bool.False },
			],
			constraints: [],
		}),
	)

	## `WITH RECURSIVE r(n) AS (SELECT 0 UNION ALL SELECT n + $1 FROM r WHERE n < 3) SELECT n FROM r`
	counter : Ast.Stmt
	counter = {
		seed = Rules.select({ ..Ast.select, outputs: [Case.out("n", Case.int(0))] })
		step = Rules.select({ ..Ast.select, outputs: [Case.out("n", Arith({ op: Add, left: Case.col("r1", "n"), right: Slot({ at: 0, ty: BigInt }) }))], source: Case.table("r", "r1"), filter: Ok(Case.cmp(Lt, Case.col("r1", "n"), Case.int(3))) })
		body = Rules.compound(UnionAll, seed, step)
		Rules.select({ ..Ast.select, ctes: [{ name: "r", columns: ["n"], recursive: Bool.True, materialized: Default, body }], outputs: [Case.out("n", Case.col("r2", "n"))], source: Case.table("r", "r2") })
	}

	## A recursion `n` levels deep, counted.
	deep : I128 -> Ast.Stmt
	deep = |n| {
		seed = Rules.select({ ..Ast.select, outputs: [Case.out("n", Case.int(0))] })
		step = Rules.select({ ..Ast.select, outputs: [Case.out("n", Arith({ op: Add, left: Case.col("r1", "n"), right: Case.int(1) }))], source: Case.table("r", "r1"), filter: Ok(Case.cmp(Lt, Case.col("r1", "n"), Case.int(n))) })
		body = Rules.compound(UnionAll, seed, step)
		Rules.select({ ..Ast.select, ctes: [{ name: "r", columns: ["n"], recursive: Bool.True, materialized: Default, body }], outputs: [Case.out("c", Aggregate({ name: "count", args: [], distinct: Bool.False, filter: Err(None) }))], source: Case.table("r", "r2") })
	}

	## A table of texts that a case-, accent- or space-blind compare would join:
	## `a`, `A`, `a `, `á` and U+1F600; `k` is the order by code point.
	texts : List(Ast.Stmt)
	texts = [
		Ddl(CreateTable({ schema: "", name: "texts", if_absent: Bool.False, columns: [{ name: "k", ty: BigInt, nullable: Bool.False, default: Err(None), generated: No, checks: [], keyed: Bool.False }, { name: "s", ty: Text, nullable: Bool.False, default: Err(None), generated: No, checks: [], keyed: Bool.False }], constraints: [] })),
		Insert({ ctes: [], schema: "", table: "texts", alias: "t1", columns: ["k", "s"], rows: Values([[Rules.v(1), Value(Literal(Text("a")))], [Rules.v(2), Value(Literal(Text("A")))], [Rules.v(3), Value(Literal(Text("a ")))], [Rules.v(4), Value(Literal(Text("á")))], [Rules.v(5), Value(Literal(Text("😀")))]]), conflict: Err(None), returning: [] }),
	]

	## Three integers whose sum passes 2^31, and their average.
	bigs : List(Ast.Stmt)
	bigs = {
		agg = |name| Aggregate({ name, args: [Case.col("t1", "x")], distinct: Bool.False, filter: Err(None) })
		[
			Ddl(CreateTable({ schema: "", name: "bigs", if_absent: Bool.False, columns: [{ name: "x", ty: Integer, nullable: Bool.False, default: Err(None), generated: No, checks: [], keyed: Bool.False }], constraints: [] })),
			Insert({ ctes: [], schema: "", table: "bigs", alias: "t1", columns: ["x"], rows: Values([[Rules.v(2000000000)], [Rules.v(2000000000)], [Rules.v(2000000003)]]), conflict: Err(None), returning: [] }),
			Rules.select({ ..Ast.select, outputs: [Case.out("s", Coalesce([Cast({ value: agg("sum"), to: BigInt }), Case.int(0)])), Case.out("a", Cast({ value: agg("avg"), to: Double }))], source: Case.table("bigs", "t1") }),
		]
	}

	sum_avg : I128 -> Ast.Stmt
	sum_avg = |team| {
		agg = |name, args| Aggregate({ name, args, distinct: Bool.False, filter: Err(None) })
		# The casts the translator emits for `sum` over an I64 and `avg_of` (09 F-2.3).
		sum = Coalesce([Cast({ value: agg("sum", [Rules.p("score")]), to: BigInt }), Case.int(0)])
		avg = Cast({ value: agg("avg", [Rules.p("score")]), to: Double })
		Rules.select({ ..Ast.select, outputs: [Case.out("s", sum), Case.out("a", avg), Case.out("n", agg("count", []))], source: Rules.from_p, filter: Ok(Case.cmp(Eq, Rules.p("team"), Case.int(team))) })
	}

	## `n` conditions, nested as a left-folding translator would build them; the
	## renderer flattens them into one list.
	nested_and : U64 -> List(Ast.Expr)
	nested_and = |n| {
		var $acc = []
		var $k = 0
		while $k < n {
			test = Case.cmp(Ne, Rules.p("id"), Case.int(1000 + $k.to_i128()))
			$acc = if ($acc.is_empty()) [test] else [And($acc.append(test))]
			$k = $k + 1
		}
		$acc
	}

	long_alias : U64 -> Ast.Stmt
	long_alias = |n| Rules.select({ ..Ast.select, outputs: [Case.out(Str.repeat("x", n), Rules.p("id"))], source: Rules.from_p, filter: Ok(Case.cmp(Eq, Rules.p("id"), Case.int(1))) })

	literals : Ast.Stmt
	literals = Rules.select({
		..Ast.select,
		outputs: [
			Case.out("null", Literal(Null)),
			Case.out("yes", Literal(Bool(Bool.True))),
			Case.out("no", Literal(Bool(Bool.False))),
			Case.out("text", Literal(Text("it's ✓"))),
			Case.out("int", Literal(Int(-5))),
			Case.out("dec", Literal(Dec(2.25))),
			Case.out("float", Literal(Float(1.5))),
			Case.out("bytes", Case.cmp(Eq, Literal(Bytes([0, 255, 39])), Slot({ at: 0, ty: Bytes }))),
		],
	})

	literals_no_dec : Ast.Stmt
	literals_no_dec = match Rules.literals {
		Select(q) => Select({ ..q, outputs: q.outputs.drop_if(|o| o.alias == "dec") })
		other => other
	}

	in_slot : Ast.Stmt
	in_slot = Rules.select({ ..Ast.select, outputs: [Case.out("id", Rules.p("id"))], source: Rules.from_p, filter: Ok(InSlot({ value: Rules.p("id"), at: 0, item: BigInt })) })
}
