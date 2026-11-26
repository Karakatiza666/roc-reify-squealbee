## The row format (05 §4.4, §4.6, §8.4): a result row, as a driver returns it,
## read into the Roc type of a statement's result through the compiler-derived
## `parser_for` of that type.
##
## A result's columns are named by their path in the result type (`name`,
## `0.name`, `author.id`, `value` for a result that is one value), as
## `Translate.outputs` names them, and an outer-joined row adds a `__present`
## column (05 §4.4). The format walks the type the way the derived parser asks:
## a record reads the columns under its prefix, a tuple item `<i>.`, a value its
## one column. So a join's nested pairs, a left-joined `Try(row, [Null])` and a
## nullable `Try(a, [Null])` field all decode from the flat row.
##
## SQL `NULL` is three things here. In a `Try(a, [Null])` it is `Err(Null)`; in a
## `?:` field it is an absent field; anywhere else it is a `Decode` error naming
## the column. Which columns are of the first kind is read from the result type
## while the compiler runs (`nullable_columns`), so the format knows it per row.
##
## Only lossless conversions are made (05 §8.4): an integer for an integer type
## in its range, a real or an integer for a float, `TRUE`/`FALSE` or the integers
## 0 and 1 for a `Bool`, text for `Str`, bytes for `List(U8)`. Anything else is a
## `Decode` error that names the column, the type expected and the value found.
##
## This is run-time code: no `==` on an AST value, no function arguments in a
## recursive walk (08 §7). Internal: `Sql` builds the decoder of each statement.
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
	## - `items`: the bytes of a `List(U8)` being read, one cell each.
	State :: {
		cols : List({ name : Str, cell : Dialect.Cell }),
		nullable : List(Str),
		prefix : Str,
		frames : List({ prefix : Str, heads : List(Str) }),
		items : List(Dialect.Cell),
		in_list : Bool,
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

		parse_u128 : Decode.Format, Decode.State -> Try({ value : U128, rest : Decode.State }, Decode.Problem)
		parse_u128 = |_, state| int(state, "U128", |n| n.to_u128_try())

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
		## are not Dec values, so they are decode errors (05 §8.2).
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

		## A list is a `List(U8)` read from bytes. (A PostgreSQL array, a list of
		## another type, arrives with the PostgreSQL driver of Phase 10.)
		parse_list_start : Decode.Format, Decode.State -> Try([Counted({ len : U64, rest : Decode.State }), Uncounted(Decode.State)], Decode.Problem)
		parse_list_start = |_, state| {
			t = take(state)?
			Decode.State.(s) = t.rest
			match t.cell {
				Bytes(bs) => Ok(Uncounted(Decode.State.({ ..s, items: bs.map(|b| Int(b.to_i64())), in_list: Bool.True })))
				other => Err(wrong(t.name, "bytes", other))
			}
		}

		parse_list_next : Decode.Format, Decode.State -> Try([Item(Decode.State), Done(Decode.State)], Decode.Problem)
		parse_list_next = |_, Decode.State.(s)| match s.items {
			[] => Ok(Done(Decode.State.({ ..s, in_list: Bool.False })))
			_ => Ok(Item(Decode.State.(s)))
		}

		parse_list_after_item : Decode.Format, Decode.State -> Try([Continue(Decode.State), Done(Decode.State)], Decode.Problem)
		parse_list_after_item = |_, state| Ok(Continue(state))

		## A tag union without payloads, stored as the tag's name (05 §8.3).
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
		parse(Decode.State.({ cols, nullable, prefix: "", frames: [], items: [], in_list: Bool.False })).map_ok(|r| r.value)
	}

	## Every row of a reply.
	rows : Dialect.Reply, List(Str) -> Try(List(output), Decode.Problem) where [output.Decode.Readable]
	rows = |reply, nullable| {
		Out : output
		parse = Out.parser_for(Decode.Format.Row)
		reply.rows.map_try(|cols| parse(Decode.State.({ cols, nullable, prefix: "", frames: [], items: [], in_list: Bool.False })).map_ok(|r| r.value))
	}

	## The columns of a result of type `ty` whose `NULL` is a value of a
	## `Try(a, [Null])`, not an absent `?:` field. Read while the compiler runs.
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
			_ => [if (prefix == "") "value" else prefix.drop_suffix(".")]
		}
	Named(_, _, backing) => nullable_at(backing, prefix)
	_ => []
}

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
