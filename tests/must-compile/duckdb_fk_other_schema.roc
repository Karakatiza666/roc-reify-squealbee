# Control of tests/must-not-compile/duckdb_fk_other_schema.roc: the same
# foreign key on DuckDB with both tables in the schema `app` (03 R403).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Duckdb

Duck : Duckdb.Db({})

Account : { id : I64, email : Str }

Entry : { id : I64, account : I64 }

accounts : Sql.Table(Duck, Account, { email : Str })
accounts = Sql.table_in("app", "accounts")

entries : Sql.Table(Duck, Entry, { account : I64 })
entries = Sql.table_in("app", "entries")

schema : List(Sql.Defined(Duck))
schema = [
	accounts.define().identity(|a| a.id).done(),
	entries.define().identity(|e| e.id).references(|e| e.account, accounts, |a| a.id, NoAction).done(),
]

main! = |_args| Ok({})
