## Inputs to parameters (binding): the value of each placeholder of a
## step, taken from its slot plan, converted to a `Dialect.Param`.
##
## A plan entry says where a value comes from: `Input(k)`, the `k`th captured
## input of the bound chain (`Code.Value`, in slot order); `Pre(k)`, an input
## that sequencing (`then`, `all`) fixed earlier; `Extra(name)`, a value that a
## plugin's transform asked for and the connection holds. Its SQL type
## says what the value must become.
##
## A `Code.Value` follows the Roc type of the captured value: an integer is an
## `Int` (`I128`), a nominal value a `Wrap` of its backing, a `Try(a, [Null])`
## a `Tag` (`Ok` with the value, or `Err`, which binds SQL `NULL`).
##
## This is run-time code: matches only, no function arguments in a walk.
## Internal: `Sql`'s runner calls it.
import Ast
import Dialect

Bind :: {}.{

	## The parameters of one step: its plan's values in order, or the first
	## slot (counted from 0) that cannot be bound, with the reason.
	plan : List({ from : [Input(U64), Pre(U64), Extra(Str)], ty : Ast.SqlType }), { inputs : List(Code.Value), pre : List(Code.Value), extras : List({ name : Str, value : Dialect.Param }), lists : [JsonArray, ArrayLiteral] } -> Try(List(Dialect.Param), { slot : U64, message : Str })
	plan = |slots, from| {
		var $out = []
		var $k = 0
		for s in slots {
			value = match s.from {
				Input(i) =>
					match from.inputs.get(i) {
						Ok(v) => Bind.param(v, s.ty, from.lists)
						Err(_) => Err("the statement has no captured input ${i.to_str()}")
					}
				Pre(i) =>
					match from.pre.get(i) {
						Ok(v) => Bind.param(v, s.ty, from.lists)
						Err(_) => Err("the sequence has no input ${i.to_str()}")
					}
				Extra(name) =>
					match from.extras.find_first(|x| x.name == name) {
						Ok(x) => Ok(x.value)
						Err(_) => Err("the value `${name}` that a transform asked for was not supplied; add it to the connection with `with_extra`")
					}
			}
			match value {
				Ok(p) => {
					$out = $out.append(p)
				}
				Err(message) => return Err({ slot: $k, message })
			}
			$k = $k + 1
		}
		Ok($out)
	}

	## One value as a parameter of SQL type `ty`.
	param : Code.Value, Ast.SqlType, [JsonArray, ArrayLiteral] -> Try(Dialect.Param, Str)
	param = |value, ty, lists| match value {
		# A nullable value (`Try(a, [Null])`): `Err` is SQL NULL.
		Tag("Ok", [inner]) => Bind.param(inner, ty, lists)
		Tag("Err", _) => Ok(Null)
		Wrap(inner) => Bind.param(inner, ty, lists)
		# An integer in a slot of a plugin's 128-bit type (27 R543): 16 bytes,
		# big-endian, in a binary slot (they sort as the numbers do), else its
		# digits, which the placeholder's cast reads (`$1::u128`).
		Int(n) =>
			match ty {
				_ if takes_bytes(ty) and n >= 0 => Ok(Bytes(put_bits([], n.to_u128_wrap(), 16)))
				_ if takes_bytes(ty) => Err("the value ${n.to_str()} is negative, and a 128-bit unsigned column holds only 0 or more")
				_ if n >= -9223372036854775808 and n <= 9223372036854775807 => Ok(Int(n.to_i64_wrap()))
				Named(_) | Numeric(_) => Ok(Text(n.to_str()))
				_ => Err("the value ${n.to_str()} does not fit a signed 64-bit integer, the largest the engines store")
			}
		U128(n) =>
			match ty {
				_ if takes_bytes(ty) => Ok(Bytes(put_bits([], n, 16)))
				SmallInt | Integer | BigInt => Err("the value ${n.to_str()} does not fit a signed 64-bit integer, the largest the engines store")
				_ => Ok(Text(n.to_str()))
			}
		Frac(f) =>
			if f.is_nan() or f.is_infinite() {
				Err("the float ${f.to_str()} has no SQL value (SQLite stores NaN as NULL)")
			} else {
				Ok(Real(f))
			}
		Dec(d) => Ok(Text(d.to_str()))
		Bool(b) => Ok(Bool(b))
		# Only a `Sql.Numeric` binds as text in a slot of an exact decimal type
		# with a precision: the form `Spec.numeric_any` gave it (03 R407).
		Str(s) =>
			match ty {
				Numeric(n) if n.precision > 0 => fitted(s, n).map_ok(|_| Text(s))
				_ => Ok(Text(s))
			}
		List(items) =>
			match ty {
				Bytes => items.map_try(byte).map_ok(|bs| Bytes(bs))
				ArrayOf(item_ty) =>
					match items_fitted(items, item_ty) {
						Err(why) => Err(why)
						Ok(_) =>
							match lists {
								JsonArray => items.map_try(json_item).map_ok(|xs| Text("[${Str.join_with(xs, ",")}]"))
								ArrayLiteral => items.map_try(array_item).map_ok(|xs| Text("{${Str.join_with(xs, ",")}}"))
							}
					}
				_ => Err("a list is bound only as bytes or as a list parameter")
			}
		Absent => Ok(Null)
		# A tag of a union without payloads is stored as its name (05 §8.3).
		Tag(name, []) =>
			match ty {
				Text => Ok(Text(name))
				_ => Err("this value has no SQL parameter form")
			}
		# A value whose type holds a column type of this package, which the
		# compiler encoded in `Bind.Format` (`Code.Binds`).
		Encoded(bytes) =>
			match Bind.decoded(bytes, []) {
				Ok(v) => Bind.param(v, ty, lists)
				Err(why) => Err(why)
			}
		Record(_) | Tuple(_) | Tag(_, _) => Err("this value has no SQL parameter form")
	}

	## The format a captured value is bound in at a `Code.Binds` place, where
	## its type holds an opaque type: this package's column types (`Sql.Date`,
	## `Sql.Time`, `Sql.Timestamp`, `Sql.Uuid`, `Sql.JsonOf`), or a record or
	## list of them, such as a row of an insert. The compiler runs the value's
	## own `encoder_for` while the program runs and hands the bytes to the
	## statement (`Code.Value` `Encoded`), and `decoded` reads them back when
	## the statement is bound. A column type writes its text form, the form
	## its column stores on SQLite and reads on PostgreSQL (`$1::DATE`).
	##
	## Each value is a kind byte and its contents: `1` a text (its byte count
	## in 8 bytes, big-endian, then its bytes), `2` a `Bool` (one byte), `3` an
	## integer (16 bytes, two's complement), `4` a `U128` (16 bytes), `5` a
	## float (its `F64` bits in 8 bytes), `6` a `Dec` (its attos in 16 bytes),
	## `7` a record (each field a `1`, its name as a text, its value; then a
	## `0`), `8` a list and `10` a tuple (their items, then a `0`), `9` a tag
	## (its name as a text, its payloads, then a `0`), `11` a value that has
	## no parameter (a text that says why), and `12` the `Err(Null)` of a
	## `Try(a, [Null])` (whose `Ok(a)` is the `a`).
	Format := [Default].{
		default : () -> Bind.Format
		default = || Default

		rename_field : Bind.Format, Str -> Str
		rename_field = |_, name| name

		encode_str : Str, List(U8) -> Try(List(U8), [])
		encode_str = |s, out| Ok(put_text(out.append(1), s))

		## `Err(Null)` of a `Try(a, [Null])`; its `Ok(a)` is the `a`.
		encode_null : List(U8) -> Try(List(U8), [])
		encode_null = |out| Ok(out.append(12))

		encode_bool : Bool, List(U8) -> Try(List(U8), [])
		encode_bool = |b, out| Ok(out.concat([2, if (b) 1 else 0]))

		encode_i8 : I8, List(U8) -> Try(List(U8), [])
		encode_i8 = |n, out| Ok(put_int(out, n.to_i128()))

		encode_i16 : I16, List(U8) -> Try(List(U8), [])
		encode_i16 = |n, out| Ok(put_int(out, n.to_i128()))

		encode_i32 : I32, List(U8) -> Try(List(U8), [])
		encode_i32 = |n, out| Ok(put_int(out, n.to_i128()))

		encode_i64 : I64, List(U8) -> Try(List(U8), [])
		encode_i64 = |n, out| Ok(put_int(out, n.to_i128()))

		encode_i128 : I128, List(U8) -> Try(List(U8), [])
		encode_i128 = |n, out| Ok(put_int(out, n))

		encode_u8 : U8, List(U8) -> Try(List(U8), [])
		encode_u8 = |n, out| Ok(put_int(out, n.to_i128()))

		encode_u16 : U16, List(U8) -> Try(List(U8), [])
		encode_u16 = |n, out| Ok(put_int(out, n.to_i128()))

		encode_u32 : U32, List(U8) -> Try(List(U8), [])
		encode_u32 = |n, out| Ok(put_int(out, n.to_i128()))

		encode_u64 : U64, List(U8) -> Try(List(U8), [])
		encode_u64 = |n, out| Ok(put_int(out, n.to_i128()))

		encode_u128 : U128, List(U8) -> Try(List(U8), [])
		encode_u128 = |n, out| Ok(put_bits(out.append(4), n, 16))

		encode_f32 : F32, List(U8) -> Try(List(U8), [])
		encode_f32 = |f, out| Ok(put_bits(out.append(5), f.to_f64().to_bits().to_u128(), 8))

		encode_f64 : F64, List(U8) -> Try(List(U8), [])
		encode_f64 = |f, out| Ok(put_bits(out.append(5), f.to_bits().to_u128(), 8))

		encode_dec : Dec, List(U8) -> Try(List(U8), [])
		encode_dec = |d, out| Ok(put_bits(out.append(6), d.to_attos().to_u128_wrap(), 16))

		## Each field present is a `1`, its name, then its value. A `?:` field
		## the record leaves out writes nothing.
		encode_record : List(U8), U64, (List(U8), (List(U8), Str, (List(U8) -> Try(List(U8), [])) -> Try(List(U8), [])) -> Try(List(U8), [])) -> Try(List(U8), [])
		encode_record = |out, _, write_fields| Ok(write_fields(out.append(7), |acc, name, write_value| write_value(put_text(acc.append(1), name)))?.append(0))

		encode_list : List(U8), U64, (List(U8), (List(U8), (List(U8) -> Try(List(U8), [])) -> Try(List(U8), [])) -> Try(List(U8), [])) -> Try(List(U8), [])
		encode_list = |out, _, write_items| Ok(write_items(out.append(8), |acc, write_item| write_item(acc))?.append(0))

		encode_tuple : List(U8), U64, (List(U8), (List(U8), (List(U8) -> Try(List(U8), [])) -> Try(List(U8), [])) -> Try(List(U8), [])) -> Try(List(U8), [])
		encode_tuple = |out, _, write_items| Ok(write_items(out.append(10), |acc, write_item| write_item(acc))?.append(0))

		encode_tag : List(U8), Str, U64, (List(U8), (List(U8), (List(U8) -> Try(List(U8), [])) -> Try(List(U8), [])) -> Try(List(U8), [])) -> Try(List(U8), [])
		encode_tag = |out, tag, _, write_payloads| Ok(write_payloads(put_text(out.append(9), tag), |acc, write_item| write_item(acc))?.append(0))

		## A value that has no parameter, with the reason; binding it is a
		## `Bind` error that names the reason.
		encode_refused : Str, List(U8) -> List(U8)
		encode_refused = |why, out| put_text(out.append(11), why)
	}

	## The value of the bytes `Format` wrote: a text is `Str`, every integer
	## but a `U128` is `Int`, a list `List`, a tag `Tag`. A record is `Record`
	## with one value per name of `names`, in that order, `Absent` for a name
	## the record does not hold (the field order of the record's `Code.Ty`,
	## as the `Code.Value` of a record has it). With no names, the fields in
	## the order they were written.
	decoded : List(U8), List(Str) -> Try(Code.Value, Str)
	decoded = |bytes, names| match read_value(bytes, 0, names) {
		Ok((v, next)) if next == bytes.len() => Ok(v)
		Ok(_) => Err(bad_bytes)
		Err(why) => Err(why)
	}

	## A run-time `LIMIT` or `OFFSET`. Both engines fail on a value above the
	## `I64` maximum, so it is refused here with a message naming the value.
	limit : U64 -> Try(Dialect.Param, Str)
	limit = |n| match n.to_i64_try() {
		Ok(i) => Ok(Int(i))
		Err(_) => Err("the limit ${n.to_str()} is above the largest the engines accept, ${I64.highest.to_str()}")
	}
}

