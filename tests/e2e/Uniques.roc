import sql.Sql
import sql.Postgres
import sql.Sqlite
import sql.Duckdb
import sql.Mysql
import sql.Mssql

## Which key of the schema a unique violation names, on each engine (03
## R270, R271): `tests/e2e/uniques.roc` runs `run!` on SQLite, PostgreSQL,
## DuckDB, MySQL and SQL Server. A write that repeats a `unique`, a
## `unique_index`, a composite primary key and a composite `unique` (its
## columns in another order than the table's) fails with a `Unique` error
## that `Sql.unique_columns` maps to that key's table and columns; on DuckDB,
## which names no key (03 R137), by the columns its message names (R401).
Uniques :: [].{

	Pg : Postgres.Db({})

	Lite : Sqlite.Db({})

	Duck : Duckdb.Db({})

	My : Mysql.Db({})

	Ms : Mssql.Db({})

	Outcome : { name : Str, problem : Try({}, Str) }

	pg_schema : List(Sql.Defined(Uniques.Pg))
	pg_schema = [uq_person_def({}), uq_pair_def({})]

	lite_schema : List(Sql.Defined(Uniques.Lite))
	lite_schema = [uq_person_def({}), uq_pair_def({})]

	duck_schema : List(Sql.Defined(Uniques.Duck))
	duck_schema = [uq_person_def({}), uq_pair_def({})]

	my_schema : List(Sql.Defined(Uniques.My))
	my_schema = [uq_person_def({}), uq_pair_def({})]

	ms_schema : List(Sql.Defined(Uniques.Ms))
	ms_schema = [uq_person_def({}), uq_pair_def({})]

	## The checks on `conn`, whose database does not have the tables: they
	## are made with `Sql.create`. `keyed` is false on an engine that names no
	## key. The result is the number of checks that failed.
	run! : Sql.Conn(Sql.Db(d, c)), List(Sql.Defined(Sql.Db(d, c))), Bool, (Uniques.Outcome => {}) => U64 where [d.Sql.Dialect]
	run! = |conn, schema, keyed, report!| {
		key! = |write| match conn.run!(write) {
			Ok(_) => Err(NotInSchema("the write did not fail"))
			Err(Db(e)) => Sql.unique_columns(schema, e)
		}
		want = |table, columns| if (keyed) Ok({ table, columns }) else Err(Unnamed)
		made = conn.run!(Sql.create(schema)).map_ok(|_| {}).map_err(Str.inspect)
		first = conn.run!(uq_add_person("ann@example.com", "B-1")).map_ok(|_| {}).map_err(Str.inspect)
		pair = conn.run!(uq_add_pair(1, 2, "p", "q")).map_ok(|_| {}).map_err(Str.inspect)
		outcomes = [
			equal("unique keys: the tables are made, and the first rows written", (made, first, pair), (Ok({}), Ok({}), Ok({}))),
			equal("unique keys: a repeated email names uq_people (email), a `unique`", key!(uq_add_person("ann@example.com", "B-2")), want("uq_people", ["email"])),
			equal("unique keys: a repeated badge names uq_people (badge), a `unique_index`", key!(uq_add_person("bob@example.com", "B-1")), want("uq_people", ["badge"])),
			equal("unique keys: a repeated (a, b) names uq_pairs (a, b), the primary key", key!(uq_add_pair(1, 2, "r", "s")), want("uq_pairs", ["a", "b"])),
			equal("unique keys: a repeated (y, x) names uq_pairs (y, x), a composite `unique`", key!(uq_add_pair(3, 4, "p", "q")), want("uq_pairs", ["y", "x"])),
		]
		var $failed = 0
		for o in outcomes {
			report!(o)
			if o.problem.is_err() {
				$failed = $failed + 1
			}
		}
		$failed
	}
}

equal : Str, a, a -> Uniques.Outcome where [a.is_eq : a, a -> Bool]
equal = |name, got, want| { name, problem: if (got == want) Ok({}) else Err("got ${Str.inspect(got)}, want ${Str.inspect(want)}") }

UqPerson : { id : I64, email : Str, badge ?: Str }

NewUqPerson : { email : Str, badge ?: Str }

UqPair : { a : I64, b : I64, x : Str, y : Str }

uq_people : {} -> Sql.Table(db, UqPerson, NewUqPerson)
uq_people = |{}| Sql.table("uq_people")

uq_pairs : {} -> Sql.Table(db, UqPair, UqPair)
uq_pairs = |{}| Sql.table("uq_pairs")

uq_person_def = |{}| uq_people({}).define().identity(|p| p.id).unique(|p| p.email).unique_index(|p| p.?badge).done()

uq_pair_def = |{}| uq_pairs({}).define().primary_key(|p| (p.a, p.b)).unique(|p| (p.y, p.x)).done()

uq_add_person : Str, Str -> Sql.Prepared(Sql.Db(d, c), Sql.Written) where [d.Sql.Dialect]
uq_add_person = |email, badge| Sql.insert(uq_people({}), { email, badge }).ready()

uq_add_pair : I64, I64, Str, Str -> Sql.Prepared(Sql.Db(d, c), Sql.Written) where [d.Sql.Dialect]
uq_add_pair = |a, b, x, y| Sql.insert(uq_pairs({}), { a, b, x, y }).ready()
