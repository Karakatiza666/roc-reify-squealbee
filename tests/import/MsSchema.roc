# Written by `MigrateCli import` from the SQL Server catalog (schemas: the
# session's, app). It is your code from now on: plan the first
# file from it, record it with `adopt`, and edit the items below by hand.
#
# Not written as it is in the database:
# - people.wallet: binary(16) is written `Str`, whose column is NVARCHAR(MAX); it is a `U128` when it is the column of `Mssql.u128`, which has no check to tell it by: change the type by hand then
# - people: the unique key people_email_key is written `unique`, which the package names people_email_unique; rename it (EXEC sp_rename) before a plan changes it
# - people: the check people_named is not written: CHECK (NOT [title]=(N'') collate Latin1_General_100_BIN2)
# - people: the index people_name_desc is not written: INDEX people_name_desc (name DESC)
# - people: the index people_name_idx is written `index`, which the package names people_name_index; rename it (EXEC sp_rename .., N'INDEX'), or `verify!` reports both
import sql.Sql
import sql.Mssql

MsSchema :: [].{

	## The database type.
	Db : Mssql.Db({})

	app_tasks : Sql.Table(MsSchema.Db, MsSchema.AppTasks)
	app_tasks = Sql.table_in("app", "tasks")

	## Inserts into app.tasks that leave out the columns the database fills.
	app_tasks_new : Sql.Into(MsSchema.Db, MsSchema.AppTasks, MsSchema.NewAppTasks)
	app_tasks_new = app_tasks.into()

	badges : Sql.Table(MsSchema.Db, MsSchema.Badges)
	badges = Sql.table("badges")

	devices : Sql.Table(MsSchema.Db, MsSchema.Devices)
	devices = Sql.table("devices")

	## Inserts into devices that leave out the columns the database fills.
	devices_new : Sql.Into(MsSchema.Db, MsSchema.Devices, MsSchema.NewDevices)
	devices_new = devices.into()

	notes : Sql.Table(MsSchema.Db, MsSchema.Notes)
	notes = Sql.table("notes")

	people : Sql.Table(MsSchema.Db, MsSchema.People)
	people = Sql.table("people")

	## Inserts into people that leave out the columns the database fills.
	people_new : Sql.Into(MsSchema.Db, MsSchema.People, MsSchema.NewPeople)
	people_new = people.into()

	## Every table, for `plan`, `verify!` and `adopt`.
	schema : List(Sql.Defined(MsSchema.Db))
	schema = [
		app_tasks.define().primary_key(|r| (r.owner, r.seq)).default(|r| r.title, "untitled").references(|r| r.owner, people, |r| r.id, Cascade).insert_type(app_tasks_new).done(),
		badges.define().identity(|r| r.id).done(),
		devices.define().identity(|r| r.id).default_uuid(|r| r.secret).insert_type(devices_new).done(),
		notes.define().primary_key(|r| (r.person, r.seq)).references(|r| r.person, people, |r| r.id, Cascade).done(),
		people.define().identity(|r| r.id).default(|r| r.active, Bool.True).varchar(|r| r.name, 40).numeric(|r| r.balance, 30, 2).varchar(|r| r.nick, 12).default(|r| r.n, -1).default(|r| r.title, "untitled").unique(|r| r.email).index(|r| r.name).insert_type(people_new).done(),
	]

	## A row of app.tasks.
	AppTasks : { owner : Sql.Key(MsSchema.People), seq : I32, title : Str }

	## An insert into app.tasks.
	NewAppTasks : { owner : Sql.Key(MsSchema.People), seq : I32, title ?: Str }

	## A row of badges.
	Badges := { id : Sql.GeneratedOf(MsSchema.Badges, I32), label : Str }.{
		parser_for : _
	}

	## A row of devices.
	Devices := { id : Sql.GeneratedOf(MsSchema.Devices, Sql.Uuid), secret : Sql.Uuid, label : Try(Str, [Null]) }.{
		parser_for : _
	}

	## An insert into devices.
	NewDevices : { secret ?: Sql.Uuid, label ?: Str }

	## A row of notes.
	Notes : { person : Sql.Key(MsSchema.People), seq : I32, body : Str }

	## A row of people.
	People := { id : Sql.Key(MsSchema.People), active : Bool, email : Str, name : Str, balance : Sql.Numeric, big : Try(Dec, [Null]), f32 : F32, f64 : Try(F64, [Null]), key : Try(Sql.Uuid, [Null]), photo : Try(List(U8), [Null]), nick : Try(Str, [Null]), wallet : Try(Str, [Null]), day : Try(Sql.Date, [Null]), clock : Try(Sql.Time, [Null]), stamp : Try(Sql.Timestamp, [Null]), small : Try(I16, [Null]), n : I32, level : Try(U8, [Null]), title : Str }.{
		parser_for : _
	}

	## An insert into people.
	NewPeople : { active ?: Bool, email : Str, name : Str, balance : Sql.Numeric, big ?: Dec, f32 : F32, f64 ?: F64, key ?: Sql.Uuid, photo ?: List(U8), nick ?: Str, wallet ?: Str, day ?: Sql.Date, clock ?: Sql.Time, stamp ?: Sql.Timestamp, small ?: I16, n ?: I32, level ?: U8, title ?: Str }
}
