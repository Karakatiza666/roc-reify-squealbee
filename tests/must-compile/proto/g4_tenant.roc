# Must compile, against the design prototype in proto/ (05 Appendix A: .tmp/proto-v2/g4_tenant.roc).
# Control for g4_transform_crash: a transform that adds a run-time extra compiles (05 §7.5).
import Sb
import Fx
import Dl2

users_g : {} -> Sb.Table(db, Fx.User)
users_g = |{}| Sb.Table.make("users")

posts_g : {} -> Sb.Table(db, Fx.Post)
posts_g = |{}| Sb.Table.make("posts")

## Gap 4: a transform adds a run-time value as a slot. The statement is still rendered at compile time.
PgT : Sb.On(Dl2.PgTenant, { postgres : {}, tenancy : {} })
LiteT : Sb.On(Dl2.LiteTenant, { sqlite : {}, tenancy : {} })

rich : I64 -> Sb.Prepared(Sb.On(d, c), List({ name : Str })) where [d.config : {} -> Sb.Cfg]
rich = |n| Sb.from_t(users_g({})).filter(|u| u.salary > n).select(|u| { name: u.name }).ready()

## The subquery reads `users` too, so it gets its own tenant test; `posts` is not listed.
sub : I64 -> Sb.Prepared(Sb.On(d, c), List({ title : Str })) where [d.config : {} -> Sb.Cfg]
sub = |n| Sb.from_t(posts_g({})).filter(|p| p.score > n).where_in(|p| p.author, Sb.from_t(users_g({})).filter(|u| u.salary > n + 1).select(|u| u.id)).select(|p| { title: p.title }).ready()

rich_pg : I64 -> Sb.Prepared(PgT, List({ name : Str }))
rich_pg = |n| rich(n)

rich_lite : I64 -> Sb.Prepared(LiteT, List({ name : Str }))
rich_lite = |n| rich(n)

sub_pg : I64 -> Sb.Prepared(PgT, List({ title : Str }))
sub_pg = |n| sub(n)

main! = |args| {
	n = args.len().to_i64_wrap()
	tenant = [{ name: "tenant", value: Int(7) }]
	echo!(Sb.show_with("rich_pg", rich_pg(n), tenant))
	echo!(Sb.show_with("rich_lite", rich_lite(n), tenant))
	echo!(Sb.show_with("sub_pg", sub_pg(n), tenant))
	echo!(Sb.show_with("rich_pg_no_tenant", rich_pg(n), []))
	Ok({})
}
