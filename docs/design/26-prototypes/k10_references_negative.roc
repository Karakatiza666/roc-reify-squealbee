# K10 (negative): the mistakes that the typed `references` of k09 must
# refuse, one error each, plus a control of today's shape that passes.
#   bad1: the typed form, the wrong table (`p.author` against `topics`' id)
#   bad2: the short form, the wrong table
#   bad3: the short form given a nullable column (`Try(Key(..), [Null])`)
#   ctrl: today's shape (independent `k`, `k2`) accepts a key against a title

Table(row) :: { name : Str }.{
	define : Table(row) -> Def(row)
	define = |Table.(t)| Def.({ table: t.name, refs: [] })
}

table : Str -> Table(row)
table = |n| Table.({ name: n })

Key(t) := I64.{
	is_eq : _
}

Def(row) :: { table : Str, refs : List(Str) }.{
	references_today : Def(row), Code(row -> k), Table(other), Code(other -> k2), [Cascade, NoAction] -> Def(row)
	references_today = |Def.(d), _ours, Table.(o), _theirs, _action| Def.({ ..d, refs: d.refs.append(o.name) })

	references : Def(row), Code(row -> k), Table(other), Code(other -> k), [Cascade, NoAction] -> Def(row)
	references = |Def.(d), _ours, Table.(o), _theirs, _action| Def.({ ..d, refs: d.refs.append(o.name) })

	references_id : Def(row), Code(row -> Key(t)), Table({ id : Key(t), ..other }), [Cascade, NoAction] -> Def(row)
	references_id = |Def.(d), _ours, Table.(o), _action| Def.({ ..d, refs: d.refs.append(o.name) })
}

User : { id : Key([Users]), name : Str }
Post : { id : Key([Posts]), author : Key([Users]), editor : Try(Key([Users]), [Null]), title : Str }
Topic : { id : Key([Topics]), title : Str }

users : Table(User)
users = table("users")

posts : Table(Post)
posts = table("posts")

topics : Table(Topic)
topics = table("topics")

bad1 : Def(Post)
bad1 = posts.define().references(|p| p.author, topics, |t| t.id, Cascade)

bad2 : Def(Post)
bad2 = posts.define().references_id(|p| p.author, topics, Cascade)

bad3 : Def(Post)
bad3 = posts.define().references_id(|p| p.editor, users, Cascade)

ctrl : Def(Post)
ctrl = posts.define().references_today(|p| p.author, topics, |t| t.title, Cascade)

main! = |_| Ok({})
