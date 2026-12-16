# Control of tests/must-not-compile/insert_new_plain_row.roc: the insert target of `without`, which leaves out the key.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

User : { id : I64, name : Str }

users : Sql.Table(Pg, User)
users = Sql.table("users")

q : Str -> Sql.Prepared(Pg, Sql.Written)
q = |n| users_new.insert({ name: n }).ready()

main! = |_args| Ok({})

users_new = users.without(|{ id: _, ..r }| r)
