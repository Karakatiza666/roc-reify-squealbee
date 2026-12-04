## Inserts whose rows exist only when the program runs (05 §3.7, §5.5, §11):
## `Sql.insert(t, form)` and `Sql.insert_many(t, forms)` with a captured record
## or list of records.
##
## The statement's text depends on those rows: how many there are, and which
## `?:` fields each one leaves out (`DEFAULT` on PostgreSQL; on SQLite, which
## has no `DEFAULT` in `VALUES`, the column is left out, so rows of different
## shapes need different statements). The renderer therefore runs while the
## compiler runs, as for every other statement, but produces a `Template`: the
## finished text of the statement's parts, with a mark where each row value
## goes. When the statement runs, `expand` only joins those parts and numbers
## the placeholders, so the renderer does not reach the program (08 §7).
##
## `expand` gives one statement per run of consecutive rows of one shape, and
## splits a run into statements of at most `max_params` placeholders. The rows
## stay in input order across the statements, so a `RETURNING` reads them in
## input order (12 F-5.4). The runner sends a template's statements in one
## transaction when there are several (12 F-5.5).
##
## The rows of a captured list upsert are checked for a repeated key (03 R147,
## R166, R167): always on a dialect that does not refuse it in one statement,
## else when the rows become more than one statement. A repeat is refused before
## `expand` returns, so nothing is sent. The check is a function value in the
## template (`KeyCheck`), so a program without such an upsert does not hold its
## code. A captured insert whose `RETURNING` order is not the input order is one
## row per step (`one_row_steps`, 03 R145, R150).
##
## This is run-time code: matches only, no function arguments in a walk, no
## `==` on an AST value or a `Code.Value` (08 §7). Internal: `Render` builds
## templates, `Sql` expands them.
import Ast

