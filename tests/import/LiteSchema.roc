# Written by `MigrateCli import` from the SQLite catalog. It is your
# code from now on: plan the first file from it, record it with `adopt`,
# and edit the items below by hand.
#
# Not written as it is in the database:
# - people: the index people_lower_idx is not written: CREATE INDEX "people_lower_idx" ON "people" (lower("email"))
# - people: the index people_name_idx is written `index`, which the package names people_name_index; rename it (drop it and create it again; SQLite has no ALTER INDEX .. RENAME), or `verify!` reports both
import sql.Sql
import sql.Sqlite

LiteSchema :: [].{

	## The database type: SQLite with the plugins of the config.
	Db : Sql.Db(LiteSchemaDialect, Sqlite.Caps({ u128 : {} }))

	## The config: the plugins of the types that the tables use (`Sql.setup` runs their statements).
	config : Sql.Config
	config = Sqlite.config([Sqlite.u128])

	devices : Sql.Table(LiteSchema.Db, LiteSchema.Devices)
	devices = Sql.table("devices")

	## Inserts into devices that leave out the columns the database fills.
	devices_new : Sql.Into(LiteSchema.Db, LiteSchema.Devices, LiteSchema.NewDevices)
	devices_new = devices.into()

	notes : Sql.Table(LiteSchema.Db, LiteSchema.Notes)
	notes = Sql.table("notes")

	people : Sql.Table(LiteSchema.Db, LiteSchema.People)
	people = Sql.table("people")

	## Inserts into people that leave out the columns the database fills.
	people_new : Sql.Into(LiteSchema.Db, LiteSchema.People, LiteSchema.NewPeople)
	people_new = people.into()

	tickets : Sql.Table(LiteSchema.Db, LiteSchema.Tickets)
	tickets = Sql.table("tickets")

	## Every table, for `plan`, `verify!` and `adopt`.
	schema : List(Sql.Defined(LiteSchema.Db))
	schema = [
		devices.define().identity(|r| r.id).default_uuid(|r| r.secret).insert_type(devices_new).done(),
		notes.define().primary_key(|r| (r.person, r.seq)).unique(|r| r.code).references(|r| r.person, people, |r| r.id, Cascade).done(),
		people.define().identity(|r| r.id).default(|r| r.active, Bool.True).varchar(|r| r.nick, 12).default(|r| r.title, "untitled").default(|r| r.n, -1).unique(|r| r.email).index(|r| r.name).insert_type(people_new).done(),
		tickets.define().identity_never_reused(|r| r.id).done(),
	]

	## A row of devices.
	Devices := { id : Sql.GeneratedOf(LiteSchema.Devices, Sql.Uuid), secret : Sql.Uuid, label : Try(Str, [Null]) }.{
		parser_for : _
	}

	## An insert into devices.
	NewDevices : { secret ?: Sql.Uuid, label ?: Str }

	## A row of notes.
	Notes : { person : Sql.Key(LiteSchema.People), seq : I64, body : Str, code : Str }

	## A row of people.
	People := { id : Sql.Key(LiteSchema.People), active : Bool, email : Str, name : Str, score : I32, level : Try(U8, [Null]), height : Try(F64, [Null]), photo : Try(List(U8), [Null]), nick : Try(Str, [Null]), wallet : Try(U128, [Null]), title : Str, n : I64 }.{
		parser_for : _
	}

	## An insert into people.
	NewPeople : { active ?: Bool, email : Str, name : Str, score : I32, level ?: U8, height ?: F64, photo ?: List(U8), nick ?: Str, wallet ?: U128, title ?: Str, n ?: I64 }

	## A row of tickets.
	Tickets := { id : Sql.GeneratedOf(LiteSchema.Tickets, I32), note : Try(Str, [Null]) }.{
		parser_for : _
	}
}

LiteSchemaDialect :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| LiteSchema.config
}