## Whether a slot of the SQL type `ty` takes bytes: `Bytes`, or a plugin's
## binary type by its name (`BINARY(16)`, `VARBINARY(16)`, `BLOB`, `BYTEA`).
takes_bytes : Ast.SqlType -> Bool
takes_bytes = |ty| match ty {
	Bytes => Bool.True
	Named(name) => {
		lower = name.with_ascii_lowercased()
		lower.starts_with("binary") or lower.starts_with("varbinary") or lower == "blob" or lower == "bytea"
	}
	_ => Bool.False
}

bad_bytes : Str
bad_bytes = "a captured value whose bytes `Bind.Format` did not write"

put_text : List(U8), Str -> List(U8)
put_text = |out, text| {
	bytes = text.to_utf8()
	put_bits(out, bytes.len().to_u128(), 8).concat(bytes)
}

put_int : List(U8), I128 -> List(U8)
put_int = |out, n| put_bits(out.append(3), n.to_u128_wrap(), 16)

## The low `width` bytes of `bits`, the most significant first.
put_bits : List(U8), U128, U64 -> List(U8)
put_bits = |out, bits, width| {
	var $out = out
	var $k = width
	while $k > 0 {
		$k = $k - 1
		$out = $out.append(bits.shr_zf_wrap(($k * 8).to_u8_wrap()).to_u8_wrap())
	}
	$out
}

