# Must compile, against the design prototype in proto/ (05 Appendix A: .tmp/proto-v2/g1_generic_unused.roc).
# A generic query with a refusal that no use fixes is never translated, so it compiles (05 §4.1 reason 2). Control for g1_refuse_generic.
import Sb
import Fx
import Dl

PgT : Sb.On(Dl.Pg, { postgres : {} })
LiteT : Sb.On(Dl.Lite, { sqlite : {} })

users_g : {} -> Sb.Table(db, Fx.User)
users_g = |{}| Sb.Table.make("users")

## A generic query that no use fixes: never described, so a refusal in it is not reported.
bad : I64 -> Sb.Prepared(Sb.On(d, c), List({ name : Str })) where [d.config : {} -> Sb.Cfg]
bad = |n| Sb.from_t(users_g({})).filter(|u| u.salary > n and u.name.starts_with("a")).select(|u| { name: u.name }).ready()

main! = |_args| {
	echo!("unused")
	Ok({})
}
