## The row format: a result row, as a driver returns it,
## read into the Roc type of a statement's result through the compiler-derived
## `parser_for` of that type.
##
## A result's columns are named by their path in the result type (`name`,
## `0.name`, `author.id`, `value` for a result that is one value), as
## `Translate.outputs` names them, and an outer-joined row adds a `__present`
## column. The format walks the type the way the derived parser asks:
## a record reads the columns under its prefix, a tuple item `<i>.`, a value its
## one column. So a join's nested pairs, a left-joined `Try(row, [Null])` and a
## nullable `Try(a, [Null])` field all decode from the flat row.
##
## SQL `NULL` is three things here. In a `Try(a, [Null])` it is `Err(Null)`; in a
## `?:` field it is an absent field; anywhere else it is a `Decode` error naming
## the column. Which columns are of the first kind is read from the result type
## while the compiler runs (`nullable_columns`), so the format knows it per row.
##
## Only lossless conversions are made: an integer for an integer type
## in its range, a real or an integer for a float, `TRUE`/`FALSE` or the integers
## 0 and 1 for a `Bool`, text for `Str`, bytes for `List(U8)`. Anything else is a
## `Decode` error that names the column, the type expected and the value found.
##
## This is run-time code: no `==` on an AST value, no function arguments in a
## recursive walk. Internal: `Sql` builds the decoder of each statement.
import Dialect

