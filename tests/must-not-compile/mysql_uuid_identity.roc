# Must not compile: `identity` on a UUID key on MySQL, which cannot give a generated UUID back (27 R539).
# Control: tests/must-compile/mysql_uuid_identity.roc (the same key on PostgreSQL).
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Mysql

My : Mysql.Db({})

Device := { id : Sql.GeneratedOf(Device, Sql.Uuid), label : Str }.{
	parser_for : _
}

devices : Sql.Table(My, Device)
devices = Sql.table("devices")

devices_def : Sql.Defined(My)
devices_def = devices.define().identity(|d| d.id).done()

main! = |_args| Ok({})
