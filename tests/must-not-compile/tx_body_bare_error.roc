# Must not compile: a body error that is neither Db(..) nor App(..). The
# body's error union is closed (05 §6.3; an open one did not type-check
# through the retry loop, 02 Feature 8). Control:
# tests/must-compile/tx_body_bare_error.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Person : { id : I64, name : Str }

people : Sql.Table(Lite, Person, Person)
people = Sql.table("people")

pg_people : Sql.Table(Pg, Person, Person)
pg_people = Sql.table("people")

remove : I64 -> Sql.Prepared(Lite, Sql.Written)
remove = |id| Sql.delete(people, |p| p.id == id).ready()

pg_remove : I64 -> Sql.Prepared(Pg, Sql.Written)
pg_remove = |id| Sql.delete(pg_people, |p| p.id == id).ready()

guard! : Sql.Conn(Lite), I64 => Try(Sql.Written, _)
guard! = |conn, n| conn.transaction!({}, |tx| if (n < 0) Err(Negative) else tx.run!(remove(n)).map_err(|e| Db(e)))

main! = |_args| Ok({})

# TODO(https://github.com/roc-lang/roc/issues/13584): the compiler marks the
# else branch, which fits the expected type. The error is Err(Negative) in the
# first branch. When that issue is fixed, change tx_body_bare_error.expected
# back to the region of the first branch (or of the lambda) and its types.
