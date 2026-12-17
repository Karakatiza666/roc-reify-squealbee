# Control of tests/must-not-compile/mysql_uuid_identity.roc: the UUID key on
# PostgreSQL, which gives it back with `RETURNING`.
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres

Pg : Postgres.Db({})

Device := { id : Sql.GeneratedOf(Device, Sql.Uuid), label : Str }.{
	parser_for : _
}

devices : Sql.Table(Pg, Device)
devices = Sql.table("devices")

devices_def : Sql.Defined(Pg)
devices_def = devices.define().identity(|d| d.id).done()

main! = |_args| Ok({})