## The `width` bytes at `at`, big-endian.
read_bits : List(U8), U64, U64 -> Try(U128, Str)
read_bits = |bytes, at, width| {
	part = bytes.sublist({ start: at, len: width })
	if part.len() == width {
		var $bits = 0
		for b in part {
			$bits = $bits.shl_wrap(8).bitwise_or(b.to_u128())
		}
		Ok($bits)
	} else {
		Err(bad_bytes)
	}
}

read_text : List(U8), U64 -> Try((Str, U64), Str)
read_text = |bytes, at| {
	count = read_bits(bytes, at, 8)?.to_u64_wrap()
	part = bytes.sublist({ start: at + 8, len: count })
	if part.len() != count {
		return Err(bad_bytes)
	}
	match Str.from_utf8(part) {
		Ok(text) => Ok((text, at + 8 + count))
		Err(_) => Err(bad_bytes)
	}
}

## The value that starts at `at`, and where the next one starts.
read_value : List(U8), U64, List(Str) -> Try((Code.Value, U64), Str)
read_value = |bytes, at, names| match bytes.get(at) {
	Ok(1) => {
		(text, next) = read_text(bytes, at + 1)?
		Ok((Str(text), next))
	}
	Ok(2) =>
		match bytes.get(at + 1) {
			Ok(b) => Ok((Bool(b == 1), at + 2))
			Err(_) => Err(bad_bytes)
		}
	Ok(3) => Ok((Int(read_bits(bytes, at + 1, 16)?.to_i128_wrap()), at + 17))
	Ok(4) => Ok((U128(read_bits(bytes, at + 1, 16)?), at + 17))
	Ok(5) => Ok((Frac(F64.from_bits(read_bits(bytes, at + 1, 8)?.to_u64_wrap())), at + 9))
	Ok(6) => Ok((Dec(Dec.from_attos(read_bits(bytes, at + 1, 16)?.to_i128_wrap())), at + 17))
	Ok(7) => {
		var $fields = []
		var $at = at + 1
		while bytes.get($at) == Ok(1) {
			(name, start) = read_text(bytes, $at + 1)?
			(v, next) = read_value(bytes, start, [])?
			$fields = $fields.append({ name, v })
			$at = next
		}
		if bytes.get($at) != Ok(0) {
			return Err(bad_bytes)
		}
		fields = $fields
		values = if names.is_empty() {
			fields.map(|f| f.v)
		} else {
			names.map(
				|n| match fields.find_first(|f| f.name == n) {
					Ok(f) => f.v
					Err(_) => Absent
				},
			)
		}
		Ok((Record(values), $at + 1))
	}
	Ok(8) => {
		(items, next) = read_items(bytes, at + 1, names)?
		Ok((List(items), next))
	}
	Ok(10) => {
		(items, next) = read_items(bytes, at + 1, [])?
		Ok((Tuple(items), next))
	}
	Ok(9) => {
		(tag, start) = read_text(bytes, at + 1)?
		(items, next) = read_items(bytes, start, [])?
		Ok((Tag(tag, items), next))
	}
	Ok(11) => {
		(why, _) = read_text(bytes, at + 1)?
		Err(why)
	}
	Ok(12) => Ok((Tag("Err", [Tag("Null", [])]), at + 1))
	_ => Err(bad_bytes)
}

