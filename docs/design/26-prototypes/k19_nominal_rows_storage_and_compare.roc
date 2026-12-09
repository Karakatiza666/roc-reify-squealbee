# K19 (positive): two pieces for nominal rows.
#   storage: `Key(row) : KeyOf(row, I64)` over `KeyOf(row, k) := k`, with
#            nominal rows that name themselves; a text key `KeyOf(Country, Str)`
#   compare: a comparison of reflected types that treats `Recursive(n)` as
#            the `Named(n, ..)` it stands for, so the foreign key check of
#            `done()` would find `Key(Author)` equal on both sides (k18)

KeyOf(row, k) := k.{
	is_eq : KeyOf(row, k), KeyOf(row, k) -> Bool where [k.is_eq : k, k -> Bool]
	is_eq = |KeyOf.(a), KeyOf.(b)| a == b

	of : k -> KeyOf(row, k)
	of = |v| KeyOf.(v)
}

Key(row) : KeyOf(row, I64)

Country := { code : KeyOf(Country, Str), name : Str }
Author := { id : Key(Author), name : Str, country : KeyOf(Country, Str) }
Post := { id : Key(Post), author : Key(Author), title : Str }

## The head name of a type, through one `Recursive` back-reference.
head : Code.Ty -> Str
head = |ty| match ty {
	Named(n, _, _) => n
	Recursive(n) => n
	_ => Str.inspect(ty)
}

## Equal when both are the same named type with arguments of the same head.
same_key : Code.Ty, Code.Ty -> Bool
same_key = |a, b| match (a, b) {
	(Named(n, xs, _), Named(m, ys, _)) => n == m and xs.len() == ys.len() and List.map2(xs, ys, |x, y| head(x) == head(y)).all(|t| t)
	_ => a == b
}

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
	cp : Code.Proxy(Country)
	cp = Code.proxy()
	own = field(Code.ty_of(ap), "id")
	other = field(Code.ty_of(pp), "author")
	post_own = field(Code.ty_of(pp), "id")
	code = field(Code.ty_of(cp), "code")
	country = field(Code.ty_of(ap), "country")
	echo!("author id vs post.author: == ${Str.inspect(own == other)}, same_key ${Str.inspect(same_key(own, other))}\n")
	echo!("post id vs post.author: same_key ${Str.inspect(same_key(post_own, other))}\n")
	echo!("country code vs author.country: same_key ${Str.inspect(same_key(code, country))}\n")
	a : Author
	a = { id: KeyOf.of(1), name: "ada", country: KeyOf.of("fr") }
	p : Post
	p = { id: KeyOf.of(7), author: KeyOf.of(1), title: "t" }
	echo!("join: ${Str.inspect(p.author == a.id)}\n")
	Ok({})
}
