# P02 (negative): the stand-in insert_new of p01 on a table whose key is given
# (`KeyOf(Country, Str)`): a type error at the table argument.
app [main!] { sql: "../../../src/internal.roc" }

import sql.Sql
import sql.Postgres
import sql.Bind

Pg : Postgres.Db({})

Generated := []
Given := []

Keyed(t, k, o) := k.{
	of : k -> Keyed(t, k, o)
	of = |v| Keyed.(v)

	value : Keyed(t, k, o) -> k
	value = |Keyed.(v)| v

	is_eq : Keyed(t, k, o), Keyed(t, k, o) -> Bool where [k.is_eq : k, k -> Bool]
	is_eq = |Keyed.(a), Keyed.(b)| a == b

	to_inspect : Keyed(t, k, o) -> Str
	to_inspect = |Keyed.(v)| Str.inspect(v)

	encoder_for : _
	parser_for : _
}

Key(t) : Keyed(t, I64, Generated)
KeyOf(t, k) : Keyed(t, k, Given)

Author := { id : Key(Author), name : Str }.{
	parser_for : _
}

Post := { id : Key(Post), author : Key(Author), title : Str }.{
	parser_for : _
}

Country := { id : KeyOf(Country, Str), name : Str }.{
	parser_for : _
}

authors : Sql.Table(Pg, Author)
authors = Sql.table("authors")

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

countries : Sql.Table(Pg, Country)
countries = Sql.table("countries")

insert_gen : Sql.Table(Sql.Db(d, c), { id : Keyed(t, k, Generated), ..new }), Code.Binds(Code(new), Bind.Format) -> Sql.Insert(Sql.Db(d, c), { id : Keyed(t, k, Generated), ..new }) where [d.Sql.Dialect]
insert_gen = |tbl, code| Sql.insert_new(tbl, code)

add : Key(Author), Str -> Sql.Prepared(Pg, Key(Post))
add = |who, title| insert_gen(posts, { author: who, title }).returning_one(|p| p.id).ready()

bad : Str -> Sql.Prepared(Pg, Sql.Written)
bad = |n| insert_gen(countries, { name: n }).ready()

titles : Sql.Prepared(Pg, List({ title : Str, by : Str }))
titles = Sql.from(posts).join(authors, |p, a| p.author == a.id).select(|(p, a)| { title: p.title, by: a.name }).ready()

first : Sql.Prepared(Pg, List(Str))
first = Sql.from(posts).filter(|p| p.author == Key.of(1)).select(|p| p.title).ready()

country : Sql.Prepared(Pg, List(Str))
country = Sql.from(countries).filter(|c| c.id == KeyOf.of("ua")).select(|c| c.name).ready()

text : Sql.Prepared(Pg, out) -> Str
text = |p| match p.to_sql() {
	Ok(steps) => Str.join_with(steps.map(|s| s.sql), "; ")
	Err(Db(e)) => "error: ${Sql.error_text(e)}"
}

main! = |_args| {
	k : Key(Post)
	k = Key.of(5)
	g : KeyOf(Country, Str)
	g = KeyOf.of("ua")
	echo!("add: ${text(add(Key.of(1), "t"))}\n")
	echo!("titles: ${text(titles)}\n")
	echo!("first: ${text(first)}\n")
	echo!("country: ${text(country)}\n")
	echo!("${k.value().to_str()} ${g.value()}\n")
	Ok({})
}
