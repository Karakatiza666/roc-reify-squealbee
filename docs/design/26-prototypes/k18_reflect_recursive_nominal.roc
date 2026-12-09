# K18 (question): kp11 stops at the foreign key check, which finds
# `Key(Author)` and `Key(Author)` not equal. Reflect the type of the field
# `id` of the nominal row `Author` (where `Key(Author)` is inside `Author`)
# and of the field `author` of `Post`, and compare the two `Code.Ty`.

Key(row) := I64.{
	is_eq : Key(row), Key(row) -> Bool
	is_eq = |Key.(a), Key.(b)| a == b
}

Author := { id : Key(Author), name : Str }
Post := { id : Key(Post), author : Key(Author), title : Str }

field : Code.Ty, Str -> Code.Ty
field = |ty, name| match ty {
	Record(fs) =>
		match fs.find_first(|f| f.name == name) {
			Ok(f) => f.ty
			Err(_) => Str
		}
	Named(_, _, backing) => field(backing, name)
	_ => Str
}

main! = |_| {
	ap : Code.Proxy(Author)
	ap = Code.proxy()
	pp : Code.Proxy(Post)
	pp = Code.proxy()
	kp : Code.Proxy(Key(Author))
	kp = Code.proxy()
	own = field(Code.ty_of(ap), "id")
	other = field(Code.ty_of(pp), "author")
	direct = Code.ty_of(kp)
	echo!("own == other: ${Str.inspect(own == other)}; other == direct: ${Str.inspect(other == direct)}; own == direct: ${Str.inspect(own == direct)}\n")
	echo!("own: ${Str.inspect(own)}\n")
	echo!("other: ${Str.inspect(other)}\n")
	echo!("direct: ${Str.inspect(direct)}\n")
	Ok({})
}