Decode :: {}.{

	## Why a row did not decode: the column, what the Roc type needed, what the
	## row held.
	Problem : [Decode({ column : Str, expected : Str, found : Str })]

	## The derived parser's position in one row.
	##
	## - `cols`: the row's columns, by name;
	## - `nullable`: the columns whose `NULL` is a value (`Err(Null)`);
	## - `prefix`: the path of the value being read, ending in `.` (empty at the top);
	## - `frames`: the records and tuples being read, innermost last, each with
	##   its own prefix and, for a record, the field names still to read;
	## - `items`: the bytes of a `List(U8)` being read, one cell each;
	## - `rows`: the elements of a nested list being read, each a
	##   row of its own, and `saved` the row they came from, to go back to.
	State :: {
		cols : List({ name : Str, cell : Dialect.Cell }),
		nullable : List(Str),
		prefix : Str,
		frames : List({ prefix : Str, heads : List(Str) }),
		items : List(Dialect.Cell),
		in_list : Bool,
		rows : List(Dialect.Row),
		saved : List({ cols : Dialect.Row, nullable : List(Str), prefix : Str, frames : List({ prefix : Str, heads : List(Str) }), rows : List(Dialect.Row) }),
	}

	## The format the derived parsers read: rows of `Dialect.Cell`s.
	Format :: [Row].{
		rename_field : Decode.Format, Str -> Str
		rename_field = |_, name| name

		missing_field : Decode.Format, Str -> Decode.Problem
		missing_field = |_, name| Decode({ column: name, expected: "a value", found: "NULL or no column" })

		invalid_value : Decode.Format, Decode.State -> Decode.Problem
		invalid_value = |_, Decode.State.(s)| Decode({ column: here(s.prefix), expected: "a valid value", found: found_at(s.cols, s.prefix) })

		parse_str : Decode.Format, Decode.State -> Try({ value : Str, rest : Decode.State }, Decode.Problem)
		parse_str = |_, state| {
			t = take(state)?
			match t.cell {
				Text(x) => Ok({ value: x, rest: t.rest })
				Typed(x) => Ok({ value: x.text, rest: t.rest })
				other => Err(wrong(t.name, "text", other))
			}
		}

		parse_bool : Decode.Format, Decode.State -> Try({ value : Bool, rest : Decode.State }, Decode.Problem)
		parse_bool = |_, state| {
			t = take(state)?
			match t.cell {
				Bool(b) => Ok({ value: b, rest: t.rest })
				Int(0) => Ok({ value: Bool.False, rest: t.rest })
				Int(1) => Ok({ value: Bool.True, rest: t.rest })
				other => Err(wrong(t.name, "a Bool (TRUE, FALSE, 0 or 1)", other))
			}
		}

		parse_i8 : Decode.Format, Decode.State -> Try({ value : I8, rest : Decode.State }, Decode.Problem)
		parse_i8 = |_, state| int(state, "I8", |n| n.to_i8_try())

		parse_i16 : Decode.Format, Decode.State -> Try({ value : I16, rest : Decode.State }, Decode.Problem)
		parse_i16 = |_, state| int(state, "I16", |n| n.to_i16_try())

		parse_i32 : Decode.Format, Decode.State -> Try({ value : I32, rest : Decode.State }, Decode.Problem)
		parse_i32 = |_, state| int(state, "I32", |n| n.to_i32_try())

		parse_i64 : Decode.Format, Decode.State -> Try({ value : I64, rest : Decode.State }, Decode.Problem)
		parse_i64 = |_, state| int(state, "I64", |n| Ok(n))

		parse_i128 : Decode.Format, Decode.State -> Try({ value : I128, rest : Decode.State }, Decode.Problem)
		parse_i128 = |_, state| int(state, "I128", |n| Ok(n.to_i128()))

		parse_u8 : Decode.Format, Decode.State -> Try({ value : U8, rest : Decode.State }, Decode.Problem)
		parse_u8 = |_, state| int(state, "U8", |n| n.to_u8_try())

		parse_u16 : Decode.Format, Decode.State -> Try({ value : U16, rest : Decode.State }, Decode.Problem)
		parse_u16 = |_, state| int(state, "U16", |n| n.to_u16_try())

		parse_u32 : Decode.Format, Decode.State -> Try({ value : U32, rest : Decode.State }, Decode.Problem)
		parse_u32 = |_, state| int(state, "U32", |n| n.to_u32_try())

		parse_u64 : Decode.Format, Decode.State -> Try({ value : U64, rest : Decode.State }, Decode.Problem)
		parse_u64 = |_, state| int(state, "U64", |n| n.to_u64_try())

		## A `U128` in each form that a plugin's column type stores it (27
		## R543): an integer, its digits (`NUMERIC(39)`, `UHUGEINT`), or 16
		## bytes, the most significant first (`BLOB`, `BINARY(16)`).
		parse_u128 : Decode.Format, Decode.State -> Try({ value : U128, rest : Decode.State }, Decode.Problem)
		parse_u128 = |_, state| {
			t = take(state)?
			value = match t.cell {
				Int(n) => n.to_u128_try()
				Text(x) => U128.from_str(x)
				Typed(x) => U128.from_str(x.text)
				Bytes(bs) => u128_of_bytes(bs)
				_ => Err(NotU128)
			}
			match value {
				Ok(n) => Ok({ value: n, rest: t.rest })
				Err(_) => Err(wrong(t.name, "a U128 (an integer from 0, its digits, or 16 bytes big-endian)", t.cell))
			}
		}

		parse_f64 : Decode.Format, Decode.State -> Try({ value : F64, rest : Decode.State }, Decode.Problem)
		parse_f64 = |_, state| {
			t = take(state)?
			match t.cell {
				Real(f) => Ok({ value: f, rest: t.rest })
				Int(n) => Ok({ value: n.to_f64(), rest: t.rest })
				other => Err(wrong(t.name, "a number", other))
			}
		}

		parse_f32 : Decode.Format, Decode.State -> Try({ value : F32, rest : Decode.State }, Decode.Problem)
		parse_f32 = |_, state| {
			t = take(state)?
			match t.cell {
				Real(f) => Ok({ value: f.to_f32_wrap(), rest: t.rest })
				Int(n) => Ok({ value: n.to_f64().to_f32_wrap(), rest: t.rest })
				other => Err(wrong(t.name, "a number", other))
			}
		}

		## `NUMERIC` as text (PostgreSQL), or an integer. `NaN` and `Infinity`
		## are not Dec values, so they are decode errors.
		parse_dec : Decode.Format, Decode.State -> Try({ value : Dec, rest : Decode.State }, Decode.Problem)
		parse_dec = |_, state| {
			t = take(state)?
			from_text = |x| Dec.from_str(x).map_err(|_| wrong(t.name, "a Dec", t.cell))
			match t.cell {
				Int(n) => Ok({ value: n.to_dec(), rest: t.rest })
				Text(x) => Ok({ value: from_text(x)?, rest: t.rest })
				Typed(x) => Ok({ value: from_text(x.text)?, rest: t.rest })
				other => Err(wrong(t.name, "a Dec", other))
			}
		}

		## The text of an exact number (`Sql.Numeric`): `NUMERIC` or `DECIMAL`
		## as text with its scale (`3.37500`), or an integer. A real is
		## refused: its digits are not exact.
		parse_decimal_text : Decode.Format, Decode.State -> Try({ value : Str, rest : Decode.State }, Decode.Problem)
		parse_decimal_text = |_, state| {
			t = take(state)?
			match t.cell {
				Text(x) => Ok({ value: x, rest: t.rest })
				Typed(x) => Ok({ value: x.text, rest: t.rest })
				Int(i) => Ok({ value: i.to_str(), rest: t.rest })
				other => Err(wrong(t.name, "an exact number (a Sql.Numeric)", other))
			}
		}

		## `Ok` when the value here is SQL `NULL`: for an outer-joined row its
		## `__present` column, otherwise its own column.
		parse_null : Decode.Format, Decode.State -> Try(Decode.State, Decode.Problem)
		parse_null = |_, Decode.State.(s)| {
			cell = match lookup(s.cols, "${s.prefix}__present") {
				Ok(c) => c
				Err(_) => lookup(s.cols, here(s.prefix)) ?? Null
			}
			match cell {
				Null => Ok(Decode.State.(s))
				other => Err(wrong(here(s.prefix), "NULL", other))
			}
		}

		parse_tuple_start : Decode.Format, Decode.State, U64 -> Try(Decode.State, Decode.Problem)
		parse_tuple_start = |_, Decode.State.(s), _| Ok(Decode.State.({ ..s, frames: s.frames.append({ prefix: s.prefix, heads: [] }), prefix: "${s.prefix}0." }))

		parse_tuple_next : Decode.Format, Decode.State, U64, U64 -> Try(Decode.State, Decode.Problem)
		parse_tuple_next = |_, Decode.State.(s), i, _| {
			outer = s.frames.last().map_ok(|f| f.prefix) ?? ""
			Ok(Decode.State.({ ..s, prefix: "${outer}${i.to_str()}." }))
		}

		parse_tuple_end : Decode.Format, Decode.State, U64 -> Try(Decode.State, Decode.Problem)
		parse_tuple_end = |_, Decode.State.(s), _| {
			outer = s.frames.last().map_ok(|f| f.prefix) ?? ""
			Ok(Decode.State.({ ..s, frames: s.frames.drop_last(1), prefix: outer }))
		}

		## A record reads the columns under its prefix, one field per name
		## before the next `.`.
		parse_record_start : Decode.Format, Decode.State -> Try([Counted({ len : U64, rest : Decode.State }), Uncounted(Decode.State)], Decode.Problem)
		parse_record_start = |_, Decode.State.(s)| Ok(Uncounted(Decode.State.({ ..s, frames: s.frames.append({ prefix: s.prefix, heads: heads(s.cols, s.prefix) }) })))

		## The next field. A `NULL` column of a field that is not a `Try` is
		## skipped, so a `?:` field is absent (and a required one is missing).
		parse_record_field : Decode.Format,
		Encoding.FieldName.FieldNames(_shape),
		Decode.State -> Try(
			[
				Field({ field : Encoding.FieldName(_shape), rest : Decode.State }),
				TryField({ name : Str, rest : Decode.State }),
				TryFieldCaseless({ name : Str, rest : Decode.State }),
				Continue(Decode.State),
				Done(Decode.State),
			],
			Decode.Problem,
		)
		parse_record_field = |_, _fields, Decode.State.(s)| match s.frames.last() {
			Err(_) => Ok(Done(Decode.State.(s)))
			Ok(frame) =>
				match frame.heads {
					[] => Ok(Done(Decode.State.({ ..s, frames: s.frames.drop_last(1), prefix: frame.prefix })))
					[h, .. as others] => {
						full = "${frame.prefix}${h}"
						frames = s.frames.drop_last(1).append({ ..frame, heads: others })
						skip = match lookup(s.cols, full) {
							Ok(Null) => !s.nullable.contains(full)
							_ => Bool.False
						}
						if skip {
							Ok(Continue(Decode.State.({ ..s, frames, prefix: frame.prefix })))
						} else {
							Ok(TryField({ name: h, rest: Decode.State.({ ..s, frames, prefix: "${full}." }) }))
						}
					}
				}
		}

		parse_record_after_field : Decode.Format, Decode.State -> Try([Continue(Decode.State), Done(Decode.State)], Decode.Problem)
		parse_record_after_field = |_, Decode.State.(s)| Ok(Continue(Decode.State.({ ..s, prefix: s.frames.last().map_ok(|f| f.prefix) ?? "" })))

		skip_record_field : Decode.Format, Decode.State -> Try(Decode.State, Decode.Problem)
		skip_record_field = |_, Decode.State.(s)| Ok(Decode.State.({ ..s, prefix: s.frames.last().map_ok(|f| f.prefix) ?? "" }))

		## A list is a `List(U8)` read from bytes, or a nested list:
		## a column that `nullable_columns` marks `<name>[json]`, whose text is
		## a JSON array. Each element of the array is read as a row of its own:
		## an object's keys (a nested object's as `key.inner`) are its columns,
		## and any other value is its column `value`.
		parse_list_start : Decode.Format, Decode.State -> Try([Counted({ len : U64, rest : Decode.State }), Uncounted(Decode.State)], Decode.Problem)
		parse_list_start = |_, state| {
			t = take(state)?
			Decode.State.(s) = t.rest
			if s.nullable.contains("${t.name}[json]") and !s.in_list {
				text = match t.cell {
					Text(x) => x
					Typed(x) => x.text
					Bytes(bs) => Str.from_utf8(bs) ?? ""
					other => return Err(wrong(t.name, "a JSON array (a nested list)", other))
				}
				elements = match json_rows(text) {
					Ok(found) => found
					Err(why) => return Err(Decode({ column: t.name, expected: "a JSON array (a nested list)", found: why }))
				}
				back = { cols: s.cols, nullable: s.nullable, prefix: s.prefix, frames: s.frames, rows: s.rows }
				Ok(Uncounted(Decode.State.({ ..s, rows: elements, nullable: element_nullable(s.nullable, t.name), saved: s.saved.append(back) })))
			} else {
				match t.cell {
					Bytes(bs) => Ok(Uncounted(Decode.State.({ ..s, items: bs.map(|b| Int(b.to_i64())), in_list: Bool.True })))
					other => Err(wrong(t.name, "bytes", other))
				}
			}
		}

		parse_list_next : Decode.Format, Decode.State -> Try([Item(Decode.State), Done(Decode.State)], Decode.Problem)
		parse_list_next = |_, Decode.State.(s)|
			if s.in_list or s.saved.is_empty() {
				match s.items {
					[] => Ok(Done(Decode.State.({ ..s, in_list: Bool.False })))
					_ => Ok(Item(Decode.State.(s)))
				}
			} else {
				match (s.rows, s.saved.last()) {
					([first, .. as others], _) => Ok(Item(Decode.State.({ ..s, cols: first, rows: others, prefix: "", frames: [] })))
					([], Ok(back)) => Ok(Done(Decode.State.({ ..s, cols: back.cols, nullable: back.nullable, prefix: back.prefix, frames: back.frames, rows: back.rows, saved: s.saved.drop_last(1) })))
					([], Err(_)) => Ok(Done(Decode.State.(s)))
				}
			}

		parse_list_after_item : Decode.Format, Decode.State -> Try([Continue(Decode.State), Done(Decode.State)], Decode.Problem)
		parse_list_after_item = |_, state| Ok(Continue(state))

		## A tag union without payloads, stored as the tag's name.
		parse_tag_union : Decode.Format, Encoding.ParseTagUnionSpec(a, Decode.Format, Decode.State, Decode.Problem), Decode.State -> Try({ value : a, rest : Decode.State }, Decode.Problem)
		parse_tag_union = |format, spec, state| {
			t = take(state)?
			match t.cell {
				Text(tag) => {
					bad = wrong(t.name, "a tag of the union", t.cell)
					Encoding.ParseTagUnionSpec.parse(
						spec,
						{
							tag,
							encoding: format,
							state: t.rest,
							start_payloads: |st, n| if (n == 0) Ok(st) else Err(bad),
							next_payload: |_, _, _| Err(bad),
							finish_payloads: |st, n| if (n == 0) Ok(st) else Err(bad),
							missing: bad,
						},
					)
				}
				other => Err(wrong(t.name, "a tag name", other))
			}
		}
	}

	## What a result type must provide to be decoded: the derived parser, or
	## a hand-written one (the column types of `Sql`).
	output.Readable : where [output.parser_for : Decode.Format -> (Decode.State -> Try({ value : output, rest : Decode.State }, Decode.Problem))]

	## One row as an `output`. `nullable` names the columns whose `NULL` is a
	## value (`nullable_columns`).
	row : Dialect.Row, List(Str) -> Try(output, Decode.Problem) where [output.Decode.Readable]
	row = |cols, nullable| {
		Out : output
		parse = Out.parser_for(Decode.Format.Row)
		parse(Decode.State.({ cols, nullable, prefix: "", frames: [], items: [], in_list: Bool.False, rows: [], saved: [] })).map_ok(|r| r.value)
	}

	## Every row of a reply.
	rows : Dialect.Reply, List(Str) -> Try(List(output), Decode.Problem) where [output.Decode.Readable]
	rows = |reply, nullable| {
		Out : output
		parse = Out.parser_for(Decode.Format.Row)
		reply.rows.map_try(|cols| parse(Decode.State.({ cols, nullable, prefix: "", frames: [], items: [], in_list: Bool.False, rows: [], saved: [] })).map_ok(|r| r.value))
	}

	## The reply's shape against the result type `ty`, before any row is
	## read (`Sql.Unchecked.query`): two columns of one name are
	## refused. When the driver gives the reply's columns (`Reply.columns`), a
	## required field with no column is refused also when there are no rows,
	## and so is a field whose Roc type cannot read the column's type. A type
	## name the check does not know passes; the check never refuses a column
	## that the row format would read.
	shape : Dialect.Reply, Code.Ty -> Try({}, Decode.Problem)
	shape = |reply, ty| {
		given = reply.?columns
		names = match given {
			Ok(cs) => cs.map(|c| c.name)
			Err(_) => (reply.rows.first() ?? []).map(|c| c.name)
		}
		for n in names {
			count = names.count_if(|m| m == n)
			if count > 1 {
				return Err(Decode({ column: n, expected: "one column of this name", found: "${count.to_str()} columns" }))
			}
		}
		match given {
			Err(_) => Ok({})
			Ok(cs) => {
				for f in top_fields(ty) {
					match cs.find_first(|c| c.name == f.name) {
						Err(_) =>
							if f.required {
								return Err(Decode({ column: f.name, expected: "a column", found: "no column of that name" }))
							}
						Ok(c) => {
							kind = field_kind(f.ty)
							if !fits(kind, c.type_name) {
								return Err(Decode({ column: f.name, expected: kind_words(kind), found: "a column of type ${c.type_name}" }))
							}
						}
					}
				}
				Ok({})
			}
		}
	}

	## The columns of a result of type `ty` whose `NULL` is a value of a
	## `Try(a, [Null])`, not an absent `?:` field. Read while the compiler runs.
	## A nested list's column is marked `<name>[json]`, and the nullable
	## columns of its elements are `<name>[].<column>` (`<name>[]` for an
	## element that is one nullable value).
	nullable_columns : Code.Ty -> List(Str)
	nullable_columns = |ty| nullable_at(ty, "")
}

