# Must compile, against the design prototype in proto/ (05 Appendix A: .tmp/proto-v2/g1_dialects.roc).
# One statement per dialect, a third-party dialect, and a generic query at three dialects compile (05 §3.11, §4.1).
## Gap 1: render only for the dialect the db names, and dialect-generic functions.
import Sb
import Fx
import Duck
import Dl

## A: the Db value carries the dialect. A third-party dialect needs no change to the core.
duck_db : Sb.Db({ duck : {} })
duck_db = Sb.Db.make(Duck.dialect, [])

lite_db : Sb.Db({ sqlite : {} })
lite_db = Sb.Db.make(Sb.lite, [])

users_duck : Sb.Table({ duck : {} }, Fx.User)
users_duck = Sb.Table.make("users")

users_lite : Sb.Table({ sqlite : {} }, Fx.User)
users_lite = Sb.Table.make("users")

a_pg : I64 -> Sb.Prepared(Fx.Pg, List({ name : Str }))
a_pg = |n| Fx.db.from(Fx.users).filter(|u| u.salary > n).select(|u| { name: u.name }).ready()

a_lite : I64 -> Sb.Prepared({ sqlite : {} }, List({ name : Str }))
a_lite = |n| lite_db.from(users_lite).filter(|u| u.salary > n).select(|u| { name: u.name }).ready()

a_duck : I64 -> Sb.Prepared({ duck : {} }, List({ name : Str }))
a_duck = |n| duck_db.from(users_duck).filter(|u| u.salary > n).select(|u| { name: u.name }).ready()

## B: type-directed. The dialect comes from a nominal type through a `where` method.
PgT : Sb.On(Dl.Pg, { postgres : {} })
LiteT : Sb.On(Dl.Lite, { sqlite : {} })
DuckT : Sb.On(Dl.DuckT, { duck : {} })

users_g : {} -> Sb.Table(db, Fx.User)
users_g = |{}| Sb.Table.make("users")

## One generic query, with a captured value.
rich : I64 -> Sb.Prepared(Sb.On(d, c), List({ name : Str })) where [d.config : {} -> Sb.Cfg]
rich = |n| Sb.from_t(users_g({})).filter(|u| u.salary > n and u.dept != "x").select(|u| { name: u.name }).ready()

rich_pg : I64 -> Sb.Prepared(PgT, List({ name : Str }))
rich_pg = |n| rich(n)

rich_lite : I64 -> Sb.Prepared(LiteT, List({ name : Str }))
rich_lite = |n| rich(n)

rich_duck : I64 -> Sb.Prepared(DuckT, List({ name : Str }))
rich_duck = rich

main! = |args| {
	n = args.len().to_i64_wrap()
	echo!(Sb.show("a_pg", a_pg(n)))
	echo!(Sb.show("a_lite", a_lite(n + 1)))
	echo!(Sb.show("a_duck", a_duck(n + 2)))
	echo!(Sb.show("rich_pg", rich_pg(n + 3)))
	echo!(Sb.show("rich_lite", rich_lite(n + 4)))
	echo!(Sb.show("rich_duck", rich_duck(n + 5)))
	Ok({})
}
