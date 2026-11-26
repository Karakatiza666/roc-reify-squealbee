# Must not compile, against the design prototype in proto/ (05 Appendix A: .tmp/proto-v2/g1_fragment_capture.roc).
# A query fragment that captures its parameter is refused (05 §4.1).
import Sb
import Fx
import Dl

PgT : Sb.On(Dl.Pg, { postgres : {} })
LiteT : Sb.On(Dl.Lite, { sqlite : {} })

users_g : {} -> Sb.Table(db, Fx.User)
users_g = |{}| Sb.Table.make("users")

## A query fragment that captures a parameter, used inside the app's own chain.
richer : Sb.Q(db, { salary : I64, ..r }), I64 -> Sb.Q(db, { salary : I64, ..r })
richer = |q, n| q.filter(|u| u.salary > n)

q : I64 -> Sb.Prepared(Fx.Pg, List({ name : Str }))
q = |n| richer(Fx.db.from(Fx.users), n).select(|u| { name: u.name }).ready()

main! = |args| {
	echo!(Sb.show("p", q(args.len().to_i64_wrap())))
	Ok({})
}
