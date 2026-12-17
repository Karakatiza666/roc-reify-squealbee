# Must not compile: `default_uuid` on a column that is not a `Sql.Uuid` (27 R538).
# Control: tests/must-compile/default_uuid_not_uuid.roc (the default on a `Sql.Uuid` column).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Token : { id : I64, secret : Str, owner : Sql.Uuid }

tokens : Sql.Table(Pg, Token)
tokens = Sql.table("tokens")

tokens_def : Sql.Defined(Pg)
tokens_def = tokens.define().identity(|t| t.id).default_uuid(|t| t.secret).done()

main! = |_args| Ok({})
