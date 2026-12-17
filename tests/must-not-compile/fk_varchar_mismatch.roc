# Must not compile: a foreign key column with no `varchar` that references a `varchar(c, 12)` column
# (K2): the two SQL types differ (`TEXT` and `VARCHAR(12)`).
# Control: tests/must-compile/fk_varchar_mismatch.roc.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Account : { code : Str, name : Str }

Order : { id : I64, account : Str }

accounts : Sql.Table(Pg, Account)
accounts = Sql.table("accounts")

orders : Sql.Table(Pg, Order)
orders = Sql.table("orders")

accounts_def : Sql.Defined(Pg)
accounts_def = accounts.define().primary_key(|a| a.code).varchar(|a| a.code, 12).done()

orders_def : Sql.Defined(Pg)
orders_def = orders.define().identity(|o| o.id).references(|o| o.account, accounts, |a| a.code, Cascade).done()

schema : List(Sql.Defined(Pg))
schema = [accounts_def, orders_def]

schema_sql : Str
schema_sql = Sql.schema_text(schema)

main! = |_args| Ok({})
