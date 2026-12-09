# K13b: K13 with nominal markers (`Users := []`) in place of tag markers.
# the marker union of `Post` had opened. Does a wrong-table compare with tag
# markers pass where nothing annotates the result? Cases, all wrong:
#   j1: a join of posts and topics on `p.author == t.id`, result not annotated
#   j2: the same, result annotated
#   r1: `references` with the wrong table, result not annotated
# Expected if markers hold: three type errors.

Table(row) :: { name : Str }.{
	define : Table(row) -> Def(row)
	define = |Table.(t)| Def.({ table: t.name })
}

table : Str -> Table(row)
table = |n| Table.({ name: n })

Query(row) :: { text : Str }.{
	join : Query(a), Table(b), Code((a, b) -> Bool) -> Query((a, b))
	join = |Query.(q), Table.(t), _on| Query.({ text: "${q.text} JOIN ${t.name}" })

	text : Query(row) -> Str
	text = |Query.(q)| q.text
}

from : Table(row) -> Query(row)
from = |Table.(t)| Query.({ text: t.name })

Key(t) := I64.{
	is_eq : _
}

Def(row) :: { table : Str }.{
	references : Def(row), Code(row -> k), Table(other), Code(other -> k), [Cascade, NoAction] -> Def(row)
	references = |Def.(d), _ours, _target, _theirs, _action| Def.(d)
}

Users := []
Posts := []
Topics := []

User : { id : Key(Users), name : Str }
Post : { id : Key(Posts), author : Key(Users), title : Str }
Topic : { id : Key(Topics), title : Str }

users : Table(User)
users = table("users")

posts : Table(Post)
posts = table("posts")

topics : Table(Topic)
topics = table("topics")

j1 = from(posts).join(topics, |(p, t)| p.author == t.id)

j2 : Query((Post, Topic))
j2 = from(posts).join(topics, |(p, t)| p.author == t.id)

r1 = posts.define().references(|p| p.author, topics, |t| t.id, Cascade)

main! = |_| {
	_ = r1
	echo!("${j1.text()}\n${j2.text()}\n")
	Ok({})
}
