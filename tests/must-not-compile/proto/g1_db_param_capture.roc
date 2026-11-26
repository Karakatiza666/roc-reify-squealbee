# Must not compile, against the design prototype in proto/ (05 Appendix A: .tmp/proto-v2/g1_db_param_capture.roc).
# A dialect passed as a `Db` value cannot be shared by a capturing query (05 §4.1, the alternatives).
import Sb
import Fx
import Dl

PgT : Sb.On(Dl.Pg, { postgres : {} })
LiteT : Sb.On(Dl.Lite, { sqlite : {} })

users_g : {} -> Sb.Table(db, Fx.User)
users_g = |{}| Sb.Table.make("users")

## A: a generic function that takes the Db value as a parameter, with a capture.
portable : Sb.Db(db), Sb.Table(db, Fx.User), I64 -> Sb.Prepared(db, List({ name : Str }))
portable = |db, t, n| db.from(t).filter(|u| u.salary > n).select(|u| { name: u.name }).ready()

main! = |args| {
	echo!(Sb.show("p", portable(Fx.db, Fx.users, args.len().to_i64_wrap())))
	Ok({})
}