## The items from `at` up to a `0`, and where the next value starts. The
## items of a list of records (`insert_many`) are records of `names`.
read_items : List(U8), U64, List(Str) -> Try((List(Code.Value), U64), Str)
read_items = |bytes, at, names| {
	var $items = []
	var $at = at
	while bytes.get($at) != Ok(0) {
		(v, next) = read_value(bytes, $at, names)?
		$items = $items.append(v)
		$at = next
	}
	Ok(($items, $at + 1))
}

## `Ok` when the decimal text `s` (`[-]digits[.digits]`, as `Sql.Numeric`
## writes it) is exactly a value of `DECIMAL(precision, scale)`: no more
## places than `scale` (trailing zeros do not count) and no more integer
## digits than `precision - scale` (leading zeros do not count). A value that
## does not fit is refused, never rounded.
fitted : Str, { precision : U16, scale : U16 } -> Try({}, Str)
fitted = |s, n| {
	(whole, part) = match s.drop_prefix("-").drop_prefix("+").split_first(".") {
		Ok(x) => (x.before, x.after)
		Err(_) => (s.drop_prefix("-").drop_prefix("+"), "")
	}
	var $int_digits = 0
	var $leading = Bool.True
	for c in whole.to_utf8() {
		if !$leading or c != '0' {
			$leading = Bool.False
			$int_digits = $int_digits + 1
		}
	}
	var $places = 0
	var $k = 0
	for c in part.to_utf8() {
		$k = $k + 1
		if c != '0' {
			$places = $k
		}
	}
	if $places > n.scale.to_u64() or $int_digits + n.scale.to_u64() > n.precision.to_u64() {
		Err("the value ${s} does not fit DECIMAL(${n.precision.to_str()}, ${n.scale.to_str()}), the form of a captured Sql.Numeric on this dialect; it is not rounded")
	} else {
		Ok({})
	}
}

