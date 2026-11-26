# Must not compile, against the design prototype in proto/ (05 Appendix A: .tmp/proto-v2/g4_transform_crash.roc).
# A crashing plugin transform stops the build with its message (05 §7.4, §10.2).
import Sb
import Fx
import Dl2

users_g : {} -> Sb.Table(db, Fx.User)
users_g = |{}| Sb.Table.make("users")

posts_g : {} -> Sb.Table(db, Fx.Post)
posts_g = |{}| Sb.Table.make("posts")

## When does a transform run? A crashing transform in a bound chain.
PgB : Sb.On(Dl2.PgBroken, { postgres : {} })

rich : I64 -> Sb.Prepared(PgB, List({ name : Str }))
rich = |n| Sb.from_t(users_g({})).filter(|u| u.salary > n).select(|u| { name: u.name }).ready()

main! = |args| {
	echo!(Sb.show("rich", rich(args.len().to_i64_wrap())))
	Ok({})
}