Batch :: {}.{

	## Where a placeholder's value comes from (the same as `Sql.Slot`'s).
	From : [Input(U64), Pre(U64), Extra(Str)]

	## A piece of finished text: text, a placeholder of the statement (a value
	## captured elsewhere in the chain, or a transform's extra), or the mark of
	## a row value.
	Part : [Text(Str), Param({ from : Batch.From, ty : Ast.SqlType }), Cell]

	## A column of the insert and how each row fills it: from a field of the row
	## (`index` in the record value, `optional` for a `?:` field, `key` for a
	## cell of the conflict key that `Keys` compares, 03 R166), with an
	## expression a transform wrote (`Fixed`, the same in every row), or never
	## (`Default`, a transform's absent cell). `parts` is the cell as text, with
	## `Cell` where the row's value goes.
	Column : { name : Str, cell : [Field({ index : U64, optional : Bool, ty : Ast.SqlType, key : Bool }), Fixed, Default], parts : List(Batch.Part) }

	## When the rows of a captured list upsert are checked (03 R166, R167):
	## `Always`, or only when they become more than one statement (`Split`).
	When : [Always, Split]

	## The repeated-key check (03 R166): reached only through a template that
	## `Render.template` writes for a captured list upsert, so a program without
	## one does not hold its code (08 §7 item 5). Nominal, as `Dialect.RowTransform`.
	KeyCheck :: { run : List(Batch.Column), List(List(Code.Value)) -> Try({}, Str) }.{
		run : Batch.KeyCheck, List(Batch.Column), List(List(Code.Value)) -> Try({}, Str)
		run = |KeyCheck.(c), columns, rows| (c.run)(columns, rows)
	}

	## The one value of `KeyCheck`: the check of 03 R147 (3).
	key_check : Batch.KeyCheck
	key_check = KeyCheck.({ run: repeats })

	## `expand`, reached only through a value that the payload of a captured
	## insert holds (`Sql.write_ready` writes it while the compiler runs), so a
	## program without one does not hold its code (03 R166, R171; 08 §7 item 5).
	## Nominal, as `KeyCheck`.
	Expander :: { run : Batch.Template, Code.Value, U64 -> Try({ steps : List(Batch.Step), cells : List(Code.Value) }, Str) }.{
		run : Batch.Expander, Batch.Template, Code.Value, U64 -> Try({ steps : List(Batch.Step), cells : List(Code.Value) }, Str)
		run = |Expander.(e), t, value, cells_at| (e.run)(t, value, cells_at)
	}

	## The one value of `Expander`: `expand`.
	expander : Batch.Expander
	expander = Expander.({ run: Batch.expand })

	## Everything `expand` needs, as data: no functions (05 §14.2), except the
	## key check of a captured list upsert (03 R166).
	##
	## `head` is the text before the column list (`INSERT INTO "t" AS "t1"`),
	## `tail` the text after the rows (`ON CONFLICT ..`, `RETURNING ..`).
	## `source` is the captured record, or list of records (`many`).
	## `fields` names the fields of the row type in the order of its
	## `Code.Ty`, the order of a record's values: a row that the compiler
	## encoded (`Code.Binds`, a row with a column type of the package) is read
	## back with them (`Bind.decoded`).
	## `repeat_check` (03 R147, R166): `Off`; `Keys`, `check` compares the bound
	## forms of the cells marked `key` in `columns` (a list here would add its
	## reference counts to every program with a captured insert, 20 F-12.2b2.1);
	## `AnyTwo`, a key that cannot be compared, so two or more rows are refused.
	## `when` as `When`.
	## `one_row_steps` (03 R145, R150): one row per statement.
	## `max_rows` (03 R184): the most rows of one statement, from
	## `Adapter.max_rows` (the largest `U64` when the dialect has no limit).
	## `names`, `before`, `after`, `empty` (SQL Server, 19 G27, G29): a
	## statement is `head [(names)] before rows after tail`, or `head empty
	## tail` with no columns. Usually `" VALUES "`, `""`, `" DEFAULT VALUES"`;
	## `OUTPUT ..` goes in `before`; a `MERGE` source has no names here (the
	## tail has them), `before` `" (VALUES "` and `after` `")"`.
	Template : {
		source : [Input(U64), Pre(U64)],
		many : Bool,
		head : List(Batch.Part),
		columns : List(Batch.Column),
		tail : List(Batch.Part),
		placeholder : [Numbered(Str), Same(Str)],
		default_in_values : Bool,
		max_params : U64,
		max_rows : U64,
		result_columns : List(Str),
		fields : List(Str),
		repeat_check : [Off, AnyTwo(Batch.When), Keys({ when : Batch.When, check : Batch.KeyCheck })],
		one_row_steps : Bool,
		names : Bool,
		before : Str,
		after : Str,
		empty : Str,
	}

	## One finished statement (the same record as `Sql.Step`): an insert, so `Write`.
	Step : { sql : Str, plan : List({ from : Batch.From, ty : Ast.SqlType }), columns : List(Str), kind : [Read, Write, Script] }

	## The template with its sources renumbered as `Sql`'s sequencing renumbers
	## a plan: `Pre(k)` becomes `Pre(offset + k)`, `Input(k)` becomes
	## `Pre(offset + inputs_at + k)`.
	rebased : Batch.Template, U64, U64 -> Batch.Template
	rebased = |t, offset, inputs_at| {
		source = match t.source {
			Input(k) => Pre(offset + inputs_at + k)
			Pre(k) => Pre(offset + k)
		}
		{
			..t,
			source,
			head: rebased_parts(t.head, offset, inputs_at),
			columns: t.columns.map(|c| { ..c, parts: rebased_parts(c.parts, offset, inputs_at) }),
			tail: rebased_parts(t.tail, offset, inputs_at),
		}
	}

	## The statements of a template for the rows in `value` (a record, or a list
	## of records), and the row values their placeholders read, in order: the
	## plan of a statement reads the `j`th of them as `Pre(cells_at + j)`.
	## No rows give no statement. `Err` names what cannot be written.
	expand : Batch.Template, Code.Value, U64 -> Try({ steps : List(Batch.Step), cells : List(Code.Value) }, Str)
	expand = |t, value, cells_at| {
		rows = rows_of(value, t.many)?
		fixed = fixed_params(t)
		var $steps = []
		var $cells = []
		var $start = 0
		n = rows.len()
		while $start < n {
			first = rows.get($start) ?? []
			mask = presence(t.columns, first)
			# A run: the rows from `$start` with the same shape. With `DEFAULT` in
			# `VALUES` every row has the same columns.
			var $end = $start + 1
			if t.default_in_values {
				$end = n
			} else {
				var $going = Bool.True
				while $going and $end < n {
					if same_mask(presence(t.columns, rows.get($end) ?? []), mask) {
						$end = $end + 1
					} else {
						$going = Bool.False
					}
				}
			}
			included = if (t.default_in_values) t.columns.map(|_| Bool.True) else mask
			no_columns = !included.any(|b| b)
			# Statements of the run: one row each for `DEFAULT VALUES`; otherwise
			# as many rows as fit in `max_params` placeholders, and at most
			# `max_rows` rows (03 R184). A row's own count
			# is its field values (on a dialect with `DEFAULT`, rows of one run
			# can differ).
			var $at = $start
			while $at < $end {
				var $stop = $at + 1
				var $used = fixed + params_per_row(t.columns, presence(t.columns, rows.get($at) ?? []))
				if $used > t.max_params {
					return Err("one row of this insert needs ${$used.to_str()} placeholders; this dialect allows ${t.max_params.to_str()} in a statement")
				}
				if !no_columns and !t.one_row_steps {
					var $fits = Bool.True
					while $fits and $stop < $end and $stop - $at < t.max_rows {
						more = params_per_row(t.columns, presence(t.columns, rows.get($stop) ?? []))
						if $used + more <= t.max_params {
							$used = $used + more
							$stop = $stop + 1
						} else {
							$fits = Bool.False
						}
					}
				}
				done = statement(t, rows.sublist({ start: $at, len: $stop - $at }), included, no_columns, cells_at + $cells.len())
				$steps = $steps.append(done.step)
				$cells = $cells.concat(done.cells)
				$at = $stop
			}
			$start = $end
		}
		# All rows are checked before anything is sent (03 R147, R166, R167).
		checked(t, rows, $steps.len())?
		Ok({ steps: $steps, cells: $cells })
	}
}

