## Self-describing bind format: what an opaque or whole-row capture becomes at run time (V5).
Bf := [Bytes].{
	V := [VNull, VBool(Bool), VInt(I128), VDec(Dec), VF64(F64), VStr(Str), VList(List(Bf.V)), VRec(List({ name : Str, value : Bf.V })), VTag(Str, List(Bf.V))]

	default : () -> Bf
	default = || Bytes

	rename_field : Bf, Str -> Str
	rename_field = |_, name| name

	u32_be : U64, List(U8) -> List(U8)
	u32_be = |n, out| out.concat([((n // 16777216) % 256).to_u8_wrap(), ((n // 65536) % 256).to_u8_wrap(), ((n // 256) % 256).to_u8_wrap(), (n % 256).to_u8_wrap()])

	txt : Str, List(U8) -> List(U8)
	txt = |s, out| {
		b = s.to_utf8()
		Bf.u32_be(b.len(), out).concat(b)
	}

	num : U8, Str, List(U8) -> Try(List(U8), [])
	num = |tag, s, out| Ok(Bf.txt(s, out.append(tag)))

	encode_bool : Bool, List(U8) -> Try(List(U8), [])
	encode_bool = |b, out| Ok(out.append(1).append(if b 1 else 0))
	encode_i8 : I8, List(U8) -> Try(List(U8), [])
	encode_i8 = |n, out| Bf.num(2, n.to_str(), out)
	encode_i16 : I16, List(U8) -> Try(List(U8), [])
	encode_i16 = |n, out| Bf.num(2, n.to_str(), out)
	encode_i32 : I32, List(U8) -> Try(List(U8), [])
	encode_i32 = |n, out| Bf.num(2, n.to_str(), out)
	encode_i64 : I64, List(U8) -> Try(List(U8), [])
	encode_i64 = |n, out| Bf.num(2, n.to_str(), out)
	encode_i128 : I128, List(U8) -> Try(List(U8), [])
	encode_i128 = |n, out| Bf.num(2, n.to_str(), out)
	encode_u8 : U8, List(U8) -> Try(List(U8), [])
	encode_u8 = |n, out| Bf.num(2, n.to_str(), out)
	encode_u16 : U16, List(U8) -> Try(List(U8), [])
	encode_u16 = |n, out| Bf.num(2, n.to_str(), out)
	encode_u32 : U32, List(U8) -> Try(List(U8), [])
	encode_u32 = |n, out| Bf.num(2, n.to_str(), out)
	encode_u64 : U64, List(U8) -> Try(List(U8), [])
	encode_u64 = |n, out| Bf.num(2, n.to_str(), out)
	encode_u128 : U128, List(U8) -> Try(List(U8), [])
	encode_u128 = |n, out| Bf.num(2, n.to_str(), out)
	encode_dec : Dec, List(U8) -> Try(List(U8), [])
	encode_dec = |n, out| Bf.num(3, n.to_str(), out)
	encode_f32 : F32, List(U8) -> Try(List(U8), [])
	encode_f32 = |n, out| Bf.num(4, n.to_str(), out)
	encode_f64 : F64, List(U8) -> Try(List(U8), [])
	encode_f64 = |n, out| Bf.num(4, n.to_str(), out)
	encode_str : Str, List(U8) -> Try(List(U8), [])
	encode_str = |s, out| Bf.num(5, s, out)

	encode_list : List(U8), U64, (List(U8), (List(U8), (List(U8) -> Try(List(U8), [])) -> Try(List(U8), [])) -> Try(List(U8), [])) -> Try(List(U8), [])
	encode_list = |out, _, body| Ok(body(out.append(6), |acc, item| item(acc.append(10)))?.append(9))

	encode_tuple : List(U8), U64, (List(U8), (List(U8), (List(U8) -> Try(List(U8), [])) -> Try(List(U8), [])) -> Try(List(U8), [])) -> Try(List(U8), [])
	encode_tuple = |out, _, body| Ok(body(out.append(6), |acc, item| item(acc.append(10)))?.append(9))

	## An absent optional field writes nothing, so the key is left out and the count is not trustworthy.
	encode_record : List(U8), U64, (List(U8), (List(U8), Str, (List(U8) -> Try(List(U8), [])) -> Try(List(U8), [])) -> Try(List(U8), [])) -> Try(List(U8), [])
	encode_record = |out, _, body| Ok(body(out.append(7), |acc, name, item| item(Bf.txt(name, acc.append(10))))?.append(9))

	encode_tag : List(U8), Str, U64, (List(U8), (List(U8), (List(U8) -> Try(List(U8), [])) -> Try(List(U8), [])) -> Try(List(U8), [])) -> Try(List(U8), [])
	encode_tag = |out, name, _, body| Ok(body(Bf.txt(name, out.append(8)), |acc, item| item(acc.append(10)))?.append(9))

	## Decoding at run time.
	len_at : List(U8), U64 -> Try(U64, [Short])
	len_at = |b, at| match (b.get(at), b.get(at + 1), b.get(at + 2), b.get(at + 3)) {
		(Ok(a), Ok(c), Ok(d), Ok(e)) => Ok(a.to_u64() * 16777216 + c.to_u64() * 65536 + d.to_u64() * 256 + e.to_u64())
		_ => Err(Short)
	}

	text_at : List(U8), U64 -> Try({ s : Str, next : U64 }, [Short])
	text_at = |b, at| {
		n = Bf.len_at(b, at)?
		match Str.from_utf8(b.sublist({ start: at + 4, len: n })) {
			Ok(s) => Ok({ s, next: at + 4 + n })
			Err(_) => Err(Short)
		}
	}

	decode_at : List(U8), U64 -> Try({ v : Bf.V, next : U64 }, [Short])
	decode_at = |b, at| match b.get(at) {
		Err(_) => Err(Short)
		Ok(0) => Ok({ v: VNull, next: at + 1 })
		Ok(1) => Ok({ v: VBool(b.get(at + 1) == Ok(1)), next: at + 2 })
		Ok(2) => {
			t = Bf.text_at(b, at + 1)?
			Ok({ v: VInt(I128.from_str(t.s) ?? 0), next: t.next })
		}
		Ok(3) => {
			t = Bf.text_at(b, at + 1)?
			Ok({ v: VDec(Dec.from_str(t.s) ?? 0), next: t.next })
		}
		Ok(4) => {
			t = Bf.text_at(b, at + 1)?
			Ok({ v: VF64(F64.from_str(t.s) ?? 0), next: t.next })
		}
		Ok(5) => {
			t = Bf.text_at(b, at + 1)?
			Ok({ v: VStr(t.s), next: t.next })
		}
		Ok(6) => Bf.items(b, at + 1, []).map_ok(|r| { v: VList(r.xs), next: r.next })
		Ok(7) => Bf.fields(b, at + 1, []).map_ok(|r| { v: VRec(r.xs), next: r.next })
		Ok(8) => {
			t = Bf.text_at(b, at + 1)?
			Bf.items(b, t.next, []).map_ok(|r| { v: VTag(t.s, r.xs), next: r.next })
		}
		Ok(_) => Err(Short)
	}

	items : List(U8), U64, List(Bf.V) -> Try({ xs : List(Bf.V), next : U64 }, [Short])
	items = |b, at, acc| match b.get(at) {
		Ok(9) => Ok({ xs: acc, next: at + 1 })
		Ok(10) => {
			d = Bf.decode_at(b, at + 1)?
			Bf.items(b, d.next, acc.append(d.v))
		}
		_ => Err(Short)
	}

	fields : List(U8), U64, List({ name : Str, value : Bf.V }) -> Try({ xs : List({ name : Str, value : Bf.V }), next : U64 }, [Short])
	fields = |b, at, acc| match b.get(at) {
		Ok(9) => Ok({ xs: acc, next: at + 1 })
		Ok(10) => {
			t = Bf.text_at(b, at + 1)?
			d = Bf.decode_at(b, t.next)?
			Bf.fields(b, d.next, acc.append({ name: t.s, value: d.v }))
		}
		_ => Err(Short)
	}

	decode : List(U8) -> Try(Bf.V, [Short])
	decode = |b| Bf.decode_at(b, 0).map_ok(|d| d.v)
}
