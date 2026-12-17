# Written by `MigrateCli import` from the DuckDB catalog (schemas: the
# session's, app). It is your code from now on: plan the first
# file from it, record it with `adopt`, and edit the items below by hand.
#
# Not written as it is in the database:
# - people: the index people_lower_idx is not written: CREATE INDEX people_lower_idx ON people((lower(email)))
# - people: the index people_name_idx is written `index`, which the package names people_name_index; rename it (drop it and create it again), or `verify!` reports both
import sql.Sql
import sql.Duckdb
import sql.Postgres

DuckSchema :: [].{

	## The database type: DuckDB with the database's own enum types.
	Db : Sql.Db(DuckSchemaDialect, Duckdb.Caps({ native_types : {}, u128 : {} }))

	## The config: the native types and the statements that make them (`Sql.setup`).
	config : Sql.Config
	config = Duckdb.config([Postgres.native_types([Postgres.native_type(mood_type, "mood", Code.prim(DuckSchema.Mood.is_eq))], ["CREATE TYPE IF NOT EXISTS mood AS ENUM ('Calm', 'Happy', 'Sad')"]), Duckdb.u128])

	app_tasks : Sql.Table(DuckSchema.Db, DuckSchema.AppTasks)
	app_tasks = Sql.table_in("app", "tasks")

	## Inserts into app.tasks that leave out the columns the database fills.
	app_tasks_new : Sql.Into(DuckSchema.Db, DuckSchema.AppTasks, DuckSchema.NewAppTasks)
	app_tasks_new = app_tasks.into()

	badges : Sql.Table(DuckSchema.Db, DuckSchema.Badges)
	badges = Sql.table("badges")

	devices : Sql.Table(DuckSchema.Db, DuckSchema.Devices)
	devices = Sql.table("devices")

	## Inserts into devices that leave out the columns the database fills.
	devices_new : Sql.Into(DuckSchema.Db, DuckSchema.Devices, DuckSchema.NewDevices)
	devices_new = devices.into()

	notes : Sql.Table(DuckSchema.Db, DuckSchema.Notes)
	notes = Sql.table("notes")

	people : Sql.Table(DuckSchema.Db, DuckSchema.People)
	people = Sql.table("people")

	## Inserts into people that leave out the columns the database fills.
	people_new : Sql.Into(DuckSchema.Db, DuckSchema.People, DuckSchema.NewPeople)
	people_new = people.into()

	## Every table, for `plan`, `verify!` and `adopt`.
	schema : List(Sql.Defined(DuckSchema.Db))
	schema = [
		app_tasks.define().primary_key(|r| (r.owner, r.seq)).default(|r| r.title, "untitled").insert_type(app_tasks_new).done(),
		badges.define().identity(|r| r.id).done(),
		devices.define().identity(|r| r.id).default_uuid(|r| r.secret).insert_type(devices_new).done(),
		notes.define().primary_key(|r| (r.person, r.seq)).references(|r| r.person, people, |r| r.id, NoAction).done(),
		people.define().identity(|r| r.id).default(|r| r.active, Bool.True).numeric(|r| r.balance, 30, 2).varchar(|r| r.nick, 12).default(|r| r.n, -1).default(|r| r.title, "untitled").unique(|r| r.email).index(|r| r.name).insert_type(people_new).done(),
	]

	## A row of app.tasks.
	AppTasks : { owner : I64, seq : I32, title : Str }

	## An insert into app.tasks.
	NewAppTasks : { owner : I64, seq : I32, title ?: Str }

	## A row of badges.
	Badges := { id : Sql.GeneratedOf(DuckSchema.Badges, I32), label : Str }.{
		parser_for : _
	}

	## A row of devices.
	Devices := { id : Sql.GeneratedOf(DuckSchema.Devices, Sql.Uuid), secret : Sql.Uuid, label : Try(Str, [Null]) }.{
		parser_for : _
	}

	## An insert into devices.
	NewDevices : { secret ?: Sql.Uuid, label ?: Str }

	## A row of notes.
	Notes : { person : Sql.Key(DuckSchema.People), seq : I32, body : Str }

	## A row of people.
	People := { id : Sql.Key(DuckSchema.People), active : Bool, email : Str, name : Str, mood : DuckSchema.Mood, balance : Sql.Numeric, big : Try(Dec, [Null]), tags : List(Str), f32 : F32, f64 : Try(F64, [Null]), at : Try(Postgres.Timestamptz, [Null]), key : Try(Sql.Uuid, [Null]), photo : Try(List(U8), [Null]), nick : Try(Str, [Null]), wallet : Try(U128, [Null]), day : Try(Sql.Date, [Null]), clock : Try(Sql.Time, [Null]), stamp : Try(Sql.Timestamp, [Null]), small : Try(I16, [Null]), n : I32, level : Try(U8, [Null]), title : Str }.{
		parser_for : _
	}

	## An insert into people.
	NewPeople : { active ?: Bool, email : Str, name : Str, mood : DuckSchema.Mood, balance : Sql.Numeric, big ?: Dec, tags : List(Str), f32 : F32, f64 ?: F64, at ?: Postgres.Timestamptz, key ?: Sql.Uuid, photo ?: List(U8), nick ?: Str, wallet ?: U128, day ?: Sql.Date, clock ?: Sql.Time, stamp ?: Sql.Timestamp, small ?: I16, n ?: I32, level ?: U8, title ?: Str }

	## The enum mood: one of its labels. `from_tag` and `tag` convert;
	## `==` is SQL's `=` in a lambda.
	Mood :: [Calm, Happy, Sad].{
		from_tag : [Calm, Happy, Sad] -> DuckSchema.Mood
		from_tag = |t| Mood.(t)

		tag : DuckSchema.Mood -> [Calm, Happy, Sad]
		tag = |Mood.(t)| t

		## The label.
		to_str : DuckSchema.Mood -> Str
		to_str = |Mood.(t)| match t {
			Calm => "Calm"
			Happy => "Happy"
			Sad => "Sad"
		}

		from_str : Str -> Try(DuckSchema.Mood, [NotALabel(Str)])
		from_str = |text| match text {
			"Calm" => Ok(Mood.(Calm))
			"Happy" => Ok(Mood.(Happy))
			"Sad" => Ok(Mood.(Sad))
			_ => Err(NotALabel(text))
		}

		is_eq : DuckSchema.Mood, DuckSchema.Mood -> Bool
		is_eq = |Mood.(a), Mood.(b)| a == b

		encoder_for : Sql.BindFormat -> (DuckSchema.Mood, List(U8) -> Try(List(U8), []))
		encoder_for = |_| |v, out| Sql.bind_text(v.to_str(), out)

		parser_for : encoding -> (state -> Try({ value : DuckSchema.Mood, rest : state }, err))
			where [encoding.parse_str : encoding, state -> Try({ value : Str, rest : state }, err), encoding.invalid_value : encoding, state -> err]
		parser_for = |encoding| |state| {
			got = encoding.parse_str(state)?
			match DuckSchema.Mood.from_str(got.value) {
				Ok(v) => Ok({ value: v, rest: got.rest })
				Err(_) => Err(encoding.invalid_value(state))
			}
		}
	}
}

DuckSchemaDialect :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| DuckSchema.config
}

mood_type : Code.Proxy(DuckSchema.Mood)
mood_type = Code.proxy()