rebased_parts : List(Batch.Part), U64, U64 -> List(Batch.Part)
rebased_parts = |parts, offset, inputs_at| parts.map(
	|p| match p {
		Param(x) =>
			match x.from {
				Input(k) => Param({ ..x, from: Pre(offset + inputs_at + k) })
				Pre(k) => Param({ ..x, from: Pre(offset + k) })
				Extra(_) => p
			}
		Text(_) | Cell => p
	},
)

## The text of the refusal: the text of the guard of 03 R136.
repeated_text : Str
repeated_text = "reify: ON CONFLICT DO UPDATE would change one row twice"

## The template's check of the rows (03 R166): `Split` only when the rows are
## more than one statement.
checked : Batch.Template, List(List(Code.Value)), U64 -> Try({}, Str)
checked = |t, rows, statements| {
	match t.repeat_check {
		Off => {}
		AnyTwo(w) => if applies(w, statements) and rows.len() > 1 {
			return Err(repeated_text)
		}
		Keys(k) => if applies(k.when, statements) {
			return k.check.run(t.columns, rows)
		}
	}
	Ok({})
}

applies : Batch.When, U64 -> Bool
applies = |w, statements| match w {
	Always => Bool.True
	Split => statements > 1
}

## The check of 03 R147: `Err` when two rows of an upsert could change one row.
## A row with a `NULL` key cell never conflicts; a key cell the row leaves out
## (`DEFAULT`) has no known value, so it is refused when there are two rows.
## Reached only through `key_check` (03 R166).
repeats : List(Batch.Column), List(List(Code.Value)) -> Try({}, Str)
repeats = |columns, rows| {
	var $keys = []
	for row in rows {
		match row_key(columns, row) {
			Key(k) => {
				$keys = $keys.append(k)
			}
			Unknown => if rows.len() > 1 {
				return Err(repeated_text)
			}
			Skip => {}
		}
	}
	# A sort of the key texts: a repeat is two neighbours (no pair by pair).
	sorted = sorted_keys($keys)
	var $i = 1
	while $i < sorted.len() {
		match bytes_order((sorted.get($i - 1) ?? "").to_utf8(), (sorted.get($i) ?? "").to_utf8()) {
			Same => return Err(repeated_text)
			_ => {}
		}
		$i = $i + 1
	}
	Ok({})
}

