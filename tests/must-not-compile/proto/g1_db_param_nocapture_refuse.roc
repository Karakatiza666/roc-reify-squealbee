# Must not compile, against the design prototype in proto/ (05 Appendix A: .tmp/proto-v2/g1_db_param_nocapture_refuse.roc).
# Called with constants, a chain with no capture still runs at compile time, so a refusal in it is a compile error (05 §4.1, §4.8).
import Sb
import Fx
import Dl

PgT : Sb.On(Dl.Pg, { postgres : {} })
LiteT : Sb.On(Dl.Lite, { sqlite : {} })

users_g : {} -> Sb.Table(db, Fx.User)
users_g = |{}| Sb.Table.make("users")

## A: a generic function that takes the Db value as a parameter, with no capture.
portable : Sb.Db(db), Sb.Table(db, Fx.User) -> Sb.Prepared(db, List({ name : Str }))
portable = |db, t| db.from(t).filter(|u| u.salary > 10 and u.name.starts_with("a")).select(|u| { name: u.name }).ready()

main! = |_args| {
	echo!(Sb.show("p", portable(Fx.db, Fx.users)))
	Ok({})
}