## The columns under `prefix` whose `NULL` is `Err(Null)`.
nullable_at : Code.Ty, Str -> List(Str)
nullable_at = |ty, prefix| match ty {
	Record(fields) => fields.join_map(|f| nullable_at(f.ty, "${prefix}${f.name}."))
	Tuple(items) => items.map_with_index(|t, i| (t, i)).join_map(|(t, i)| nullable_at(t, "${prefix}${i.to_str()}."))
	Named(name, [inner, ..], _) if name == "Builtin.Try" =>
		match inner {
			Record(_) | Tuple(_) => nullable_at(inner, prefix)
			Named(_, _, Record(_)) => nullable_at(inner, prefix)
			# A nullable list column (03 R300): NULL, or the list's JSON.
			ListOf(U8) => [if (prefix == "") "value" else prefix.drop_suffix(".")]
			ListOf(_) => [if (prefix == "") "value" else prefix.drop_suffix(".")].concat(nullable_at(inner, prefix))
			_ => [if (prefix == "") "value" else prefix.drop_suffix(".")]
		}
	Named(_, _, backing) => nullable_at(backing, prefix)
	ListOf(U8) => []
	ListOf(item) => {
		name = here(prefix)
		["${name}[json]"].concat(nullable_at(item, "${name}[]."))
	}
	_ => []
}