## The key of a row as one text: each key cell's bound form, with its kind and
## byte count in front. `Skip` for a `NULL` cell or a value that does not bind
## (its bind fails later); `Unknown` for a cell the row leaves out.
row_key : List(Batch.Column), List(Code.Value) -> [Key(Str), Skip, Unknown]
row_key = |columns, row| {
	var $key = ""
	var $skip = Bool.False
	for c in columns {
		match c.cell {
			Field(f) if f.key =>
				match row.get(f.index) {
					Ok(Absent) | Err(_) => return Unknown
					Ok(v) =>
						match bound(v) {
							Ok(cell) => {
								$key = Str.concat($key, cell)
							}
							Err(_) => {
								$skip = Bool.True
							}
						}
				}
			_ => {}
		}
	}
	if ($skip) Skip else Key($key)
}

## A value's bound form as `Bind.param` writes it for the types of one bound
## form (`Render.one_bound_form`): `Err` for `NULL` and for a value that does not
## bind. Not `Bind.param` itself, which added about 60 KB to every program with
## a captured insert (20 F-12.2b.5).
bound : Code.Value -> Try(Str, [Null])
bound = |value| match value {
	Tag("Ok", [inner]) | Wrap(inner) => bound(inner)
	Int(n) if n >= -9223372036854775808 and n <= 9223372036854775807 => Ok(with_cell("i", n.to_str()))
	Bool(b) => Ok(with_cell("b", if (b) "1" else "0"))
	Str(s) => Ok(with_cell("t", s))
	# A union tag without payloads binds as its name (05 §8.3).
	Tag(name, []) if name != "Err" => Ok(with_cell("t", name))
	List(items) => byte_items(items)
	_ => Err(Null)
}

## A `List(U8)` value: its bytes as numbers.
byte_items : List(Code.Value) -> Try(Str, [Null])
byte_items = |items| {
	var $out = ""
	for item in items {
		match item {
			Int(n) if n >= 0 and n <= 255 => {
				$out = Str.concat($out, "${n.to_str()},")
			}
			_ => return Err(Null)
		}
	}
	Ok(with_cell("x", $out))
}

## A key cell: its kind, its byte count, `:`, its text. Texts, not byte lists:
## a `List.concat` of bytes added about 21 KB to a program that had none (20 F-12.2b.5).
with_cell : Str, Str -> Str
with_cell = |kind, text| "${kind}${text.count_utf8_bytes().to_str()}:${text}"

## The key texts in order: a bottom-up merge sort written as loops. A
## `List.sort_with` here added about 190 KB to every program with a captured
## insert (20 F-12.2b.5).
sorted_keys : List(Str) -> List(Str)
sorted_keys = |keys| {
	n = keys.len()
	var $xs = keys
	var $width = 1
	while $width < n {
		var $out = []
		var $lo = 0
		while $lo < n {
			mid = if ($lo + $width < n) $lo + $width else n
			hi = if ($lo + 2 * $width < n) $lo + 2 * $width else n
			var $i = $lo
			var $j = mid
			while $i < mid or $j < hi {
				left = $xs.get($i) ?? ""
				right = $xs.get($j) ?? ""
				take_left = if $i >= mid {
					Bool.False
				} else if $j >= hi {
					Bool.True
				} else {
					match bytes_order(left.to_utf8(), right.to_utf8()) {
						After => Bool.False
						_ => Bool.True
					}
				}
				if take_left {
					$out = $out.append(left)
					$i = $i + 1
				} else {
					$out = $out.append(right)
					$j = $j + 1
				}
			}
			$lo = hi
		}
		$xs = $out
		$width = $width * 2
	}
	$xs
}

## The order of two byte strings, first-order.
bytes_order : List(U8), List(U8) -> [Before, Same, After]
bytes_order = |a, b| {
	var $i = 0
	while $i < a.len() and $i < b.len() {
		x = a.get($i) ?? 0
		y = b.get($i) ?? 0
		if x < y {
			return Before
		}
		if x > y {
			return After
		}
		$i = $i + 1
	}
	if a.len() < b.len() {
		Before
	} else if a.len() > b.len() {
		After
	} else {
		Same
	}
}

