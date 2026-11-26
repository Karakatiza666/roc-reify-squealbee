## Shared fixture: schema handles for the feature probes.
import Sb

Fx :: {}.{
	Pg : { postgres : {}, returning : {}, row_locks : {} }
	User : { id : I64, name : Str, dept : Str, salary : I64, bio ?: Str, manager ?: I64 }
	Post : { id : I64, author : I64, title : Str, score : I64, note ?: Str }
	Tag : { id : I64, post : I64, label : Str }
	Node : { id : I64, parent ?: I64, name : Str }
	Edge : { src : I64, dst : I64 }
	Walk : { id : I64, depth : I64 }
	Big : { author : I64, total : I64 }

	db : Sb.Db(Fx.Pg)
	db = Sb.Db.of([])

	users : Sb.Table(Fx.Pg, Fx.User)
	users = Sb.Table.make("users")
	posts : Sb.Table(Fx.Pg, Fx.Post)
	posts = Sb.Table.make("posts")
	tags : Sb.Table(Fx.Pg, Fx.Tag)
	tags = Sb.Table.make("tags")
	nodes : Sb.Table(Fx.Pg, Fx.Node)
	nodes = Sb.Table.make("nodes")
	edges : Sb.Table(Fx.Pg, Fx.Edge)
	edges = Sb.Table.make("edges")
	walk : Sb.Table(Fx.Pg, Fx.Walk)
	walk = Sb.Table.make("walk")
	big : Sb.Table(Fx.Pg, Fx.Big)
	big = Sb.Table.make("big")
}
