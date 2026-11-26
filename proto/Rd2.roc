## Row decoding through the derived parser: tuples for joins, `Try(a, [Null])` for outer rows and nullable output.
Rd2 :: {}.{
	Val : [Null, IntV(I64), RealV(F64), TextV(Str)]
	Col : { name : Str, value : Rd2.Val }

	St :: { all : List(Rd2.Col), cols : List(Rd2.Col), prefix : Str, at : Rd2.Val, name : Str, keep : List(Str) }

	Fmt :: [Row].{
		rename_field : Fmt, Str -> Str
		rename_field = |_, n| n
		missing_field : Fmt, Str -> [Bad(Str)]
		missing_field = |_, n| Bad("missing ${n}")
		invalid_value : Fmt, Rd2.St -> [Bad(Str)]
		invalid_value = |_, _| Bad("invalid value")

		parse_str : Fmt, Rd2.St -> Try({ value : Str, rest : Rd2.St }, [Bad(Str)])
		parse_str = |_, Rd2.St.(s)| match s.at {
			TextV(t) => Ok({ value: t, rest: Rd2.St.(s) })
			o => Err(Bad("${s.name}: expected text, found ${Str.inspect(o)}"))
		}
		parse_i64 : Fmt, Rd2.St -> Try({ value : I64, rest : Rd2.St }, [Bad(Str)])
		parse_i64 = |_, Rd2.St.(s)| match s.at {
			IntV(n) => Ok({ value: n, rest: Rd2.St.(s) })
			o => Err(Bad("${s.name}: expected int, found ${Str.inspect(o)}"))
		}
		parse_u64 : Fmt, Rd2.St -> Try({ value : U64, rest : Rd2.St }, [Bad(Str)])
		parse_u64 = |_, Rd2.St.(s)| match s.at {
			IntV(n) => Ok({ value: n.to_u64_wrap(), rest: Rd2.St.(s) })
			o => Err(Bad("${s.name}: expected int, found ${Str.inspect(o)}"))
		}
		parse_f64 : Fmt, Rd2.St -> Try({ value : F64, rest : Rd2.St }, [Bad(Str)])
		parse_f64 = |_, Rd2.St.(s)| match s.at {
			RealV(n) => Ok({ value: n, rest: Rd2.St.(s) })
			IntV(n) => Ok({ value: n.to_f64(), rest: Rd2.St.(s) })
			o => Err(Bad("${s.name}: expected real, found ${Str.inspect(o)}"))
		}
		parse_bool : Fmt, Rd2.St -> Try({ value : Bool, rest : Rd2.St }, [Bad(Str)])
		parse_bool = |_, Rd2.St.(s)| match s.at {
			IntV(n) => Ok({ value: n != 0, rest: Rd2.St.(s) })
			o => Err(Bad("${s.name}: expected bool, found ${Str.inspect(o)}"))
		}
		parse_null : Fmt, Rd2.St -> Try(Rd2.St, [Bad(Str)])
		parse_null = |_, Rd2.St.(s)| {
			is_null = match s.all.find_first(|c| c.name == "${s.prefix}__present") {
				Ok(m) => m.value == Null
				_ => s.at == Null
			}
			if is_null Ok(Rd2.St.(s)) else Err(Bad("not null"))
		}
		parse_tuple_start : Fmt, Rd2.St, U64 -> Try(Rd2.St, [Bad(Str)])
		parse_tuple_start = |_, Rd2.St.(s), _| Ok(Rd2.St.({ ..s, prefix: "${s.prefix}0." }))
		parse_tuple_next : Fmt, Rd2.St, U64, U64 -> Try(Rd2.St, [Bad(Str)])
		parse_tuple_next = |_, Rd2.St.(s), i, _| Ok(Rd2.St.({ ..s, prefix: "${s.prefix.drop_suffix("${(i - 1).to_str()}.")}${i.to_str()}." }))
		parse_tuple_end : Fmt, Rd2.St, U64 -> Try(Rd2.St, [Bad(Str)])
		parse_tuple_end = |_, Rd2.St.(s), n| Ok(Rd2.St.({ ..s, prefix: s.prefix.drop_suffix("${(n - 1).to_str()}.") }))
		parse_record_start : Fmt, Rd2.St -> Try([Counted({ len : U64, rest : Rd2.St }), Uncounted(Rd2.St)], [Bad(Str)])
		parse_record_start = |_, Rd2.St.(s)| Ok(Uncounted(Rd2.St.({ ..s, cols: s.all.keep_if(|c| c.name.starts_with(s.prefix) and !c.name.ends_with("__present")) })))
		parse_record_field : Fmt, Encoding.FieldName.FieldNames(_shape), Rd2.St -> Try(
			[
				Field({ field : Encoding.FieldName(_shape), rest : Rd2.St }),
				TryField({ name : Str, rest : Rd2.St }),
				TryFieldCaseless({ name : Str, rest : Rd2.St }),
				Continue(Rd2.St),
				Done(Rd2.St),
			],
			[Bad(Str)],
		)
		parse_record_field = |_, _fields, Rd2.St.(s)| match s.cols {
			[] => Ok(Done(Rd2.St.(s)))
			[first, .. as others] => {
				next = { ..s, cols: others, at: first.value, name: first.name }
				match first.value {
					Null if !s.keep.contains(first.name) => Ok(Continue(Rd2.St.(next)))
					_ => Ok(TryField({ name: first.name.drop_prefix(s.prefix), rest: Rd2.St.(next) }))
				}
			}
		}
		parse_record_after_field : Fmt, Rd2.St -> Try([Continue(Rd2.St), Done(Rd2.St)], [Bad(Str)])
		parse_record_after_field = |_, state| Ok(Continue(state))
		skip_record_field : Fmt, Rd2.St -> Try(Rd2.St, [Bad(Str)])
		skip_record_field = |_, state| Ok(state)
	}

	output.Readable : where [output.parser_for : Rd2.Fmt -> (Rd2.St -> Try({ value : output, rest : Rd2.St }, [Bad(Str)]))]

	read_row : List(Str), List(Rd2.Col) -> Try(output, [Bad(Str)]) where [output.Rd2.Readable]
	read_row = |keep, cols| {
		Out : output
		p = Out.parser_for(Rd2.Fmt.Row)
		p(Rd2.St.({ all: cols, cols, prefix: "", at: Null, name: "", keep })).map_ok(|r| r.value)
	}

	## The columns whose NULL is a value of a `Try(a, [Null])` field, not an absent `?:` field.
	keep_null : Code.Ty, Str -> List(Str)
	keep_null = |ty, prefix| match ty {
		Record(fields) => fields.join_map(|f| Rd2.keep_null(f.ty, "${prefix}${f.name}."))
		Tuple(items) => items.map_with_index(|t, i| (t, i)).join_map(|(t, i)| Rd2.keep_null(t, "${prefix}${i.to_str()}."))
		Named(name, args, _) if name == "Builtin.Try" => match args {
			[Record(_), ..] => args.take_first(1).join_map(|t| Rd2.keep_null(t, prefix))
			_ => [prefix.drop_suffix(".")]
		}
		Named(_, _, backing) => Rd2.keep_null(backing, prefix)
		_ => []
	}
}