## The field values of each row.
rows_of : Code.Value, Bool -> Try(List(List(Code.Value)), Str)
rows_of = |value, many|
	if many {
		match value {
			List(items) => items.map_try(fields_of)
			Wrap(List(items)) => items.map_try(fields_of)
			_ => Err("the rows of an insert are not a list")
		}
	} else {
		fields_of(value).map_ok(|row| [row])
	}

fields_of : Code.Value -> Try(List(Code.Value), Str)
fields_of = |value| match value {
	Record(vals) => Ok(vals)
	Wrap(Record(vals)) => Ok(vals)
	Wrap(Wrap(Record(vals))) => Ok(vals)
	_ => Err("a row of an insert is not a record")
}

## Whether each column has a value in this row: a `?:` field the row leaves
## out has none, and neither has a transform's absent cell.
presence : List(Batch.Column), List(Code.Value) -> List(Bool)
presence = |columns, row| columns.map(
	|c| match c.cell {
		Field(f) =>
			match row.get(f.index) {
				Ok(Absent) => Bool.False
				Ok(_) => Bool.True
				Err(_) => Bool.False
			}
		Fixed => Bool.True
		Default => Bool.False
	},
)

same_mask : List(Bool), List(Bool) -> Bool
same_mask = |a, b| a.len() == b.len() and a.map2(b, |x, y| x == y).all(|x| x)

## The placeholders one row adds: one per field value it has.
params_per_row : List(Batch.Column), List(Bool) -> U64
params_per_row = |columns, mask| {
	var $n = 0
	var $i = 0
	for c in columns {
		match c.cell {
			Field(_) if mask.get($i) ?? Bool.False => {
				$n = $n + 1
			}
			_ => {}
		}
		$i = $i + 1
	}
	$n
}

## The placeholders a statement has besides its rows' values: those of the
## head, the tail and the transform's cells, each counted once (a value read
## twice is one placeholder).
fixed_params : Batch.Template -> U64
fixed_params = |t| {
	var $seen = []
	for p in t.head.concat(t.tail).concat(t.columns.join_map(|c| c.parts)) {
		match p {
			Param(x) =>
				if !$seen.contains(x.from) {
					$seen = $seen.append(x.from)
				}
			Text(_) | Cell => {}
		}
	}
	$seen.len()
}

## A statement being written: its text, its plan, and the row values it reads.
Out : { sql : Str, plan : List({ from : Batch.From, ty : Ast.SqlType }), cells : List(Code.Value) }

placeholder_text : [Numbered(Str), Same(Str)], U64 -> Str
placeholder_text = |style, k| match style {
	Numbered(prefix) => "${prefix}${(k + 1).to_str()}"
	Same(text) => text
}

## The parts written out: text, and each placeholder numbered by first use (a
## value read twice is one placeholder). A `Cell` mark appears only in a
## column's parts, which `cell_text` writes.
write : Out, List(Batch.Part), Batch.Template -> Out
write = |out, parts, t| {
	var $o = out
	for p in parts {
		match p {
			Text(s) => {
				$o = { ..$o, sql: Str.concat($o.sql, s) }
			}
			Param(x) =>
				match $o.plan.find_first_index(|q| q.from == x.from) {
					Ok(k) => {
						$o = { ..$o, sql: Str.concat($o.sql, placeholder_text(t.placeholder, k)) }
					}
					Err(_) => {
						$o = { ..$o, sql: Str.concat($o.sql, placeholder_text(t.placeholder, $o.plan.len())), plan: $o.plan.append(x) }
					}
				}
			Cell => {}
		}
	}
	$o
}

## One cell of a row: its value's placeholder (with the cast its parts carry),
## or `DEFAULT` for a value the row leaves out.
cell_text : Out, Batch.Column, List(Code.Value), Batch.Template, U64 -> Out
cell_text = |out, column, row, t, cells_at| match column.cell {
	Field(f) =>
		match row.get(f.index) {
			Ok(Absent) | Err(_) => { ..out, sql: Str.concat(out.sql, "DEFAULT") }
			Ok(v) => {
				var $o = out
				for p in column.parts {
					match p {
						Text(s) => {
							$o = { ..$o, sql: Str.concat($o.sql, s) }
						}
						Cell => {
							from = Pre(cells_at + $o.cells.len())
							$o = { sql: Str.concat($o.sql, placeholder_text(t.placeholder, $o.plan.len())), plan: $o.plan.append({ from, ty: f.ty }), cells: $o.cells.append(v) }
						}
						Param(_) => {
							$o = write($o, [p], t)
						}
					}
				}
				$o
			}
		}
	Fixed => write(out, column.parts, t)
	Default => { ..out, sql: Str.concat(out.sql, "DEFAULT") }
}

