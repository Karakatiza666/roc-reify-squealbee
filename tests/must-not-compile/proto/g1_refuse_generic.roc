# Must not compile, against the design prototype in proto/ (05 Appendix A: .tmp/proto-v2/g1_refuse_generic.roc).
# A refusal inside a generic query is a compile error once a use fixes the dialect (05 §4.1 reason 2, §10.2).
import Sb
import Fx
import Dl

PgT : Sb.On(Dl.Pg, { postgres : {} })
LiteT : Sb.On(Dl.Lite, { sqlite : {} })

users_g : {} -> Sb.Table(db, Fx.User)
users_g = |{}| Sb.Table.make("users")

## A refusal inside a generic query: is it a compile error at each use?
bad : I64 -> Sb.Prepared(Sb.On(d, c), List({ name : Str })) where [d.config : {} -> Sb.Cfg]
bad = |n| Sb.from_t(users_g({})).filter(|u| u.salary > n and u.name.starts_with("a")).select(|u| { name: u.name }).ready()

bad_pg : I64 -> Sb.Prepared(PgT, List({ name : Str }))
bad_pg = |n| bad(n)

main! = |args| {
	echo!(Sb.show("bad_pg", bad_pg(args.len().to_i64_wrap())))
	Ok({})
}
