# The module of kp14: nominal rows nested in a module, in the shape the import
# tool writes (`Schema :: [].{ People := .. }`, 26 R526), with typed keys,
# a text key, a foreign key to the row's own table, and an insert type.
import sql.Sql
import sql.Postgres

KpSchema :: [].{

	Db : Postgres.Db({})

	countries : Sql.Table(KpSchema.Db, KpSchema.Countries)
	countries = Sql.table("countries")

	people : Sql.Table(KpSchema.Db, KpSchema.People)
	people = Sql.table("people")

	## Inserts into people that leave out the columns the database fills.
	people_new : Sql.Into(KpSchema.Db, KpSchema.People, KpSchema.NewPeople)
	people_new = people.into()

	notes : Sql.Table(KpSchema.Db, KpSchema.Notes)
	notes = Sql.table("notes")

	schema : List(Sql.Defined(KpSchema.Db))
	schema = [
		countries.define().primary_key(|r| r.code).done(),
		people.define().identity(|r| r.id).default(|r| r.active, Bool.True).references(|r| r.country, countries, |r| r.code, NoAction).references(|r| r.mentor, people, |r| r.id, SetNull).insert_type(people_new).done(),
		notes.define().primary_key(|r| (r.person, r.seq)).references(|r| r.person, people, |r| r.id, Cascade).done(),
	]

	## A row of countries.
	Countries := { code : Sql.KeyOf(KpSchema.Countries, Str), name : Str }.{
		parser_for : _
	}

	## A row of people.
	People := { id : Sql.Key(KpSchema.People), name : Str, active : Bool, score : I64, country : Sql.KeyOf(KpSchema.Countries, Str), mentor : Try(Sql.Key(KpSchema.People), [Null]) }.{
		parser_for : _
	}

	## An insert into people.
	NewPeople : { name : Str, active ?: Bool, score : I64, country : Sql.KeyOf(KpSchema.Countries, Str), mentor ?: Sql.Key(KpSchema.People) }

	## A row of notes: a composite key, so an alias, with a typed foreign key.
	Notes : { person : Sql.Key(KpSchema.People), seq : I32, body : Str }
}
