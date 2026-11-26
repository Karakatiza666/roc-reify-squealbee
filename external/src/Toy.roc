## A toy dialect written outside the package (05 §7.1, 03 R54): SQLite's
## spelling with named placeholders (`:p1`), a smaller parameter limit, and
## its own transaction statements. Its `Spec` fills every required field,
## every `Adapter` field and every `Migrations` field (03 R110), including
## how a migration changes a table (`alter`) and which catalog `verify!`
## reads (`catalog`, SQLite's reader). SQLite runs its SQL, so the engine
## tests check it.
##
## A dialect needs: a `Spec`, a `Caps` alias, a database type, and a nominal
## type whose `sql_config` returns the config. The package has no list of
## dialects.
import sql.Sql
import sql.Dialect
import sql.Sqlite

Toy :: {}.{

	## The capabilities of the toy dialect. `extra` adds a plugin's.
	Caps(extra) : { toy : {}, returning : {}, on_conflict : {}, savepoints : {}, ..extra }

	## The database type of an application with no plugins.
	Db(extra) : Sql.Db(Toy.Plain, Toy.Caps(extra))

	spec : Dialect.Spec
	spec = {
		name: "toy",
		quote_ident: Dialect.sql_ident,
		placeholder: |k| ":p${(k + 1).to_str()}",
		typed_placeholder: Bool.False,
		literal: Sqlite.literal,
		null_safe_eq: { same: "IS", not_same: "IS NOT" },
		compiler: Sqlite.compiler,
		adapter: {
			begin_atomic: "BEGIN IMMEDIATE",
			begin: Toy.begin,
			list_param: JsonArray,
			default_in_values: Bool.False,
			max_params: 999,
			# SQLite applies two upsert rows with one key in turn (03 R168).
			repeated_upsert_key: EachInTurn,
		},
		migrations: {
			transactional_ddl: Bool.True,
			alter: Rebuild,
			rebuild_outside: Sqlite.spec.migrations.rebuild_outside,
			drop_dependents: Bool.False,
			identity: Inline,
			lock: { poll: Err(None), in_tx: [] },
			catalog: Sqlite.catalog,
		},
		capabilities: ["toy", "returning", "on_conflict", "savepoints"],
		types: [],
		on_connect: ["PRAGMA foreign_keys = ON"],
		classify: Dialect.sqlite_classify,
	}

	## Every transaction is `BEGIN IMMEDIATE`; a read-only one is `BEGIN
	## DEFERRED` with `PRAGMA query_only` for its length.
	begin : Dialect.TxMode -> Try(Dialect.TxStart, Str)
	begin = |m|
		if m.read_only {
			Ok({ begin: "BEGIN DEFERRED", enter: ["PRAGMA query_only = ON"], leave: ["PRAGMA query_only = OFF"] })
		} else {
			Ok({ begin: "BEGIN IMMEDIATE", enter: [], leave: [] })
		}

	## The config of the toy dialect with these plugins. Call it in a
	## top-level constant, so that a plugin conflict stops the build.
	config : List(Dialect.Plugin) -> Sql.Config
	config = |plugins| Sql.config(Toy.spec, plugins)

	## The toy dialect with no plugins.
	Plain :: {}.{
		sql_config : {} -> Sql.Config
		sql_config = |{}| Toy.plain_config
	}

	plain_config : Sql.Config
	plain_config = Toy.config([])
}