## `Ok` unless the list's items are `Sql.Numeric` texts in an array of
## `DECIMAL(precision, scale)` and one does not fit it: then why.
items_fitted : List(Code.Value), Ast.SqlType -> Try({}, Str)
items_fitted = |items, item_ty| match item_ty {
	Numeric(n) if n.precision > 0 => {
		for item in items {
			match item {
				Str(s) | Wrap(Str(s)) =>
					match fitted(s, n) {
						Err(why) => return Err(why)
						Ok(_) => {}
					}
				_ => {}
			}
		}
		Ok({})
	}
	_ => Ok({})
}

byte : Code.Value -> Try(U8, Str)
byte = |v| match v {
	Int(n) if n >= 0 and n <= 255 => Ok(n.to_u8_wrap())
	_ => Err("a byte list holds a value that is not a byte")
}

## An item of a list bound as a JSON array: an integer, a float, a boolean,
## or a string (a `Dec` as its text).
json_item : Code.Value -> Try(Str, Str)
json_item = |v| match v {
	Int(n) => Ok(n.to_str())
	Str(s) => Ok(json_string(s))
	Frac(f) => float_item(f)
	Bool(b) => Ok(if (b) "true" else "false")
	Dec(d) => Ok(json_string(d.to_str()))
	Wrap(inner) => json_item(inner)
	_ => Err("a list parameter holds integers, floats, booleans or strings")
}

