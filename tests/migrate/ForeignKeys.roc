import sql.Sql
import sql.Schema
import sql.Postgres
import sql.Sqlite
import sql.Duckdb
import sql.Mysql
import sql.Mssql

## A foreign key's options (27 K6) through four schema versions, planned on
## each dialect by tests/migrate/main.roc (the golden file
## tests/expected/migrate_plans.txt):
## 1. the key with `references`
## 2. `on_update`
## 3. a name of its own
## 4. deferred to `COMMIT`
##
## A dialect without an option keeps the default in its versions. DuckDB
## deletes and updates with `NO ACTION`, and writes `RESTRICT` so. Only
## PostgreSQL and SQLite defer. The checks of `done()` and of the schema
## list on the options are the expects at the end.
ForeignKeys :: [].{

	## What the versions of a dialect give `on_delete`, `on_update` and `deferrable`.
	Options : { on_delete : [NoAction, Restrict, Cascade, SetNull, SetDefault], on_update : [NoAction, Restrict, Cascade, SetNull, SetDefault], deferrable : [NotDeferrable, Deferrable, InitiallyDeferred] }

	pg : List(List(Sql.Defined(Postgres.Db({}))))
	pg = versions({ on_delete: Cascade, on_update: Cascade, deferrable: InitiallyDeferred })

	lite : List(List(Sql.Defined(Sqlite.Db({}))))
	lite = versions({ on_delete: Cascade, on_update: Cascade, deferrable: InitiallyDeferred })

	duck : List(List(Sql.Defined(Duckdb.Db({}))))
	duck = versions({ on_delete: NoAction, on_update: Restrict, deferrable: NotDeferrable })

	my : List(List(Sql.Defined(Mysql.Db({}))))
	my = versions({ on_delete: Cascade, on_update: Cascade, deferrable: NotDeferrable })

	ms : List(List(Sql.Defined(Mssql.Db({}))))
	ms = versions({ on_delete: Cascade, on_update: Cascade, deferrable: NotDeferrable })

	## The names of the plans to the versions.
	names : List(Str)
	names = ["0001_fk", "0002_fk_on_update", "0003_fk_name", "0004_fk_deferred"]
}

Parent : { id : I64, name : Str }

Child : { id : I64, parent : I64, note : Str }

parents : {} -> Sql.Table(db, Parent)
parents = |{}| Sql.table("fk_parents")

children : {} -> Sql.Table(db, Child)
children = |{}| Sql.table("fk_children")

parent_def = |{}| parents({}).define().identity(|p| p.id).done()

versions = |o| [
	[parent_def({}), children({}).define().identity(|c| c.id).references(|c| c.parent, parents({}), |p| p.id, o.on_delete).done()],
	[parent_def({}), children({}).define().identity(|c| c.id).references_with(|c| c.parent, parents({}), |p| p.id, { on_delete: o.on_delete, on_update: o.on_update }).done()],
	[parent_def({}), children({}).define().identity(|c| c.id).references_with(|c| c.parent, parents({}), |p| p.id, { on_delete: o.on_delete, on_update: o.on_update, name: "fk_children_parent_link" }).done()],
	[parent_def({}), children({}).define().identity(|c| c.id).references_with(|c| c.parent, parents({}), |p| p.id, { on_delete: o.on_delete, on_update: o.on_update, deferrable: o.deferrable, name: "fk_children_parent_link" }).done()],
]

# ------------------------------------------------------------- the checks

child_row : Code.Proxy(Child)
child_row = Code.proxy()

## A definition of the table `table` of `schema` with the row `Child`,
## with these foreign keys and checks, checked for PostgreSQL.
defined_as : Str, Str, List(Schema.Ref), List(Str) -> Try(Schema.Table, Str)
defined_as = |schema, table, refs, checks| {
	draft = { ..Schema.draft(schema, table, Code.ty_of(child_row)), identity: ["id"], refs, checks: checks.map(|name| { name, test: Literal(Bool(Bool.True)) }) }
	Schema.table(draft, [], Postgres.spec, [])
}