## The nullable columns of the elements of the nested list `name`.
element_nullable : List(Str), Str -> List(Str)
element_nullable = |nullable, name| {
	under = "${name}[]."
	nullable.keep_oks(
		|n|
			if n == "${name}[]" {
				Ok("value")
			} else if n.starts_with(under) {
				Ok(n.drop_prefix(under))
			} else {
				Err(Other)
			},
	)
}

# ---------------------------------------------------------------------------
# JSON, as the engines write a nested list (03 R250): an array of objects or
# of values. Each element becomes a row; a nested object's keys are joined
# with `.` (SQL Server's `FOR JSON PATH` nests the columns `author.id`). An
# array inside an element is refused. Every loop moves forward or stops.

## The elements of a JSON array, each as a row.
json_rows : Str -> Try(List(Dialect.Row), Str)
json_rows = |text| {
	b = text.to_utf8()
	var $i = skip_ws(b, 0)
	match b.get($i) {
		Ok('[') => {}
		_ => return Err("text that is not a JSON array")
	}
	$i = skip_ws(b, $i + 1)
	var $rows = []
	match b.get($i) {
		Ok(']') => return Ok([])
		_ => {}
	}
	while $i < b.len() {
		match b.get($i) {
			Ok('{') => {
				o = json_object(b, $i, "", [])?
				$rows = $rows.append(o.cols)
				$i = o.at
			}
			_ => {
				v = json_value(b, $i)?
				$rows = $rows.append([{ name: "value", cell: v.cell }])
				$i = v.at
			}
		}
		$i = skip_ws(b, $i)
		match b.get($i) {
			Ok(',') => {
				$i = skip_ws(b, $i + 1)
			}
			Ok(']') => return Ok($rows)
			_ => return Err("JSON with no `,` or `]` at byte ${$i.to_str()}")
		}
	}
	Err("JSON that ends inside the array")
}

## An object from its `{` at `start`: its keys under `prefix`, after `acc`.
json_object : List(U8), U64, Str, Dialect.Row -> Try({ at : U64, cols : Dialect.Row }, Str)
json_object = |b, start, prefix, acc| {
	var $i = skip_ws(b, start + 1)
	var $cols = acc
	match b.get($i) {
		Ok('}') => return Ok({ at: $i + 1, cols: $cols })
		_ => {}
	}
	while $i < b.len() {
		key = json_string(b, $i)?
		$i = skip_ws(b, key.at)
		match b.get($i) {
			Ok(':') => {}
			_ => return Err("JSON with no `:` at byte ${$i.to_str()}")
		}
		$i = skip_ws(b, $i + 1)
		name = "${prefix}${key.text}"
		match b.get($i) {
			Ok('{') => {
				o = json_object(b, $i, "${name}.", $cols)?
				$cols = o.cols
				$i = o.at
			}
			_ => {
				v = json_value(b, $i)?
				$cols = $cols.append({ name, cell: v.cell })
				$i = v.at
			}
		}
		$i = skip_ws(b, $i)
		match b.get($i) {
			Ok(',') => {
				$i = skip_ws(b, $i + 1)
			}
			Ok('}') => return Ok({ at: $i + 1, cols: $cols })
			_ => return Err("JSON with no `,` or `}` at byte ${$i.to_str()}")
		}
	}
	Err("JSON that ends inside an object")
}

## A value other than an object: a string, a number, `true`, `false`, `null`.
json_value : List(U8), U64 -> Try({ at : U64, cell : Dialect.Cell }, Str)
json_value = |b, i| match b.get(i) {
	Ok('"') => json_string(b, i).map_ok(|x| { at: x.at, cell: Text(x.text) })
	Ok('t') if b.sublist({ start: i, len: 4 }) == "true".to_utf8() => Ok({ at: i + 4, cell: Bool(Bool.True) })
	Ok('f') if b.sublist({ start: i, len: 5 }) == "false".to_utf8() => Ok({ at: i + 5, cell: Bool(Bool.False) })
	Ok('n') if b.sublist({ start: i, len: 4 }) == "null".to_utf8() => Ok({ at: i + 4, cell: Null })
	Ok('[') => Err("a JSON array inside an element of a nested list")
	Ok(c) if c == '-' or (c >= '0' and c <= '9') => {
		var $j = i
		var $real = Bool.False
		while $j < b.len() and number_byte(b.get($j) ?? ' ') {
			c2 = b.get($j) ?? ' '
			if c2 == '.' or c2 == 'e' or c2 == 'E' {
				$real = Bool.True
			}
			$j = $j + 1
		}
		text = Str.from_utf8(b.sublist({ start: i, len: $j - i })) ?? ""
		whole = if ($real) Err(Real) else I64.from_str(text).map_err(|_| Real)
		match whole {
			Ok(n) => Ok({ at: $j, cell: Int(n) })
			Err(_) =>
				match F64.from_str(text) {
					Ok(f) => Ok({ at: $j, cell: Real(f) })
					Err(_) => Err("the JSON number ${text}")
				}
		}
	}
	_ => Err("JSON with no value at byte ${i.to_str()}")
}

number_byte : U8 -> Bool
number_byte = |c| (c >= '0' and c <= '9') or c == '-' or c == '+' or c == '.' or c == 'e' or c == 'E'

