# Must not compile: a captured value of an opaque type with no encoder in the
# package's bind format (`Code.Binds`): the compiler cannot bind it.
# Control: tests/must-compile/capture_opaque_no_encoder.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Secret :: { text : Str }.{
	of : Str -> Secret
	of = |text| Secret.({ text: text })

	is_eq : Secret, Secret -> Bool
	is_eq = |Secret.(a), Secret.(b)| a.text == b.text
}

Login : { id : I64, name : Str }

logins : Sql.Table(Pg, Login, Login)
logins = Sql.table("logins")

q : Secret -> Sql.Prepared(Pg, List({ id : I64 }))
q = |s| Sql.from(logins).filter(|l| l.id > 0 and s == s).select(|l| { id: l.id }).ready()

main! = |_args| Ok({})
