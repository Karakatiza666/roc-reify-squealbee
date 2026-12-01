## The builtins that have a SQL form (05 §8.5), keyed by `Code.prim`: the
## identity of the definition, never its name, because a module can declare
## its own `Bool` with its own `not` (reifying.md, "Identities").
##
## A builtin is in this table only where a differential test on PostgreSQL 15,
## SQLite 3.37.2 and a current SQLite gives the answer the same Roc gives
## (05 §13.1; tests/differential/Translated.roc). Everything else is refused
## by the translator, naming the function.
##
## Deliberately absent, with the reason:
## - `//`, `%`, `/` (`div_trunc_by`, `rem_by`, `div_by`): division by zero is an
##   error on PostgreSQL, `NULL` on SQLite, a crash or infinity in Roc (05 §8.5).
## - `I128`, `U128`: no 64-bit column holds them (05 §8.2).
## - `F32` arithmetic: Roc rounds each step to single precision, SQL computes
##   in double precision. Comparisons of `F32` are kept.
## - `Dec` multiplication: `NUMERIC` keeps every digit of the product, Roc
##   rounds it to 18 decimals.
## - `upper` and `lower` of SQL: locale-dependent on PostgreSQL and Unicode on
##   MySQL (05 §8.5). `with_ascii_lowercased` and `with_ascii_uppercased` map
##   only `A` to `Z`, as Roc does, through `translate` (or `REPLACE`): never
##   the engine's `lower` or `upper`.
## - `Str` ordering: Roc has none.
##
## The table is a compile-time constant: only the translator reads it, and the
## translator runs while the compiler runs.
Builtins :: {}.{

	## What one builtin becomes. The translator (`Translate`) builds the AST for
	## each form; `Sql` adds the forms of its own functions (window functions,
	## `max_of`, table reads) to the same lookup.
	Form : [
		## `is_lt`, `is_lte`: `a > b` and `a >= b` arrive swapped for the integers
		## (reifying.md, "What Arrives"); `Dec` and the floats keep `is_gt` and
		## `is_gte`, rendered swapped as `<` and `<=`.
		Lt,
		Le,
		Gt,
		Ge,

		## `is_eq` of numbers, `Str`, `Bool` and `Try`: Roc's meaning, lowered by polarity (05 §5.4).
		Eq,
		Not,
		Add,
		Sub,
		Mul,
		Neg,

		## An integer as a float: `CAST(x AS DOUBLE PRECISION)`.
		ToFloat,

		## `Str.concat`, n-ary: `"${a}-${b}"` is one node.
		Concat,
		StartsWith,
		EndsWith,

		## `Str.contains`: `0 < strpos(s, p)`, the dialect's search function
		## (never `LIKE`, whose `%` and `_` are patterns).
		StrContains,

		## `Str.with_ascii_lowercased`, `with_ascii_uppercased`: only `A` to `Z`
		## change, as in Roc, on every dialect.
		AsciiCase([Lower, Upper]),

		## `Str.caseless_ascii_equals`: both sides with `A` to `Z` lowered.
		CaselessEq,

		## `Sql.now`: the database clock, in UTC (`Ast.Keyword(CurrentTimestamp)`).
		Now,

		## `Str.count_utf8_bytes`.
		ByteLen,
		StrIsEmpty,
		IsOk,
		IsErr,
		MapOk,

		## `List` over a captured list, a literal list, the rows of a table
		## (a subquery) or the rows of a group (an aggregate).
		Contains,
		Len,
		Sum,
		Map,
		KeepIf,
		Any,
		IsEmpty,

		## `List.sort_by`, `List.sort_by_reversed` over the rows of a table: the
		## order of a nested list (`ORDER BY` inside its subquery).
		SortBy([Asc, Desc]),

		## `Sql.table(name)`: the handle a clause reads with `rows(scope)`.
		TableName,

		## `Sql.Table.rows`: a subquery, tied to the outer query by its `Sql.Scope`.
		Rows,

		## `Sql.null`: a nullable read as a nullable value.
		Null,
		Aggregate([Max, Min, Avg, CountDistinct]),

		## Window functions and the window they run over (05 §3.4).
		Over,
		Partition,
		OrderBy([Asc, Desc]),

		## `order_asc_nulls`, `order_desc_nulls`: an explicit `NULLS FIRST` or `NULLS LAST` (03 R3).
		OrderByNulls([Asc, Desc]),
		Frame([Rows, Range, Groups]),
		ExcludeTies,

		## A window function: its SQL name, whether it takes a value, and
		## whether its result may be absent (`lag` on the first row).
		Window({ name : Str, takes_value : Bool, nullable : Bool }),

		## `Sql.sum_over`: `COALESCE(SUM(..) OVER (..), 0)`, as Roc's sum of nothing is 0.
		SumOver,
	]

	## The builtins of Roc that have a SQL form.
	table : List({ prim : Code.PrimId, form : Builtins.Form })
	table = Builtins.numbers.concat(Builtins.others)

	others : List({ prim : Code.PrimId, form : Builtins.Form })
	others = [
		{ prim: Code.prim(Bool.not), form: Not },
		{ prim: Code.prim(Bool.is_eq), form: Eq },
		{ prim: Code.prim(Str.is_eq), form: Eq },
		{ prim: Code.prim(Str.concat), form: Concat },
		{ prim: Code.prim(Str.starts_with), form: StartsWith },
		{ prim: Code.prim(Str.ends_with), form: EndsWith },
		{ prim: Code.prim(Str.contains), form: StrContains },
		{ prim: Code.prim(Str.count_utf8_bytes), form: ByteLen },
		{ prim: Code.prim(Str.with_ascii_lowercased), form: AsciiCase(Lower) },
		{ prim: Code.prim(Str.with_ascii_uppercased), form: AsciiCase(Upper) },
		{ prim: Code.prim(Str.caseless_ascii_equals), form: CaselessEq },
		{ prim: Code.prim(Str.is_empty), form: StrIsEmpty },
		{ prim: Code.prim(Try.is_eq), form: Eq },
		{ prim: Code.prim(Try.is_ok), form: IsOk },
		{ prim: Code.prim(Try.is_err), form: IsErr },
		{ prim: Code.prim(Try.map_ok), form: MapOk },
		{ prim: Code.prim(List.contains), form: Contains },
		{ prim: Code.prim(List.len), form: Len },
		{ prim: Code.prim(List.sum), form: Sum },
		{ prim: Code.prim(List.map), form: Map },
		{ prim: Code.prim(List.keep_if), form: KeepIf },
		{ prim: Code.prim(List.any), form: Any },
		{ prim: Code.prim(List.is_empty), form: IsEmpty },
		{ prim: Code.prim(List.sort_by), form: SortBy(Asc) },
		{ prim: Code.prim(List.sort_by_reversed), form: SortBy(Desc) },
	]

	## Comparison and arithmetic, per numeric type. `negate` only for the signed
	## types and the floats.
	numbers : List({ prim : Code.PrimId, form : Builtins.Form })
	numbers = [
		{ prim: Code.prim(I8.is_lt), form: Lt },
		{ prim: Code.prim(I8.is_lte), form: Le },
		{ prim: Code.prim(I8.is_gt), form: Gt },
		{ prim: Code.prim(I8.is_gte), form: Ge },
		{ prim: Code.prim(I8.is_eq), form: Eq },
		{ prim: Code.prim(I8.plus), form: Add },
		{ prim: Code.prim(I8.minus), form: Sub },
		{ prim: Code.prim(I8.times), form: Mul },
		{ prim: Code.prim(I8.negate), form: Neg },
		{ prim: Code.prim(I8.to_f64), form: ToFloat },
		{ prim: Code.prim(I16.to_f64), form: ToFloat },
		{ prim: Code.prim(I32.to_f64), form: ToFloat },
		{ prim: Code.prim(I64.to_f64), form: ToFloat },
		{ prim: Code.prim(U8.to_f64), form: ToFloat },
		{ prim: Code.prim(U16.to_f64), form: ToFloat },
		{ prim: Code.prim(U32.to_f64), form: ToFloat },
		{ prim: Code.prim(I16.is_lt), form: Lt },
		{ prim: Code.prim(I16.is_lte), form: Le },
		{ prim: Code.prim(I16.is_gt), form: Gt },
		{ prim: Code.prim(I16.is_gte), form: Ge },
		{ prim: Code.prim(I16.is_eq), form: Eq },
		{ prim: Code.prim(I16.plus), form: Add },
		{ prim: Code.prim(I16.minus), form: Sub },
		{ prim: Code.prim(I16.times), form: Mul },
		{ prim: Code.prim(I16.negate), form: Neg },
		{ prim: Code.prim(I32.is_lt), form: Lt },
		{ prim: Code.prim(I32.is_lte), form: Le },
		{ prim: Code.prim(I32.is_gt), form: Gt },
		{ prim: Code.prim(I32.is_gte), form: Ge },
		{ prim: Code.prim(I32.is_eq), form: Eq },
		{ prim: Code.prim(I32.plus), form: Add },
		{ prim: Code.prim(I32.minus), form: Sub },
		{ prim: Code.prim(I32.times), form: Mul },
		{ prim: Code.prim(I32.negate), form: Neg },
		{ prim: Code.prim(I64.is_lt), form: Lt },
		{ prim: Code.prim(I64.is_lte), form: Le },
		{ prim: Code.prim(I64.is_gt), form: Gt },
		{ prim: Code.prim(I64.is_gte), form: Ge },
		{ prim: Code.prim(I64.is_eq), form: Eq },
		{ prim: Code.prim(I64.plus), form: Add },
		{ prim: Code.prim(I64.minus), form: Sub },
		{ prim: Code.prim(I64.times), form: Mul },
		{ prim: Code.prim(I64.negate), form: Neg },
		{ prim: Code.prim(U8.is_lt), form: Lt },
		{ prim: Code.prim(U8.is_lte), form: Le },
		{ prim: Code.prim(U8.is_gt), form: Gt },
		{ prim: Code.prim(U8.is_gte), form: Ge },
		{ prim: Code.prim(U8.is_eq), form: Eq },
		{ prim: Code.prim(U8.plus), form: Add },
		{ prim: Code.prim(U8.minus), form: Sub },
		{ prim: Code.prim(U8.times), form: Mul },
		{ prim: Code.prim(U16.is_lt), form: Lt },
		{ prim: Code.prim(U16.is_lte), form: Le },
		{ prim: Code.prim(U16.is_gt), form: Gt },
		{ prim: Code.prim(U16.is_gte), form: Ge },
		{ prim: Code.prim(U16.is_eq), form: Eq },
		{ prim: Code.prim(U16.plus), form: Add },
		{ prim: Code.prim(U16.minus), form: Sub },
		{ prim: Code.prim(U16.times), form: Mul },
		{ prim: Code.prim(U32.is_lt), form: Lt },
		{ prim: Code.prim(U32.is_lte), form: Le },
		{ prim: Code.prim(U32.is_gt), form: Gt },
		{ prim: Code.prim(U32.is_gte), form: Ge },
		{ prim: Code.prim(U32.is_eq), form: Eq },
		{ prim: Code.prim(U32.plus), form: Add },
		{ prim: Code.prim(U32.minus), form: Sub },
		{ prim: Code.prim(U32.times), form: Mul },
		{ prim: Code.prim(U64.is_lt), form: Lt },
		{ prim: Code.prim(U64.is_lte), form: Le },
		{ prim: Code.prim(U64.is_gt), form: Gt },
		{ prim: Code.prim(U64.is_gte), form: Ge },
		{ prim: Code.prim(U64.is_eq), form: Eq },
		{ prim: Code.prim(U64.plus), form: Add },
		{ prim: Code.prim(U64.minus), form: Sub },
		{ prim: Code.prim(U64.times), form: Mul },
		{ prim: Code.prim(F32.is_lt), form: Lt },
		{ prim: Code.prim(F32.is_lte), form: Le },
		{ prim: Code.prim(F32.is_gt), form: Gt },
		{ prim: Code.prim(F32.is_gte), form: Ge },
		{ prim: Code.prim(F64.is_lt), form: Lt },
		{ prim: Code.prim(F64.is_lte), form: Le },
		{ prim: Code.prim(F64.is_gt), form: Gt },
		{ prim: Code.prim(F64.is_gte), form: Ge },
		{ prim: Code.prim(F64.plus), form: Add },
		{ prim: Code.prim(F64.minus), form: Sub },
		{ prim: Code.prim(F64.times), form: Mul },
		{ prim: Code.prim(F64.negate), form: Neg },
		{ prim: Code.prim(Dec.is_lt), form: Lt },
		{ prim: Code.prim(Dec.is_lte), form: Le },
		{ prim: Code.prim(Dec.is_gt), form: Gt },
		{ prim: Code.prim(Dec.is_gte), form: Ge },
		{ prim: Code.prim(Dec.plus), form: Add },
		{ prim: Code.prim(Dec.minus), form: Sub },
		{ prim: Code.prim(Dec.negate), form: Neg },
	]
}
