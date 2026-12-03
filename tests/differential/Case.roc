## One differential case: hand-built statements, the inputs and extras to bind,
## the fixture they run against, and the rows Roc expects.
##
## A translated case (`Case.Tr`, Phase 2) holds statements the translator built
## from lambdas, already rendered for each target, with the captured inputs of
## each, and the rows the same lambdas give as plain Roc, as JSON objects.
import sql.Ast
import sql.Bind
import sql.Dialect
import sql.Sql

Case :: {}.{

	## A value to bind, as the runner sends it.
	V : [I(I64), T(Str), N, B(Bool), F(F64), Is(List(I64)), Ts(List(Str)), By(List(U8))]

	T : {
		## Unique; the runner reports it.
		name : Str,

		## The rule of 05 §5.5 (or `polarity`, or a renderer feature) the case checks.
		rule : Str,

		## The table set the runner creates first (tests/differential.py, FIXTURES).
		fixture : Str,

		## Where to render and run: `postgres`, `sqlite`, `sqlite+json1`, `duckdb`, `mysql`, `mssql`.
		on : List(Str),

		## Rendered and run in order; the rows of the last one are the result,
		## unless `check` is a query.
		stmts : List(Ast.Stmt),
		inputs : List(Case.V),
		extras : List({ name : Str, value : Case.V }),

		## Portable SQL run after the statements, whose rows are the result.
		check : Str,
		want : List(List(Str)),
		ordered : Bool,

		## A render error the case expects instead of rows (a fragment of its message).
		error : Str,

		## Render at `Postgres.Plain` and `Sqlite.Plain` instead of the test app types.
		plain : Bool,
	}

	## One translated statement for one target: its steps and captured inputs,
	## and each step's bound values (`Prepared.params`): a dynamic statement
	## (Phase 6) is built when the program runs, so its plan reads `Pre(k)`,
	## values the runner takes from here. `steps` holds the error untagged
	## (`p.to_sql().map_err(|Db(e)| e)`): with `[Db(Sql.Error)]` in this
	## alias the compiler crashes (24 F-24.13).
	R : { target : Str, steps : Try(List(Sql.Step), Sql.Error), inputs : List(Code.Value), params : List(List(Dialect.Param)) }

	Tr : {
		name : Str,
		rule : Str,
		fixture : Str,
		renders : List(Case.R),

		## One JSON object per row, as `Encoding.Json` writes the result record;
		## the runner orders the fields by name, as the output columns are.
		want : List(Str),
		ordered : Bool,

		## The rows of every step, in order, are the result (a page and its
		## total, `ready_paged`), not only the last step's.
		all_steps : Bool,
	}

	## A bound value as the runner binds it.
	param_json : Dialect.Param -> Str
	param_json = |v| match v {
		Null => "null"
		Bool(b) => if (b) "true" else "false"
		Int(n) => n.to_str()
		Real(f) => "{\"float\":${f.to_str()}}"
		Text(s) => Case.js(s)
		Bytes(bytes) => "{\"bytes\":${Case.json_list(bytes.map(|b| b.to_str()))}}"
		Typed(t) => Case.js(t.text)
	}

	## A captured input as the runner binds it: a nullable value's `Err(Null)` is
	## `null`, its `Ok(x)` is `x`.
	input_json : Code.Value -> Str
	input_json = |v| match v {
		Int(n) => n.to_str()
		U128(n) => n.to_str()
		Frac(f) => "{\"float\":${f.to_str()}}"
		Dec(d) => Case.js(d.to_str())
		Bool(b) => if (b) "true" else "false"
		Str(s) => Case.js(s)
		List(xs) => Case.json_list(xs.map(Case.input_json))
		Wrap(Tag("Ok", [x])) => Case.input_json(x)
		Wrap(Tag("Err", _)) => "null"
		Wrap(x) => Case.input_json(x)
		Tag("Ok", [x]) => Case.input_json(x)
		# A value of a column type of the package, encoded at a `Code.Binds`
		# place: its value as the runner binds it.
		Encoded(bytes) =>
			match Bind.decoded(bytes, []) {
				Ok(value) => Case.input_json(value)
				Err(_) => "null"
			}
		_ => "null"
	}

	base : Case.T
	base = {
		name: "",
		rule: "",
		fixture: "none",
		on: ["postgres", "sqlite", "duckdb", "mysql", "mssql"],
		stmts: [],
		inputs: [],
		extras: [],
		check: "",
		want: [],
		ordered: Bool.False,
		error: "",
		plain: Bool.False,
	}

	## A JSON string.
	js : Str -> Str
	js = |s| {
		escaped = s.replace_each("\\", "\\\\").replace_each("\"", "\\\"").replace_each("\n", "\\n").replace_each("\t", "\\t")
		"\"${escaped}\""
	}

	json_list : List(Str) -> Str
	json_list = |xs| "[${Str.join_with(xs, ",")}]"

	value_json : Case.V -> Str
	value_json = |v| match v {
		I(n) => n.to_str()
		T(s) => Case.js(s)
		N => "null"
		B(b) => if (b) "true" else "false"
		F(f) => "{\"float\":${f.to_str()}}"
		Is(xs) => Case.json_list(xs.map(|n| n.to_str()))
		Ts(xs) => Case.json_list(xs.map(Case.js))
		By(bytes) => "{\"bytes\":${Case.json_list(bytes.map(|b| b.to_str()))}}"
	}

	## Shorthands for hand-built ASTs.
	col : Str, Str -> Ast.Expr
	col = |source, name| Column({ source, name })

	int : I128 -> Ast.Expr
	int = |n| Literal(Int(n))

	table : Str, Str -> Try(Ast.Source, [None])
	table = |name, alias| Ok(Table({ schema: "", name, alias }))

	out : Str, Ast.Expr -> { alias : Str, value : Ast.Expr }
	out = |alias, value| { alias, value }

	cmp : [Eq, Ne, Lt, Le, Gt, Ge, Same, NotSame, MaybeEq], Ast.Expr, Ast.Expr -> Ast.Expr
	cmp = |op, left, right| Compare({ op, left, right })

	asc : Ast.Expr -> Ast.Ordering
	asc = |key| { key, direction: Asc, nulls: Default }

	desc : Ast.Expr -> Ast.Ordering
	desc = |key| { key, direction: Desc, nulls: Default }
}
