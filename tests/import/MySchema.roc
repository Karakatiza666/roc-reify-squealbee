# Written by `MigrateCli import` from the MySQL catalog (schemas: the
# session's). It is your code from now on: plan the first
# file from it, record it with `adopt`, and edit the items below by hand.
#
# Not written as it is in the database:
# - people: the unique key people_email_key is written `unique`, which the package names people_email_unique; rename it (ALTER TABLE .. RENAME INDEX) before a plan changes it
# - people: the check people_named is not written: CHECK (`title` <> _utf8mb4'')
# - people: the index people_lower_idx is not written: INDEX people_lower_idx ((lower(`email`)))
# - people: the index people_name_idx is written `index`, which the package names people_name_index; rename it (ALTER TABLE .. RENAME INDEX), or `verify!` reports both
import sql.Sql
import sql.Mysql
import sql.Postgres

MySchema :: [].{

	## The database type: MySQL with the database's own enum types.
	Db : Sql.Db(MySchemaDialect, Mysql.Caps({ native_types : {}, u128 : {} }))

	## The config: the native types (each an inline type of its columns).
	config : Sql.Config
	config = Mysql.config([Postgres.native_types([Mysql.enum_type(mood_type, ["Calm", "Happy", "Sad"], Code.prim(MySchema.Mood.is_eq)), Mysql.enum_type(state_type, ["todo", "in_progress"], Code.prim(MySchema.State.is_eq))], []), Mysql.u128])

	badges : Sql.Table(MySchema.Db, MySchema.Badges)
	badges = Sql.table("badges")

	devices : Sql.Table(MySchema.Db, MySchema.Devices)
	devices = Sql.table("devices")

	## Inserts into devices that leave out the columns the database fills.
	devices_new : Sql.Into(MySchema.Db, MySchema.Devices, MySchema.NewDevices)
	devices_new = devices.into()

	notes : Sql.Table(MySchema.Db, MySchema.Notes)
	notes = Sql.table("notes")

	people : Sql.Table(MySchema.Db, MySchema.People)
	people = Sql.table("people")

	## Inserts into people that leave out the columns the database fills.
	people_new : Sql.Into(MySchema.Db, MySchema.People, MySchema.NewPeople)
	people_new = people.into()

	## Every table, for `plan`, `verify!` and `adopt`.
	schema : List(Sql.Defined(MySchema.Db))
	schema = [
		badges.define().identity(|r| r.id).done(),
		devices.define().primary_key(|r| r.id).default_uuid(|r| r.id).default_uuid(|r| r.secret).insert_type(devices_new).done(),
		notes.define().primary_key(|r| (r.person, r.seq)).references(|r| r.person, people, |r| r.id, Cascade).done(),
		people.define().identity(|r| r.id).default(|r| r.active, Bool.True).varchar(|r| r.name, 40).numeric(|r| r.balance, 30, 2).varchar(|r| r.nick, 12).default(|r| r.n, -1).default(|r| r.title, "untitled").unique(|r| r.email).index(|r| r.name).insert_type(people_new).done(),
	]

	## A row of badges.
	Badges := { id : Sql.GeneratedOf(MySchema.Badges, I32), label : Str }.{
		parser_for : _
	}

	## A row of devices.
	Devices := { id : Sql.KeyOf(MySchema.Devices, Sql.Uuid), secret : Sql.Uuid, label : Try(Str, [Null]) }.{
		parser_for : _
	}

	## An insert into devices.
	NewDevices : { id ?: Sql.KeyOf(MySchema.Devices, Sql.Uuid), secret ?: Sql.Uuid, label ?: Str }

	## A row of notes.
	Notes : { person : Sql.Key(MySchema.People), seq : I32, body : Str }

	## A row of people.
	People := { id : Sql.Key(MySchema.People), active : Bool, email : Str, name : Str, mood : MySchema.Mood, state : Try(MySchema.State, [Null]), balance : Sql.Numeric, big : Try(Dec, [Null]), f32 : F32, f64 : Try(F64, [Null]), key : Try(Sql.Uuid, [Null]), photo : Try(List(U8), [Null]), nick : Try(Str, [Null]), wallet : Try(U128, [Null]), day : Try(Sql.Date, [Null]), clock : Try(Sql.Time, [Null]), stamp : Try(Sql.Timestamp, [Null]), small : Try(I16, [Null]), n : I32, level : Try(U8, [Null]), title : Str }.{
		parser_for : _
	}

	## An insert into people.
	NewPeople : { active ?: Bool, email : Str, name : Str, mood : MySchema.Mood, state ?: MySchema.State, balance : Sql.Numeric, big ?: Dec, f32 : F32, f64 ?: F64, key ?: Sql.Uuid, photo ?: List(U8), nick ?: Str, wallet ?: U128, day ?: Sql.Date, clock ?: Sql.Time, stamp ?: Sql.Timestamp, small ?: I16, n ?: I32, level ?: U8, title ?: Str }

	## The enum enum('Calm','Happy','Sad'): one of its labels. `from_tag` and `tag` convert;
	## `==` is SQL's `=` in a lambda.
	Mood :: [Calm, Happy, Sad].{
		from_tag : [Calm, Happy, Sad] -> MySchema.Mood
		from_tag = |t| Mood.(t)

		tag : MySchema.Mood -> [Calm, Happy, Sad]
		tag = |Mood.(t)| t

		## The label.
		to_str : MySchema.Mood -> Str
		to_str = |Mood.(t)| match t {
			Calm => "Calm"
			Happy => "Happy"
			Sad => "Sad"
		}

		from_str : Str -> Try(MySchema.Mood, [NotALabel(Str)])
		from_str = |text| match text {
			"Calm" => Ok(Mood.(Calm))
			"Happy" => Ok(Mood.(Happy))
			"Sad" => Ok(Mood.(Sad))
			_ => Err(NotALabel(text))
		}

		is_eq : MySchema.Mood, MySchema.Mood -> Bool
		is_eq = |Mood.(a), Mood.(b)| a == b

		encoder_for : Sql.BindFormat -> (MySchema.Mood, List(U8) -> Try(List(U8), []))
		encoder_for = |_| |v, out| Sql.bind_text(v.to_str(), out)

		parser_for : encoding -> (state -> Try({ value : MySchema.Mood, rest : state }, err))
			where [encoding.parse_str : encoding, state -> Try({ value : Str, rest : state }, err), encoding.invalid_value : encoding, state -> err]
		parser_for = |encoding| |state| {
			got = encoding.parse_str(state)?
			match MySchema.Mood.from_str(got.value) {
				Ok(v) => Ok({ value: v, rest: got.rest })
				Err(_) => Err(encoding.invalid_value(state))
			}
		}
	}

	## The enum enum('todo','in_progress'). A label is not a Roc tag name, so a value is its
	## label as text; `from_str` checks it.
	State :: Str.{

		## The labels, in the enum's order.
		labels : List(Str)
		labels = ["todo", "in_progress"]

		from_str : Str -> Try(MySchema.State, [NotALabel(Str)])
		from_str = |text| if (MySchema.State.labels.contains(text)) Ok(State.(text)) else Err(NotALabel(text))

		to_str : MySchema.State -> Str
		to_str = |State.(text)| text

		is_eq : MySchema.State, MySchema.State -> Bool
		is_eq = |a, b| a.to_str() == b.to_str()

		encoder_for : Sql.BindFormat -> (MySchema.State, List(U8) -> Try(List(U8), []))
		encoder_for = |_| |v, out| Sql.bind_text(v.to_str(), out)

		parser_for : encoding -> (state -> Try({ value : MySchema.State, rest : state }, err))
			where [encoding.parse_str : encoding, state -> Try({ value : Str, rest : state }, err), encoding.invalid_value : encoding, state -> err]
		parser_for = |encoding| |state| {
			got = encoding.parse_str(state)?
			match MySchema.State.from_str(got.value) {
				Ok(v) => Ok({ value: v, rest: got.rest })
				Err(_) => Err(encoding.invalid_value(state))
			}
		}
	}
}

MySchemaDialect :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| MySchema.config
}

mood_type : Code.Proxy(MySchema.Mood)
mood_type = Code.proxy()

state_type : Code.Proxy(MySchema.State)
state_type = Code.proxy()
