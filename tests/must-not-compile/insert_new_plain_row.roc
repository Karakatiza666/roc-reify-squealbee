# Must not compile: `insert_new` on a plain row (`id : I64`): it takes only a generated key, `Sql.Key(t)` (27 R534).
# Control: tests/must-compile/insert_new_plain_row.roc (the insert target of `without`).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

User : { id : I64, name : Str }

users : Sql.Table(Pg, User)
users = Sql.table("users")

q : Str -> Sql.Prepared(Pg, Sql.Written)
q = |n| Sql.insert_new(users, { name: n }).ready()

main! = |_args| Ok({})