## An item of a PostgreSQL array literal: an integer, a float, `t` or `f`, or
## a double-quoted string (a `Dec` as its text).
array_item : Code.Value -> Try(Str, Str)
array_item = |v| match v {
	Int(n) => Ok(n.to_str())
	Str(s) => Ok("\"${s.replace_each("\\", "\\\\").replace_each("\"", "\\\"")}\"")
	Frac(f) => float_item(f)
	Bool(b) => Ok(if (b) "t" else "f")
	Dec(d) => Ok(d.to_str())
	Wrap(inner) => array_item(inner)
	_ => Err("a list parameter holds integers, floats, booleans or strings")
}

## A float item of a list parameter; NaN and the infinities have no SQL value.
float_item : F64 -> Try(Str, Str)
float_item = |f| if (f.is_nan() or f.is_infinite()) Err("the float ${f.to_str()} has no SQL value") else Ok(f.to_str())

## A JSON string: quotes, backslashes and control characters escaped.
json_string : Str -> Str
json_string = |s| {
	var $out = []
	for b in s.to_utf8() {
		$out = match b {
			34 => $out.concat([92, 34])
			92 => $out.concat([92, 92])
			10 => $out.concat([92, 110])
			13 => $out.concat([92, 114])
			9 => $out.concat([92, 116])
			_ if b < 32 => $out.concat("\\u00".to_utf8()).concat(hex2(b))
			_ => $out.append(b)
		}
	}
	"\"${Str.from_utf8($out) ?? ""}\""
}

