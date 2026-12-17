# Written by `MigrateCli import` from the PostgreSQL catalog (schemas: the
# session's, app). It is your code from now on: plan the first
# file from it, record it with `adopt`, and edit the items below by hand.
#
# Not written as it is in the database:
# - people.mood: the default 'Calm'::mood is not a literal; not written
# - people.joined: the default now() is not a literal; not written
# - people: the unique key people_email_key is written `unique`, which the package names people_email_unique; rename it (ALTER TABLE .. RENAME CONSTRAINT) before a plan changes it
# - people: the check people_name_check is not written: CHECK (((name)::text <> ''::text))
# - people: the index people_email_lower_idx is not written: CREATE INDEX people_email_lower_idx ON public.people USING btree (lower(email))
# - people: the index people_name_idx is written `index`, which the package names people_name_index; rename it (ALTER INDEX .. RENAME TO), or `verify!` reports both
import sql.Sql
import sql.Postgres

Schema :: [].{

	## The database type: PostgreSQL with the database's own enum and domain types.
	Db : Sql.Db(SchemaDialect, Postgres.Caps({ native_types : {}, u128 : {} }))

	## The config: the native types and the statements that make them (`Sql.setup`).
	config : Sql.Config
	config = Postgres.config([Postgres.native_types([Postgres.native_type(app_task_state_type, "app.task_state", Code.prim(Schema.AppTaskState.is_eq)), Postgres.native_type(mood_type, "mood", Code.prim(Schema.Mood.is_eq)), Postgres.native_type(positive_int_type, "positive_int", Code.prim(Schema.PositiveInt.is_eq))], ["CREATE SCHEMA IF NOT EXISTS \"app\"", "DO \$\$ BEGIN CREATE TYPE app.task_state AS ENUM ('todo', 'in_progress', 'done'); EXCEPTION WHEN duplicate_object THEN NULL; END \$\$", "DO \$\$ BEGIN CREATE TYPE mood AS ENUM ('Calm', 'Happy', 'Sad'); EXCEPTION WHEN duplicate_object THEN NULL; END \$\$", "DO \$\$ BEGIN CREATE DOMAIN positive_int AS integer CONSTRAINT \"positive_int_check\" CHECK ((VALUE > 0)); EXCEPTION WHEN duplicate_object THEN NULL; END \$\$"]), Postgres.u128])

	badges : Sql.Table(Schema.Db, Schema.Badges)
	badges = Sql.table("badges")

	devices : Sql.Table(Schema.Db, Schema.Devices)
	devices = Sql.table("devices")

	## Inserts into devices that leave out the columns the database fills.
	devices_new : Sql.Into(Schema.Db, Schema.Devices, Schema.NewDevices)
	devices_new = devices.into()

	people : Sql.Table(Schema.Db, Schema.People)
	people = Sql.table("people")

	## Inserts into people that leave out the columns the database fills.
	people_new : Sql.Into(Schema.Db, Schema.People, Schema.NewPeople)
	people_new = people.into()

	app_tasks : Sql.Table(Schema.Db, Schema.AppTasks)
	app_tasks = Sql.table_in("app", "tasks")

	## Inserts into app.tasks that leave out the columns the database fills.
	app_tasks_new : Sql.Into(Schema.Db, Schema.AppTasks, Schema.NewAppTasks)
	app_tasks_new = app_tasks.into()

	## Every table, for `plan`, `verify!` and `adopt`.
	schema : List(Sql.Defined(Schema.Db))
	schema = [
		badges.define().identity(|r| r.id).done(),
		devices.define().identity(|r| r.id).default_uuid(|r| r.secret).insert_type(devices_new).done(),
		people.define().identity(|r| r.id).varchar(|r| r.name, 40).varchar(|r| r.nick, 12).numeric(|r| r.balance, 30, 2).default(|r| r.active, Bool.True).unique(|r| r.email).index(|r| r.name).insert_type(people_new).done(),
		app_tasks.define().primary_key(|r| (r.owner, r.seq)).default(|r| r.title, "untitled").references(|r| r.owner, people, |r| r.id, Cascade).insert_type(app_tasks_new).done(),
	]

	## A row of badges.
	Badges := { id : Sql.GeneratedOf(Schema.Badges, I32), label : Str }.{
		parser_for : _
	}

	## A row of devices.
	Devices := { id : Sql.GeneratedOf(Schema.Devices, Sql.Uuid), secret : Sql.Uuid, label : Try(Str, [Null]) }.{
		parser_for : _
	}

	## An insert into devices.
	NewDevices : { secret ?: Sql.Uuid, label ?: Str }

	## A row of people.
	People := { id : Sql.Key(Schema.People), email : Str, name : Str, nick : Try(Str, [Null]), wallet : Try(U128, [Null]), mood : Schema.Mood, age : Try(Schema.PositiveInt, [Null]), balance : Sql.Numeric, tags : List(Str), active : Bool, joined : Postgres.Timestamptz }.{
		parser_for : _
	}

	## An insert into people.
	NewPeople : { email : Str, name : Str, nick ?: Str, wallet ?: U128, mood : Schema.Mood, age ?: Schema.PositiveInt, balance : Sql.Numeric, tags : List(Str), active ?: Bool, joined : Postgres.Timestamptz }

	## A row of app.tasks.
	AppTasks : { owner : Sql.Key(Schema.People), seq : I32, state : Schema.AppTaskState, title : Str, due : Try(Sql.Date, [Null]) }

	## An insert into app.tasks.
	NewAppTasks : { owner : Sql.Key(Schema.People), seq : I32, state : Schema.AppTaskState, title ?: Str, due ?: Sql.Date }

	## The enum app.task_state. A label is not a Roc tag name, so a value is its
	## label as text; `from_str` checks it.
	AppTaskState :: Str.{

		## The labels, in the enum's order.
		labels : List(Str)
		labels = ["todo", "in_progress", "done"]

		from_str : Str -> Try(Schema.AppTaskState, [NotALabel(Str)])
		from_str = |text| if (Schema.AppTaskState.labels.contains(text)) Ok(AppTaskState.(text)) else Err(NotALabel(text))

		to_str : Schema.AppTaskState -> Str
		to_str = |AppTaskState.(text)| text

		is_eq : Schema.AppTaskState, Schema.AppTaskState -> Bool
		is_eq = |a, b| a.to_str() == b.to_str()

		encoder_for : Sql.BindFormat -> (Schema.AppTaskState, List(U8) -> Try(List(U8), []))
		encoder_for = |_| |v, out| Sql.bind_text(v.to_str(), out)

		parser_for : encoding -> (state -> Try({ value : Schema.AppTaskState, rest : state }, err))
			where [encoding.parse_str : encoding, state -> Try({ value : Str, rest : state }, err), encoding.invalid_value : encoding, state -> err]
		parser_for = |encoding| |state| {
			got = encoding.parse_str(state)?
			match Schema.AppTaskState.from_str(got.value) {
				Ok(v) => Ok({ value: v, rest: got.rest })
				Err(_) => Err(encoding.invalid_value(state))
			}
		}
	}

	## The enum mood: one of its labels. `from_tag` and `tag` convert;
	## `==` is SQL's `=` in a lambda.
	Mood :: [Calm, Happy, Sad].{
		from_tag : [Calm, Happy, Sad] -> Schema.Mood
		from_tag = |t| Mood.(t)

		tag : Schema.Mood -> [Calm, Happy, Sad]
		tag = |Mood.(t)| t

		## The label.
		to_str : Schema.Mood -> Str
		to_str = |Mood.(t)| match t {
			Calm => "Calm"
			Happy => "Happy"
			Sad => "Sad"
		}

		from_str : Str -> Try(Schema.Mood, [NotALabel(Str)])
		from_str = |text| match text {
			"Calm" => Ok(Mood.(Calm))
			"Happy" => Ok(Mood.(Happy))
			"Sad" => Ok(Mood.(Sad))
			_ => Err(NotALabel(text))
		}

		is_eq : Schema.Mood, Schema.Mood -> Bool
		is_eq = |Mood.(a), Mood.(b)| a == b

		encoder_for : Sql.BindFormat -> (Schema.Mood, List(U8) -> Try(List(U8), []))
		encoder_for = |_| |v, out| Sql.bind_text(v.to_str(), out)

		parser_for : encoding -> (state -> Try({ value : Schema.Mood, rest : state }, err))
			where [encoding.parse_str : encoding, state -> Try({ value : Str, rest : state }, err), encoding.invalid_value : encoding, state -> err]
		parser_for = |encoding| |state| {
			got = encoding.parse_str(state)?
			match Schema.Mood.from_str(got.value) {
				Ok(v) => Ok({ value: v, rest: got.rest })
				Err(_) => Err(encoding.invalid_value(state))
			}
		}
	}

	## The domain positive_int over integer. `from_value` and `value` convert;
	## `==` is SQL's `=` in a lambda.
	PositiveInt :: I32.{
		from_value : I32 -> Schema.PositiveInt
		from_value = |v| PositiveInt.(v)

		value : Schema.PositiveInt -> I32
		value = |PositiveInt.(v)| v

		## The value as PostgreSQL reads it.
		to_str : Schema.PositiveInt -> Str
		to_str = |PositiveInt.(v)| v.to_str()

		is_eq : Schema.PositiveInt, Schema.PositiveInt -> Bool
		is_eq = |PositiveInt.(a), PositiveInt.(b)| a == b

		encoder_for : Sql.BindFormat -> (Schema.PositiveInt, List(U8) -> Try(List(U8), []))
		encoder_for = |_| |v, out| Sql.bind_text(v.to_str(), out)

		parser_for : encoding -> (state -> Try({ value : Schema.PositiveInt, rest : state }, err))
			where [encoding.parse_i32 : encoding, state -> Try({ value : I32, rest : state }, err)]
		parser_for = |encoding| |state| {
			got = encoding.parse_i32(state)?
			Ok({ value: PositiveInt.(got.value), rest: got.rest })
		}
	}
}

SchemaDialect :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| Schema.config
}

app_task_state_type : Code.Proxy(Schema.AppTaskState)
app_task_state_type = Code.proxy()

mood_type : Code.Proxy(Schema.Mood)
mood_type = Code.proxy()

positive_int_type : Code.Proxy(Schema.PositiveInt)
positive_int_type = Code.proxy()
