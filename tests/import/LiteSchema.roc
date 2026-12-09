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

	## The database type.
	Db : Sqlite.Db({})

	notes : Sql.Table(LiteSchema.Db, LiteSchema.Notes)
	notes = Sql.table("notes")

	people : Sql.Table(LiteSchema.Db, LiteSchema.People)
	people = Sql.table("people")

	## Inserts into people that leave out the columns the database fills.
	people_new : Sql.Into(LiteSchema.Db, LiteSchema.People, LiteSchema.NewPeople)
	people_new = people.into()

	## Every table, for `plan`, `verify!` and `adopt`.
	schema : List(Sql.Defined(LiteSchema.Db))
	schema = [
		notes.define().primary_key(|r| (r.person, r.seq)).unique(|r| r.code).references(|r| r.person, people, |r| r.id, Cascade).done(),
		people.define().identity(|r| r.id).default(|r| r.active, Bool.True).default(|r| r.title, "untitled").default(|r| r.n, -1).unique(|r| r.email).index(|r| r.name).insert_type(people_new).done(),
	]

	## A row of notes.
	Notes : { person : Sql.Key(LiteSchema.People), seq : I64, body : Str, code : Str }

	## A row of people.
	People := { id : Sql.Key(LiteSchema.People), active : Bool, email : Str, name : Str, score : I32, level : Try(U8, [Null]), height : Try(F64, [Null]), photo : Try(List(U8), [Null]), title : Str, n : I64 }.{
		parser_for : _
	}

	## An insert into people.
	NewPeople : { active ?: Bool, email : Str, name : Str, score : I32, level ?: U8, height ?: F64, photo ?: List(U8), title ?: Str, n ?: I64 }
}
