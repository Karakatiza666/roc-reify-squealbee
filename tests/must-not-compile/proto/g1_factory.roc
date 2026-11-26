# Must not compile, against the design prototype in proto/ (05 Appendix A: .tmp/proto-v2/g1_factory.roc).
# A closure factory over the `Db` value is refused like g1_db_param_capture. `roc run` of it segfaults the compiler (F6); `roc check`, used here, reports the error (05 §4.1).
import Sb
import Fx
import Dl

PgT : Sb.On(Dl.Pg, { postgres : {} })
LiteT : Sb.On(Dl.Lite, { sqlite : {} })

users_g : {} -> Sb.Table(db, Fx.User)
users_g = |{}| Sb.Table.make("users")

## A: a closure factory over the Db value, specialised in a top-level constant.
portable : Sb.Db(db), Sb.Table(db, Fx.User) -> (I64 -> Sb.Prepared(db, List({ name : Str })))
portable = |db, t| |n| db.from(t).filter(|u| u.salary > n).select(|u| { name: u.name }).ready()

for_pg : I64 -> Sb.Prepared(Fx.Pg, List({ name : Str }))
for_pg = portable(Fx.db, Fx.users)

main! = |args| {
	echo!(Sb.show("p", for_pg(args.len().to_i64_wrap())))
	Ok({})
}
