# The database types of Phase 0: a PostgreSQL and a SQLite database, and an
# application dialect type with a plugin. Each table handle names its
# database, and each dialect's config is found through the type alone.
# Run: roc tests/types/database_types.roc
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Dialect
import sql.Sqlite

## Without plugins, one line names the database.
Pg : Postgres.Db({})

Lite : Sqlite.Db({})

## With a plugin, the application names its own dialect type. The config is a
## top-level constant, so a plugin conflict stops the build.
App :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| app_config
}

tenancy = { ..Dialect.plugin("tenancy", "tenancy"), extras: [{ name: "tenant", ty: BigInt }] }

app_config : Sql.Config
app_config = Postgres.config([tenancy])

Tenanted : Sql.Db(App, Postgres.Caps({ tenancy : {} }))

User : { id : I64, email : Str, name : Str, bio ?: Str }

NewUser : { email : Str, name : Str, bio ?: Str }

pg_users : Sql.Table(Pg, User, NewUser)
pg_users = Sql.table("users")

lite_users : Sql.Table(Lite, User, NewUser)
lite_users = Sql.table("users")

tenant_users : Sql.Table(Tenanted, User, NewUser)
tenant_users = Sql.table("users")

describe : Str, Sql.Config -> Str
describe = |table, config| {
	spec = config.spec()
	"${table}: ${spec.name}, first placeholder ${(spec.placeholder)(0)}, capabilities ${Str.join_with(config.capabilities(), ", ")}\n"
}

main! = |_args| {
	echo!(describe(pg_users.name(), Sql.config_of(pg_users)))
	echo!(describe(lite_users.name(), Sql.config_of(lite_users)))
	echo!(describe(tenant_users.name(), Sql.config_of(tenant_users)))
	Ok({})
}

expect Sql.config_of(tenant_users).capabilities().contains("tenancy")
expect !Sql.config_of(pg_users).capabilities().contains("tenancy")