## A string from its `"` at `i`, with its escapes; `\u` escapes of UTF-16,
## surrogate pairs too.
json_string : List(U8), U64 -> Try({ at : U64, text : Str }, Str)
json_string = |b, i| {
	match b.get(i) {
		Ok('"') => {}
		_ => return Err("JSON with no string at byte ${i.to_str()}")
	}
	var $j = i + 1
	var $out = []
	while $j < b.len() {
		c = b.get($j) ?? 0
		if c == '"' {
			return match Str.from_utf8($out) {
				Ok(text) => Ok({ at: $j + 1, text })
				Err(_) => Err("a JSON string that is not UTF-8")
			}
		} else if c == '\\' {
			e = b.get($j + 1) ?? 0
			if e == 'u' {
				hi = hex4(b, $j + 2)?
				if hi >= 0xD800 and hi <= 0xDBFF {
					lo = match (b.get($j + 6), b.get($j + 7)) {
						(Ok('\\'), Ok('u')) => hex4(b, $j + 8)?
						_ => return Err("an unpaired surrogate in a JSON string")
					}
					if lo < 0xDC00 or lo > 0xDFFF {
						return Err("an unpaired surrogate in a JSON string")
					}
					$out = $out.concat(utf8_of(0x10000 + ((hi - 0xD800) * 0x400) + (lo - 0xDC00)))
					$j = $j + 12
				} else if hi >= 0xDC00 and hi <= 0xDFFF {
					return Err("an unpaired surrogate in a JSON string")
				} else {
					$out = $out.concat(utf8_of(hi))
					$j = $j + 6
				}
			} else {
				one = match e {
					'"' => '"'
					'\\' => '\\'
					'/' => '/'
					'b' => 8
					'f' => 12
					'n' => 10
					'r' => 13
					't' => 9
					_ => return Err("the JSON escape at byte ${$j.to_str()}")
				}
				$out = $out.append(one)
				$j = $j + 2
			}
		} else {
			$out = $out.append(c)
			$j = $j + 1
		}
	}
	Err("JSON that ends inside a string")
}

hex4 : List(U8), U64 -> Try(U32, Str)
hex4 = |b, at| {
	var $n = 0
	for k in [0, 1, 2, 3] {
		d = hex_digit(b.get(at + k) ?? 0).map_err(|_| "the JSON escape at byte ${at.to_str()}")?
		$n = ($n * 16) + d.to_u32()
	}
	Ok($n)
}

hex_digit : U8 -> Try(U8, [NotHex])
hex_digit = |c|
	if c >= '0' and c <= '9' {
		Ok(c - '0')
	} else if c >= 'a' and c <= 'f' {
		Ok(c - 'a' + 10)
	} else if c >= 'A' and c <= 'F' {
		Ok(c - 'A' + 10)
	} else {
		Err(NotHex)
	}

