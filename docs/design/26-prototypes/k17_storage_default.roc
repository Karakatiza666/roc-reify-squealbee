# K17 (positive): one-parameter `Key(t)` with a default storage type: an
# alias `Key(t) : KeyOf(t, I64)` over the general `KeyOf(t, k) := k`, so a
# text or UUID key writes `KeyOf(Countries, Str)`. Do the two forms mix?

KeyOf(t, k) := k.{
	is_eq : KeyOf(t, k), KeyOf(t, k) -> Bool where [k.is_eq : k, k -> Bool]
	is_eq = |KeyOf.(a), KeyOf.(b)| a == b

	of : k -> KeyOf(t, k)
	of = |v| KeyOf.(v)
}

Key(t) : KeyOf(t, I64)

Users := []
Countries := []

User : { id : Key(Users), country : KeyOf(Countries, Str) }
Country : { code : KeyOf(Countries, Str) }
Post : { id : I64, author : Key(Users) }

same_author : Post, User -> Bool
same_author = |p, u| p.author == u.id

same_country : User, Country -> Bool
same_country = |u, c| u.country == c.code

main! = |_| {
	u : User
	u = { id: KeyOf.of(1), country: KeyOf.of("fr") }
	p : Post
	p = { id: 3, author: KeyOf.of(1) }
	echo!("${Str.inspect(same_author(p, u))} ${Str.inspect(same_country(u, { code: KeyOf.of("fr") }))}\n")
	Ok({})
}