## `fk_children` (`defined_as`).
defined : Str, List(Schema.Ref), List(Str) -> Try(Schema.Table, Str)
defined = |schema, refs, checks| defined_as(schema, "fk_children", refs, checks)

## A foreign key from `fk_children.parent` to `fk_parents.id` (of `schema`).
fk : Str -> Schema.Ref
fk = |schema| { columns: ["parent"], types: [I64], schema, table: "fk_parents", ref_columns: ["id"], ref_types: [I64], on_delete: NoAction, on_update: NoAction, deferrable: NotDeferrable, name: "" }

## The error of a definition, or "" when it is checked.
refusal : Try(Schema.Table, Str) -> Str
refusal = |t| match t {
	Ok(_) => ""
	Err(why) => why
}

# `SetNull` on update needs a nullable column, as on delete.
expect refusal(defined("", [{ ..fk(""), on_update: SetNull }], [])) == "the foreign key on `parent` sets it to NULL on update, but the column is NOT NULL"
expect refusal(defined("", [{ ..fk(""), on_update: Cascade, deferrable: InitiallyDeferred }], [])) == ""

# A name of its own: 1 to 63 letters, digits and `_`.
expect refusal(defined("", [{ ..fk(""), name: Str.repeat("n", 63) }], [])) == ""
expect refusal(defined("", [{ ..fk(""), name: Str.repeat("n", 64) }], [])) == "the foreign key name `${Str.repeat("n", 64)}` is not 1 to 63 letters, digits and `_`, a name that every dialect takes as it is"
expect refusal(defined("", [{ ..fk(""), name: "child-parent" }], [])).starts_with("the foreign key name `child-parent` is not 1 to 63")
expect refusal(defined("", [{ ..fk(""), name: "Link_2" }], [])) == ""

# The name is unique among the table's constraints and indexes: another
# foreign key's (the package's name too), a check's, the primary key's.
expect refusal(defined("", [fk(""), { ..fk(""), name: "fk_children_parent_fkey" }], [])) == "two constraints or indexes of the table have the name `fk_children_parent_fkey`; give the foreign key another `name` (`Def.references_with`)"
expect refusal(defined("", [{ ..fk(""), name: "same" }], ["same"])).starts_with("two constraints or indexes of the table have the name `same`")
expect refusal(defined("", [{ ..fk(""), name: "fk_children_pkey" }], [])).starts_with("two constraints or indexes of the table have the name `fk_children_pkey`")

## The schema list of `fk_parents` and two tables with the row `Child`,
## `fk_children` of `schema` and `fk_other` of `other_schema`, whose
## foreign keys have the name `name`.
listed : Str, Str, Str -> Str
listed = |schema, other_schema, name| {
	parent_draft : Schema.Draft
	parent_draft = { ..Schema.draft("", "fk_parents", Code.ty_of(parent_row)), identity: ["id"] }
	ref = { ..fk(""), name }
	tables = [Schema.table(parent_draft, [], Postgres.spec, []), defined(schema, [ref], []), defined_as(other_schema, "fk_other", [ref], [])]
	match tables {
		[Ok(a), Ok(b), Ok(c)] =>
			match Schema.text([a, b, c]) {
				Ok(_) => ""
				Err(why) => why
			}
		_ => "a definition is refused"
	}
}

parent_row : Code.Proxy(Parent)
parent_row = Code.proxy()

# The name is unique in its schema (MySQL, SQL Server): two tables of one
# schema refuse it, of two schemas take it.
expect listed("", "", "link") == "the tables `fk_children` and `fk_other` both have a constraint or index named `link`; a foreign key's name is unique in its schema (MySQL, SQL Server): give it another `name` (`Def.references_with`)"
expect listed("app", "app", "link").starts_with("the tables `app.fk_children` and `app.fk_other` both have")
expect listed("app", "audit", "link") == "" and listed("", "", "") == ""