## One statement of `rows`, all of one shape, with the columns `included`.
statement : Batch.Template, List(List(Code.Value)), List(Bool), Bool, U64 -> { step : Batch.Step, cells : List(Code.Value) }
statement = |t, rows, included, no_columns, cells_at| {
	var $o = write({ sql: "", plan: [], cells: [] }, t.head, t)
	if no_columns {
		$o = { ..$o, sql: Str.concat($o.sql, t.empty) }
	} else {
		var $names = []
		var $i = 0
		for c in t.columns {
			if included.get($i) ?? Bool.False {
				$names = $names.append(c.name)
			}
			$i = $i + 1
		}
		$o = { ..$o, sql: Str.concat($o.sql, if (t.names) " (${Str.join_with($names, ", ")})${t.before}" else t.before) }
		var $first_row = Bool.True
		for row in rows {
			$o = { ..$o, sql: Str.concat($o.sql, if ($first_row) "(" else ", (") }
			$first_row = Bool.False
			var $j = 0
			var $first_cell = Bool.True
			for c in t.columns {
				if included.get($j) ?? Bool.False {
					if !$first_cell {
						$o = { ..$o, sql: Str.concat($o.sql, ", ") }
					}
					$first_cell = Bool.False
					$o = cell_text($o, c, row, t, cells_at)
				}
				$j = $j + 1
			}
			$o = { ..$o, sql: Str.concat($o.sql, ")") }
		}
		$o = { ..$o, sql: Str.concat($o.sql, t.after) }
	}
	$o = write($o, t.tail, t)
	{ step: { sql: $o.sql, plan: $o.plan, columns: t.result_columns, kind: Write }, cells: $o.cells }
}

## A captured insert of rows of two columns `(a, b)` for the expects: `max_params`
## and `max_rows` as given.
pair_template : U64, U64 -> Batch.Template
pair_template = |max_params, max_rows| {
	source: Input(0),
	many: Bool.True,
	head: [Text("INSERT INTO t")],
	columns: [
		{ name: "a", cell: Field({ index: 0, optional: Bool.False, ty: BigInt, key: Bool.False }), parts: [Cell] },
		{ name: "b", cell: Field({ index: 1, optional: Bool.False, ty: BigInt, key: Bool.False }), parts: [Cell] },
	],
	tail: [],
	placeholder: Numbered("@p"),
	default_in_values: Bool.True,
	max_params,
	max_rows,
	result_columns: [],
	fields: ["a", "b"],
	repeat_check: Off,
	one_row_steps: Bool.False,
	names: Bool.True,
	before: " VALUES ",
	after: "",
	empty: " DEFAULT VALUES",
}

## The rows of each statement of `n` pairs.
pair_steps : Batch.Template, U64 -> List(U64)
pair_steps = |t, n| {
	var $rows = []
	var $i = 0
	while $i < n {
		$rows = $rows.append(Record([Int($i.to_i128()), Int($i.to_i128())]))
		$i = $i + 1
	}
	rows = $rows
	match Batch.expand(t, List(rows), 0) {
		Ok(e) => e.steps.map(|s| s.plan.len() // 2)
		Err(_) => []
	}
}

# 03 R184: 1,500 rows of two columns on SQL Server (2,098 placeholders, 1,000
# rows) are two statements of 1,000 and 500 rows; with no row limit, the
# placeholders alone give 1,049 and 451 (10738 on the engine).
expect pair_steps(pair_template(2098, 1000), 1500) == [1000, 500]
expect pair_steps(pair_template(2098, 18446744073709551615), 1500) == [1049, 451]
expect pair_steps(pair_template(65535, 1000), 2001) == [1000, 1000, 1]
expect pair_steps(pair_template(65535, 1000), 1000) == [1000]