hex2 : U8 -> List(U8)
hex2 = |b| {
	digits = "0123456789abcdef".to_utf8()
	[digits.get((b // 16).to_u64()) ?? 48, digits.get((b % 16).to_u64()) ?? 48]
}

expect Bind.limit(10) == Ok(Int(10))
expect Bind.limit(9223372036854775807) == Ok(Int(9223372036854775807))
expect Bind.limit(9223372036854775808) == Err("the limit 9223372036854775808 is above the largest the engines accept, 9223372036854775807")

# Scalars, a nullable value either way, a nominal value, bytes.
expect Bind.param(Int(5), BigInt, JsonArray) == Ok(Int(5))
expect Bind.param(Int(9223372036854775808), BigInt, JsonArray) == Err("the value 9223372036854775808 does not fit a signed 64-bit integer, the largest the engines store")
expect Bind.param(Tag("Ok", [Str("x")]), Text, JsonArray) == Ok(Text("x"))
expect Bind.param(Tag("Err", [Tag("Null", [])]), Text, JsonArray) == Ok(Null)
expect Bind.param(Wrap(Int(3)), BigInt, JsonArray) == Ok(Int(3))
expect Bind.param(List([Int(1), Int(255)]), Bytes, JsonArray) == Ok(Bytes([1, 255]))
expect Bind.param(Frac(1.5), Double, JsonArray) == Ok(Real(1.5))
expect Bind.param(Tag("Admin", []), Text, JsonArray) == Ok(Text("Admin"))

# A 128-bit value in a slot of a plugin's type (27 R543): 16 bytes big-endian
# in a bytes slot, its digits in a typed or exact slot, refused in an integer slot.
u128_max : U128
u128_max = 340282366920938463463374607431768211455

expect Bind.param(U128(u128_max), Named("u128"), JsonArray) == Ok(Text("340282366920938463463374607431768211455"))
expect Bind.param(U128(0), Numeric({ precision: 39, scale: 0 }), JsonArray) == Ok(Text("0"))
expect Bind.param(U128(258), Bytes, JsonArray) == Ok(Bytes([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 2]))
expect Bind.param(U128(u128_max), Bytes, JsonArray) == Ok(Bytes(List.repeat(255, 16)))
expect Bind.param(U128(5), BigInt, JsonArray) == Err("the value 5 does not fit a signed 64-bit integer, the largest the engines store")
expect Bind.param(Int(5), Bytes, JsonArray) == Ok(Bytes([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 5]))
expect Bind.param(Int(-1), Bytes, JsonArray) == Err("the value -1 is negative, and a 128-bit unsigned column holds only 0 or more")
expect Bind.param(Int(18446744073709551615), Named("UHUGEINT"), JsonArray) == Ok(Text("18446744073709551615"))
expect Bind.param(Int(5), Named("u128"), JsonArray) == Ok(Int(5))
expect Bind.param(Tag("Ok", [U128(7)]), Named("u128"), JsonArray) == Ok(Text("7"))
expect Bind.param(U128(1), Named("BINARY(16)"), JsonArray) == Ok(Bytes([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]))
expect Bind.param(Int(1), Named("blob"), JsonArray) == Ok(Bytes([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]))

# A list parameter: a JSON array on SQLite, an array literal on PostgreSQL.
expect Bind.param(List([Int(1), Int(2)]), ArrayOf(BigInt), JsonArray) == Ok(Text("[1,2]"))
expect Bind.param(List([Str("a\"b"), Str("c")]), ArrayOf(Text), JsonArray) == Ok(Text("[\"a\\\"b\",\"c\"]"))
expect Bind.param(List([Str("a\"b"), Str("c")]), ArrayOf(Text), ArrayLiteral) == Ok(Text("{\"a\\\"b\",\"c\"}"))
# A list column's value (03 R361): booleans, floats and decimals too; NaN refused.
expect Bind.param(List([Bool(Bool.True), Bool(Bool.False)]), ArrayOf(Boolean), ArrayLiteral) == Ok(Text("{t,f}"))
expect Bind.param(List([Bool(Bool.True)]), ArrayOf(Boolean), JsonArray) == Ok(Text("[true]"))
expect Bind.param(List([Frac(1.5), Frac(-0.25)]), ArrayOf(Double), ArrayLiteral) == Ok(Text("{1.5,-0.25}"))
expect Bind.param(List([Frac(F64.nan)]), ArrayOf(Double), ArrayLiteral).is_err()
expect Bind.param(List([Dec(1.5)]), ArrayOf(Numeric({ precision: 39, scale: 18 })), JsonArray) == Ok(Text("[\"1.5\"]"))
expect Bind.param(List([Wrap(Str("2024-02-29"))]), ArrayOf(Date), ArrayLiteral) == Ok(Text("{\"2024-02-29\"}"))

# A `Sql.Numeric` (its text) in a slot of `Spec.numeric_any`'s form (03 R407):
# a value that fits binds as it is, trailing and leading zeros do not count;
# more places or more integer digits are refused, never rounded. Precision 0
# (PostgreSQL's `NUMERIC`) checks nothing.
expect Bind.param(Str("-12345678901234567890.123456789012345678"), Numeric({ precision: 38, scale: 18 }), JsonArray) == Ok(Text("-12345678901234567890.123456789012345678"))
expect Bind.param(Str("0001.50000000000000000000"), Numeric({ precision: 38, scale: 18 }), JsonArray) == Ok(Text("0001.50000000000000000000"))
expect Bind.param(Str("1.0000000000000000001"), Numeric({ precision: 38, scale: 18 }), JsonArray) == Err("the value 1.0000000000000000001 does not fit DECIMAL(38, 18), the form of a captured Sql.Numeric on this dialect; it is not rounded")
expect Bind.param(Str("123456789012345678901"), Numeric({ precision: 38, scale: 18 }), JsonArray).is_err()
expect Bind.param(Str("12345678901234567890"), Numeric({ precision: 38, scale: 18 }), JsonArray).is_ok()
expect Bind.param(Str("1.0000000000000000001"), Numeric({ precision: 0, scale: 0 }), JsonArray) == Ok(Text("1.0000000000000000001"))
expect Bind.param(Encoded(encoded("0.5")), Numeric({ precision: 2, scale: 0 }), JsonArray).is_err()
expect Bind.param(List([Str("1.5"), Str("2.25")]), ArrayOf(Numeric({ precision: 65, scale: 1 })), JsonArray) == Err("the value 2.25 does not fit DECIMAL(65, 1), the form of a captured Sql.Numeric on this dialect; it is not rounded")
expect Bind.param(List([Str("1.5"), Str("2.5")]), ArrayOf(Numeric({ precision: 65, scale: 1 })), JsonArray) == Ok(Text("[\"1.5\",\"2.5\"]"))

# A plan: inputs, earlier inputs, an extra; a missing extra names its slot.
expect {
	from = { inputs: [Int(1), Str("a")], pre: [Int(9)], extras: [{ name: "tenant", value: Int(7) }], lists: JsonArray }
	Bind.plan([{ from: Input(1), ty: Text }, { from: Pre(0), ty: BigInt }, { from: Extra("tenant"), ty: BigInt }], from) == Ok([Text("a"), Int(9), Int(7)])
}

expect {
	from = { inputs: [], pre: [], extras: [], lists: JsonArray }
	Bind.plan([{ from: Extra("tenant"), ty: BigInt }], from) == Err({ slot: 0, message: "the value `tenant` that a transform asked for was not supplied; add it to the connection with `with_extra`" })
}

# `Format` and `decoded`: a value encoded as the compiler encodes a capture at
# a `Code.Binds` place reads back as the `Code.Value` of its type; a record
# reads as the fields of `names`, `Absent` for a `?:` field it leaves out.
encoded : a -> List(U8) where [a.encoder_for : Bind.Format -> (a, List(U8) -> Try(List(U8), []))]
encoded = |value| {
	Shape : a
	encode = Shape.encoder_for(Bind.Format.default())
	match encode(value, []) {
		Ok(bytes) => bytes
	}
}

Sample : { name : Str, n : I64, big : U64, f : F64, ok : Bool, lead : Try(I64, [Null]), kind : [Admin, Member], team ?: I64, tags : List(Str) }

sample : Sample
sample = { name: "a\"b", n: -3, big: 18446744073709551615, f: 1.5, ok: Bool.True, lead: Err(Null), kind: Admin, tags: ["x"] }

expect Bind.decoded(encoded(sample), ["big", "f", "kind", "lead", "n", "name", "ok", "tags", "team"]) == Ok(Record([Int(18446744073709551615), Frac(1.5), Tag("Admin", []), Tag("Err", [Tag("Null", [])]), Int(-3), Str("a\"b"), Bool(Bool.True), List([Str("x")]), Absent]))
expect Bind.decoded(encoded([{ a: 1.I64 }, { a: 2 }]), ["a"]) == Ok(List([Record([Int(1)]), Record([Int(2)])]))
expect Bind.decoded(encoded(0.25.Dec), []) == Ok(Dec(0.25))
expect Bind.decoded(encoded("x"), []).is_ok() and Bind.decoded([1, 0], []).is_err()
expect Bind.param(Encoded(encoded(Ok(7.I64))), BigInt, JsonArray) == Ok(Int(7))
expect Bind.param(Encoded(Bind.Format.encode_refused("no JSON", [])), Jsonb, JsonArray) == Err("no JSON")