## A code point as UTF-8.
utf8_of : U32 -> List(U8)
utf8_of = |cp|
	if cp < 0x80 {
		[cp.to_u8_wrap()]
	} else if cp < 0x800 {
		[(0xC0 + (cp // 0x40)).to_u8_wrap(), (0x80 + (cp % 0x40)).to_u8_wrap()]
	} else if cp < 0x10000 {
		[(0xE0 + (cp // 0x1000)).to_u8_wrap(), (0x80 + ((cp // 0x40) % 0x40)).to_u8_wrap(), (0x80 + (cp % 0x40)).to_u8_wrap()]
	} else {
		[(0xF0 + (cp // 0x40000)).to_u8_wrap(), (0x80 + ((cp // 0x1000) % 0x40)).to_u8_wrap(), (0x80 + ((cp // 0x40) % 0x40)).to_u8_wrap(), (0x80 + (cp % 0x40)).to_u8_wrap()]
	}

skip_ws : List(U8), U64 -> U64
skip_ws = |b, i| {
	var $j = i
	while $j < b.len() and is_ws(b.get($j) ?? 0) {
		$j = $j + 1
	}
	$j
}

is_ws : U8 -> Bool
is_ws = |c| c == ' ' or c == '\n' or c == '\r' or c == '\t'

## The name of the column of the value at the current prefix.
here : Str -> Str
here = |prefix| if (prefix == "") "value" else prefix.drop_suffix(".")

lookup : List({ name : Str, cell : Dialect.Cell }), Str -> Try(Dialect.Cell, [NotFound])
lookup = |cols, name| cols.find_first(|c| c.name == name).map_ok(|c| c.cell)

## The field names under `prefix`, in column order, each once.
heads : List({ name : Str, cell : Dialect.Cell }), Str -> List(Str)
heads = |cols, prefix| {
	var $out = []
	for c in cols {
		if c.name.starts_with(prefix) {
			rest = c.name.drop_prefix(prefix)
			head = match rest.split_first(".") {
				Ok(parts) => parts.before
				Err(_) => rest
			}
			if head != "__present" and !head.is_empty() and !$out.contains(head) {
				$out = $out.append(head)
			}
		}
	}
	$out
}

## The value at the current position: the next byte of a list being read, or
## the column the prefix names.
take : Decode.State -> Try({ name : Str, cell : Dialect.Cell, rest : Decode.State }, Decode.Problem)
take = |Decode.State.(s)| {
	name = here(s.prefix)
	if s.in_list {
		match s.items {
			[first, .. as others] => Ok({ name, cell: first, rest: Decode.State.({ ..s, items: others }) })
			[] => Err(Decode({ column: name, expected: "a byte", found: "the end of the bytes" }))
		}
	} else {
		match lookup(s.cols, name) {
			Ok(cell) => Ok({ name, cell, rest: Decode.State.(s) })
			Err(_) => Err(Decode({ column: name, expected: "a column", found: "no column of that name" }))
		}
	}
}

found_at : List({ name : Str, cell : Dialect.Cell }), Str -> Str
found_at = |cols, prefix| match lookup(cols, here(prefix)) {
	Ok(cell) => describe(cell)
	Err(_) => "no column"
}

int : Decode.State, Str, (I64 -> Try(n, [OutOfRange])) -> Try({ value : n, rest : Decode.State }, Decode.Problem)
int = |state, ty, narrow| {
	t = take(state)?
	match t.cell {
		Int(i) =>
			match narrow(i) {
				Ok(v) => Ok({ value: v, rest: t.rest })
				Err(_) => Err(wrong(t.name, "an integer in the range of ${ty}", t.cell))
			}
		other => Err(wrong(t.name, "an integer (${ty})", other))
	}
}

## 16 bytes, the most significant first, as a `U128`.
u128_of_bytes : List(U8) -> Try(U128, [NotU128])
u128_of_bytes = |bytes| {
	if bytes.len() != 16 {
		return Err(NotU128)
	}
	Ok(bytes.fold(0, |acc, b| acc.shl_wrap(8).bitwise_or(b.to_u128())))
}

wrong : Str, Str, Dialect.Cell -> Decode.Problem
wrong = |column, expected, cell| Decode({ column, expected, found: describe(cell) })

## A cell as words, for a message.
describe : Dialect.Cell -> Str
describe = |cell| match cell {
	Null => "NULL"
	Bool(b) => if (b) "TRUE" else "FALSE"
	Int(n) => "the integer ${n.to_str()}"
	Real(f) => "the real ${f.to_str()}"
	Text(t) => if (t.count_utf8_bytes() > 40) "a text of ${t.count_utf8_bytes().to_str()} bytes" else "the text ${Str.inspect(t)}"
	Bytes(b) => "${b.len().to_str()} bytes"
	Typed(x) => "the ${x.type_name} ${Str.inspect(x.text)}"
}

# ---------------------------------------------------------------------------
# The shape check of `Decode.shape` (03 R302).

## The top-level columns of a result type: a record's fields, a tuple's
## places, or `value` for one value; `required` unless a `?:` field.
top_fields : Code.Ty -> List({ name : Str, ty : Code.Ty, required : Bool })
top_fields = |ty| match ty {
	Record(fields) =>
		fields.map(
			|f| {
				required = match f.presence {
					Optional => Bool.False
					_ => Bool.True
				}
				{ name: f.name, ty: f.ty, required }
			},
		)
	Tuple(items) => items.map_with_index(|t, i| { name: i.to_str(), ty: t, required: Bool.True })
	_ => [{ name: "value", ty, required: Bool.True }]
}

## What a field reads, for the check: `Nested` (a record or tuple, read from
## columns under its name) and `Any` (a type of its own) are not checked.
Kind : [Int, Float, Exact, Truth, Words, Raw, Any, Nested]

field_kind : Code.Ty -> Kind
field_kind = |ty| match ty {
	I8 | I16 | I32 | I64 | U8 | U16 | U32 | U64 => Int
	F32 | F64 => Float
	Dec => Exact
	Bool => Truth
	Str => Words
	ListOf(U8) => Raw
	Record(_) | Tuple(_) => Nested
	Named(name, [inner, ..], _) if name == "Builtin.Try" => field_kind(inner)
	TagUnion(tags) if tags.all(|t| t.payloads.is_empty()) => Words
	_ => Any
}

kind_words : Kind -> Str
kind_words = |kind| match kind {
	Int => "an integer"
	Float => "a number"
	Exact => "a Dec"
	Truth => "a Bool"
	Words => "text"
	Raw => "bytes"
	Any | Nested => "a value"
}

## Whether a field of `kind` reads a column of the type `type_name`, as the
## drivers give its cells (an integer type as `Int`, a float as `Real`,
## `bool` as `Bool`, `bytea` as `Bytes`, every other type as text). The
## names are PostgreSQL's and the other engines', in any ASCII
## case, with a `(..)` part (`decimal(10,2)`, `varchar(50)`) or `unsigned`
## left out; a name it does not know passes.
fits : Kind, Str -> Bool
fits = |kind, type_name| {
	column = match type_base(type_name) {
		"int2" | "int4" | "int8" | "oid" => Int
		"tinyint" | "smallint" | "mediumint" | "int" | "integer" | "bigint" | "hugeint" | "utinyint" | "usmallint" | "uinteger" | "ubigint" => Int
		"float4" | "float8" | "float" | "real" | "double" => Float
		"bool" | "boolean" | "bit" => Truth
		"bytea" | "blob" | "varbinary" | "binary" | "longblob" => Raw
		"numeric" | "decimal" => Exact
		"text" | "varchar" | "bpchar" | "name" | "date" | "time" | "timestamp" | "timestamptz" | "uuid" | "json" | "jsonb" => Words
		"char" | "nvarchar" | "nchar" | "tinytext" | "mediumtext" | "longtext" | "string" | "datetime" | "datetime2" | "datetimeoffset" | "timestamp with time zone" | "uniqueidentifier" | "enum" => Words
		other if other.ends_with("[]") => Words
		_ => Any
	}
	match (kind, column) {
		(_, Any) | (Any, _) | (Nested, _) => Bool.True
		(Int, c) => c == Int
		(Float, c) => c == Int or c == Float
		(Exact, c) => c == Int or c == Exact or c == Words
		(Truth, c) => c == Truth or c == Int
		(Words, c) => c == Exact or c == Words
		(Raw, c) => c == Raw
	}
}

## A type name as `fits` matches it: ASCII lowercase, without a `(..)` part
## and without a trailing `unsigned`; a list type (`[]`) as it is.
type_base : Str -> Str
type_base = |type_name| {
	lower = type_name.with_ascii_lowercased().trim()
	if lower.ends_with("[]") {
		lower
	} else {
		bare = match lower.split_first("(") {
			Ok(x) =>
				match x.after.split_first(")") {
					Ok(y) => Str.concat(x.before.trim(), y.after)
					Err(_) => x.before
				}
			Err(_) => lower
		}
		bare.trim().drop_suffix(" unsigned").trim()
	}
}

shaped : List(Dialect.ColumnInfo), List(Dialect.Row), Code.Ty -> Try({}, Decode.Problem)
shaped = |columns, rows, ty| Decode.shape({ rows, affected: 0, tag: "SELECT", columns }, ty)

info : Str, Str -> Dialect.ColumnInfo
info = |name, type_name| { name, type_name }

idx : Code.Ty
idx = Record([{ name: "id", ty: I64, presence: Required }, { name: "name", ty: Str, presence: Required }, { name: "note", ty: Str, presence: Optional }])

# The columns fit; an optional field may have no column; an unknown type passes.
expect shaped([info("id", "int8"), info("name", "text")], [], idx) == Ok({})
expect shaped([info("id", "int4"), info("name", "citext")], [], idx) == Ok({})
# Two columns of one name, from the columns or from the first row.
expect shaped([info("id", "int8"), info("id", "int8"), info("name", "text")], [], idx) == Err(Decode({ column: "id", expected: "one column of this name", found: "2 columns" }))
expect Decode.shape({ rows: [[col("a", Int(1)), col("a", Int(2))]], affected: 0, tag: "" }, idx) == Err(Decode({ column: "a", expected: "one column of this name", found: "2 columns" }))
# A required field with no column, also with no rows.
expect shaped([info("id", "int8")], [], idx) == Err(Decode({ column: "name", expected: "a column", found: "no column of that name" }))
# Kinds that cannot meet: an integer from text, text from an integer.
expect shaped([info("id", "text"), info("name", "text")], [], idx) == Err(Decode({ column: "id", expected: "an integer", found: "a column of type text" }))
expect shaped([info("id", "int8"), info("name", "int4")], [], idx) == Err(Decode({ column: "name", expected: "text", found: "a column of type int4" }))
# What the row format reads passes: a Bool from an integer, a float from an
# integer, a Dec from numeric, a nullable field by its inner type.
expect fits(Truth, "int4") and fits(Float, "int8") and fits(Exact, "numeric") and !fits(Int, "numeric") and !fits(Truth, "text")
# The other engines' names (03 R421): DuckDB, MySQL, SQL Server, in any case,
# with a `(..)` part or `unsigned`. An integer field does not read any of the
# text, exact, float or bytes names; a text field does not read an integer.
expect ["tinyint", "smallint", "mediumint", "int", "integer", "bigint", "hugeint", "utinyint", "usmallint", "uinteger", "ubigint", "BIGINT", "int(11)", "bigint unsigned"].all(|n| fits(Int, n) and !fits(Words, n))
expect ["boolean", "bool", "bit", "BOOLEAN"].all(|n| fits(Truth, n) and !fits(Int, n) and !fits(Words, n))
expect ["float", "real", "double", "DOUBLE"].all(|n| fits(Float, n) and !fits(Int, n) and !fits(Words, n))
expect ["decimal", "numeric", "DECIMAL(38,18)", "decimal(10, 2)"].all(|n| fits(Exact, n) and fits(Words, n) and !fits(Int, n))
expect ["varchar", "char", "nvarchar", "nchar", "text", "tinytext", "mediumtext", "longtext", "string", "date", "time", "datetime", "datetime2", "datetimeoffset", "timestamp", "timestamp with time zone", "uuid", "uniqueidentifier", "json", "enum", "VARCHAR", "nvarchar(max)", "varchar(50)", "datetime2(6)", "time(6)", "TIMESTAMP WITH TIME ZONE", "enum('a','b')", "BIGINT[]"].all(|n| fits(Words, n) and !fits(Int, n) and !fits(Raw, n))
expect ["blob", "varbinary", "binary", "longblob", "bytea", "BLOB", "varbinary(max)"].all(|n| fits(Raw, n) and !fits(Words, n) and !fits(Int, n))
expect fits(Int, "geometry") and fits(Words, "INTERVAL")
expect shaped([info("id", "BIGINT"), info("name", "VARCHAR")], [], idx) == Ok({})
expect shaped([info("id", "nvarchar(max)"), info("name", "nvarchar(max)")], [], idx) == Err(Decode({ column: "id", expected: "an integer", found: "a column of type nvarchar(max)" }))
expect field_kind(Named("Builtin.Try", [I64, TagUnion([{ name: "Null", payloads: [] }])], I64)) == Int
# Without the driver's columns, only duplicates are checked.
expect Decode.shape({ rows: [], affected: 0, tag: "" }, idx) == Ok({})

# ---------------------------------------------------------------------------
# Tests: rows as a driver returns them, decoded into Roc types.

col : Str, Dialect.Cell -> { name : Str, cell : Dialect.Cell }
col = |name, cell| { name, cell }

Person : { id : I64, name : Str, team : Try(I64, [Null]) }

person : Dialect.Row -> Try(Person, Decode.Problem)
person = |r| Decode.row(r, Decode.nullable_columns(Record([{ name: "id", ty: I64, presence: Required }, { name: "name", ty: Str, presence: Required }, { name: "team", ty: Named("Builtin.Try", [I64, TagUnion([{ name: "Null", payloads: [] }])], I64), presence: Required }])))

# A record; a nullable column, present and absent.
expect person([col("id", Int(1)), col("name", Text("ann")), col("team", Int(7))]) == Ok({ id: 1, name: "ann", team: Ok(7) })
expect person([col("id", Int(1)), col("name", Text("ann")), col("team", Null)]) == Ok({ id: 1, name: "ann", team: Err(Null) })

# A required column that is NULL, the wrong type, out of range.
expect person([col("id", Null), col("name", Text("ann")), col("team", Null)]) == Err(Decode({ column: "id", expected: "a value", found: "NULL or no column" }))
expect person([col("id", Text("1")), col("name", Text("ann")), col("team", Null)]) == Err(Decode({ column: "id", expected: "an integer (I64)", found: "the text \"1\"" }))

expect {
	r : Try({ n : U8 }, Decode.Problem)
	r = Decode.row([col("n", Int(256))], [])
	r == Err(Decode({ column: "n", expected: "an integer in the range of U8", found: "the integer 256" }))
}

# A `U128` from each form a plugin's column type stores (27 R543).
u128_of : Dialect.Cell -> Try(U128, Decode.Problem)
u128_of = |cell| Decode.row([col("value", cell)], [])

expect u128_of(Int(7)) == Ok(7)
expect u128_of(Text("340282366920938463463374607431768211455")) == Ok(340282366920938463463374607431768211455)
expect u128_of(Typed({ type_name: "u128", text: "18446744073709551616" })) == Ok(18446744073709551616)
expect u128_of(Bytes([0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 2])) == Ok(18446744073709551618)
expect u128_of(Int(-1)) == Err(Decode({ column: "value", expected: "a U128 (an integer from 0, its digits, or 16 bytes big-endian)", found: "the integer -1" }))
expect u128_of(Text("-1")).is_err() and u128_of(Text("340282366920938463463374607431768211456")).is_err()
expect u128_of(Bytes([1, 2])) == Err(Decode({ column: "value", expected: "a U128 (an integer from 0, its digits, or 16 bytes big-endian)", found: "2 bytes" }))
expect u128_of(Real(1.0)).is_err()

# A value result (`value`), and a pair of a row and a left-joined row.
expect {
	r : Try(Str, Decode.Problem)
	r = Decode.row([col("value", Text("x"))], [])
	r == Ok("x")
}

expect {
	r : Try(({ a : I64 }, Try({ b : Str }, [Null])), Decode.Problem)
	r = Decode.row([col("0.a", Int(1)), col("1.__present", Null), col("1.b", Null)], [])
	r == Ok(({ a: 1 }, Err(Null)))
}

expect {
	r : Try(({ a : I64 }, Try({ b : Str }, [Null])), Decode.Problem)
	r = Decode.row([col("0.a", Int(1)), col("1.__present", Int(1)), col("1.b", Text("y"))], [])
	r == Ok(({ a: 1 }, Ok({ b: "y" })))
}

# A nested record; a Bool from SQLite's integers; a float from an integer; bytes.
expect {
	r : Try({ n : { x : I64, y : Bool }, f : F64, raw : List(U8) }, Decode.Problem)
	r = Decode.row([col("f", Int(2)), col("n.x", Int(3)), col("n.y", Int(1)), col("raw", Bytes([1, 255]))], [])
	r == Ok({ n: { x: 3, y: Bool.True }, f: 2.0, raw: [1, 255] })
}

# A tag union without payloads, stored as its name.
expect {
	r : Try({ k : [Red, Green] }, Decode.Problem)
	r = Decode.row([col("k", Text("Green"))], [])
	r == Ok({ k: Green })
}

expect {
	r : Try({ k : [Red, Green] }, Decode.Problem)
	r = Decode.row([col("k", Text("Blue"))], [])
	r.is_err()
}

# A nested list (03 R250): the JSON each engine writes, decoded. The column is
# marked by `nullable_columns`; a nullable element field is `Err(Null)`.
Post : { title : Str, comments : List({ id : I64, body : Str, note : Try(Str, [Null]), ok : Bool, f : F64 }) }

post : Dialect.Cell -> Try(Post, Decode.Problem)
post = |cell| {
	nullable = nullable_at(Record([{ name: "title", ty: Str, presence: Required }, { name: "comments", ty: ListOf(Record([{ name: "id", ty: I64, presence: Required }, { name: "body", ty: Str, presence: Required }, { name: "note", ty: Named("Builtin.Try", [Str, TagUnion([{ name: "Null", payloads: [] }])], Str), presence: Required }, { name: "ok", ty: Bool, presence: Required }, { name: "f", ty: F64, presence: Required }])), presence: Required }]), "")
	Decode.row([col("title", Text("a")), col("comments", cell)], nullable)
}

two : Post
two = { title: "a", comments: [{ id: 3, body: "it's \"q\" é ✓ \\ /", note: Err(Null), ok: Bool.True, f: 1.5 }, { id: 1, body: "tab\there\nnl", note: Ok("n"), ok: Bool.False, f: 1.0e20 }] }

expect nullable_at(Record([{ name: "c", ty: ListOf(Record([{ name: "n", ty: Named("Builtin.Try", [Str, TagUnion([{ name: "Null", payloads: [] }])], Str), presence: Required }])), presence: Required }]), "") == ["c[json]", "c[].n"]

# As PostgreSQL (`json_agg`), DuckDB, SQLite (booleans as 0 and 1), MySQL and
# SQL Server (`\/`, exponents) write it.
expect post(Text("[{\"body\" : \"it's \\\"q\\\" é ✓ \\\\ /\", \"id\" : 3, \"note\" : null, \"ok\" : true, \"f\" : 1.5}, {\"body\" : \"tab\\there\\nnl\", \"id\" : 1, \"note\" : \"n\", \"ok\" : false, \"f\" : 1e+20}]")) == Ok(two)
expect post(Text("[{\"body\":\"it's \\\"q\\\" é ✓ \\\\ /\",\"id\":3,\"note\":null,\"ok\":true,\"f\":1.5},{\"body\":\"tab\\there\\nnl\",\"id\":1,\"note\":\"n\",\"ok\":false,\"f\":100000000000000000000.0}]")) == Ok(two)
expect post(Text("[{\"body\":\"it's \\\"q\\\" é ✓ \\\\ /\",\"id\":3,\"note\":null,\"ok\":1,\"f\":1.5},{\"body\":\"tab\\there\\nnl\",\"id\":1,\"note\":\"n\",\"ok\":0,\"f\":1.0e+20}]")) == Ok(two)
expect post(Text("[{\"f\": 1.5, \"id\": 3, \"ok\": 1, \"body\": \"it's \\\"q\\\" é ✓ \\\\ /\", \"note\": null}, {\"f\": 1e20, \"id\": 1, \"ok\": 0, \"body\": \"tab\\there\\nnl\", \"note\": \"n\"}]")) == Ok(two)
expect post(Text("[{\"body\":\"it's \\\"q\\\" é ✓ \\\\ \\/\",\"id\":3,\"note\":null,\"ok\":true,\"f\":1.500000000000000e+000},{\"body\":\"tab\\there\\nnl\",\"id\":1,\"note\":\"n\",\"ok\":false,\"f\":1.000000000000000e+020}]")) == Ok(two)

# An empty list; `\u` escapes, a surrogate pair among them.
expect post(Text("[]")) == Ok({ title: "a", comments: [] })
expect post(Text(" [ { \"id\": 1, \"body\": \"\\u00e9\\ud83d\\udc26\\u0041\", \"note\": null, \"ok\": true, \"f\": 0 } ] ")) == Ok({ title: "a", comments: [{ id: 1, body: "é🐦A", note: Err(Null), ok: Bool.True, f: 0.0 }] })

# NULL (as any required column), broken JSON, a lone surrogate, an array in an element, a missing
# field: errors that name the column.
expect post(Null) == Err(Decode({ column: "comments", expected: "a value", found: "NULL or no column" }))
expect post(Text("[{\"id\": 1,")).is_err()
expect post(Text("[{\"id\": 1, \"body\": \"\\ud83d\", \"note\": null, \"ok\": true, \"f\": 0}]")) == Err(Decode({ column: "comments", expected: "a JSON array (a nested list)", found: "an unpaired surrogate in a JSON string" }))
expect post(Text("[{\"id\": [1]}]")) == Err(Decode({ column: "comments", expected: "a JSON array (a nested list)", found: "a JSON array inside an element of a nested list" }))
expect post(Text("[{\"id\": 1, \"note\": null, \"ok\": true, \"f\": 0}]")).is_err()

# A list of values (`map(|c| c.body)`), nullable ones; nested objects, as SQL
# Server nests the columns `a.b`; bytes next to a nested list.
expect {
	r : Try({ bodies : List(Try(Str, [Null])) }, Decode.Problem)
	r = Decode.row([col("bodies", Text("[{\"value\":\"x\"},{\"value\":null}]"))], ["bodies[json]", "bodies[]"])
	r == Ok({ bodies: [Ok("x"), Err(Null)] })
}

expect {
	r : Try({ xs : List({ a : { b : I64 }, c : Str }), raw : List(U8) }, Decode.Problem)
	r = Decode.row([col("raw", Bytes([7])), col("xs", Text("[{\"a\":{\"b\":2},\"c\":\"y\"},{\"a.b\":3,\"c\":\"z\"}]"))], ["xs[json]"])
	r == Ok({ xs: [{ a: { b: 2 }, c: "y" }, { a: { b: 3 }, c: "z" }], raw: [7] })
}

# A list column (an array), as a driver gives it (03 R300): the text of a JSON
# array, read by the nested-list path. A NULL element of a list that has no
# nullable elements, and an array that stayed the server's text, are errors.
expect {
	r : Try({ xs : List(I64), ss : List(Str), bs : List(Bool), fs : List(F64), none : List(I64) }, Decode.Problem)
	r = Decode.row([col("xs", Text("[1,-3]")), col("ss", Text("[\"a\",\"b c\"]")), col("bs", Text("[true,false]")), col("fs", Text("[1.5,2,1e+20]")), col("none", Text("[]"))], ["xs[json]", "ss[json]", "bs[json]", "fs[json]", "none[json]"])
	r == Ok({ xs: [1, -3], ss: ["a", "b c"], bs: [Bool.True, Bool.False], fs: [1.5, 2.0, 1.0e20], none: [] })
}

expect {
	r : Try({ xs : List(I64) }, Decode.Problem)
	r = Decode.row([col("xs", Text("[1,null]"))], ["xs[json]"])
	# The element's own column, not the list's (22 F-14h.8, Later).
	r == Err(Decode({ column: "value", expected: "an integer (I64)", found: "NULL" }))
}

# A nullable list column: NULL, or the list.
expect {
	r : Try(List({ m : Try(List(Str), [Null]) }), Decode.Problem)
	r = [[col("m", Text("[\"a\"]"))], [col("m", Null)]].map_try(|row| Decode.row(row, nullable_at(Record([{ name: "m", ty: Named("Builtin.Try", [ListOf(Str), TagUnion([{ name: "Null", payloads: [] }])], ListOf(Str)), presence: Required }]), "")))
	r == Ok([{ m: Ok(["a"]) }, { m: Err(Null) }])
}

expect {
	r : Try({ xs : List(I64) }, Decode.Problem)
	r = Decode.row([col("xs", Text("{{1,2},{3,4}}"))], ["xs[json]"])
	r == Err(Decode({ column: "xs", expected: "a JSON array (a nested list)", found: "text that is not a JSON array" }))
}
