# `Sql.Unchecked` (05 §2.2, §3.13): the text of an unchecked statement on each
# of the five dialects, with each value as the dialect's own placeholder and
# its value in the parameters, never in the text; the result columns that the
# request names; and how `then` rebases the values of two statements.
# Run: roc test tests/types/unchecked.roc
app [] { sql: "../../src/main.roc" }

import sql.Sql
import sql.Postgres
import sql.Sqlite
import sql.Duckdb
import sql.Mysql
import sql.Mssql

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Duck : Duckdb.Db({})

My : Mysql.Db({})

Ms : Mssql.Db({})

Person : { id : I64, name : Str }

## The texts and the parameters of each step.
shown : Sql.Prepared(db, out) -> Try(List(Str), [Db(Sql.Error)])
shown = |p| p.to_sql().map_ok(|steps| steps.map(|s| s.sql))

columns : Sql.Prepared(db, out) -> Try(List(List(Str)), [Db(Sql.Error)])
columns = |p| p.to_sql().map_ok(|steps| steps.map(|s| s.columns))

## A name that holds a quote: it is a parameter, so the text never holds it.
name = "O'Brien"

pg_people : Sql.Prepared(Pg, List(Person))
pg_people = Sql.Unchecked.query("SELECT id, name FROM people WHERE age >= ${Int(18)} AND name <> ${Text(name)}")

lite_people : Sql.Prepared(Lite, List(Person))
lite_people = Sql.Unchecked.query("SELECT id, name FROM people WHERE age >= ${Int(18)} AND name <> ${Text(name)}")

duck_people : Sql.Prepared(Duck, List(Person))
duck_people = Sql.Unchecked.query("SELECT id, name FROM people WHERE age >= ${Int(18)} AND name <> ${Text(name)}")

my_people : Sql.Prepared(My, List(Person))
my_people = Sql.Unchecked.query("SELECT id, name FROM people WHERE age >= ${Int(18)} AND name <> ${Text(name)}")

ms_people : Sql.Prepared(Ms, List(Person))
ms_people = Sql.Unchecked.query("SELECT id, name FROM people WHERE age >= ${Int(18)} AND name <> ${Text(name)}")

expect shown(pg_people) == Ok(["SELECT id, name FROM people WHERE age >= $1 AND name <> $2"])
expect shown(lite_people) == Ok(["SELECT id, name FROM people WHERE age >= ?1 AND name <> ?2"])
expect shown(duck_people) == Ok(["SELECT id, name FROM people WHERE age >= $1 AND name <> $2"])
expect shown(my_people) == Ok(["SELECT id, name FROM people WHERE age >= ? AND name <> ?"])
expect shown(ms_people) == Ok(["SELECT id, name FROM people WHERE age >= @p1 AND name <> @p2"])

expect pg_people.params() == Ok([[Int(18), Text("O'Brien")]])
expect lite_people.params() == Ok([[Int(18), Text("O'Brien")]])
expect duck_people.params() == Ok([[Int(18), Text("O'Brien")]])
expect my_people.params() == Ok([[Int(18), Text("O'Brien")]])
expect ms_people.params() == Ok([[Int(18), Text("O'Brien")]])

# The request names the record's fields, so it returns rows.
expect columns(pg_people) == Ok([["id", "name"]])

# A literal with no value; a statement with no rows names no columns.
vacuum : Sql.Prepared(Lite, Sql.Written)
vacuum = Sql.Unchecked.execute("VACUUM")

expect shown(vacuum) == Ok(["VACUUM"])
expect columns(vacuum) == Ok([[]])
expect vacuum.params() == Ok([[]])

# The pieces form, for text that the program builds: each `Value` is a
# placeholder; every kind of value binds as itself.
kinds : Sql.Prepared(Ms, Sql.Written)
kinds = Sql.Unchecked.execute(
	Sql.Unchecked.pieces([
		Text("UPDATE ${"t"} SET a = "),
		Value(Null),
		Text(", b = "),
		Value(Bool(Bool.True)),
		Text(", c = "),
		Value(Real(1.5)),
		Text(", d = "),
		Value(Bytes([0, 255])),
		Text(" WHERE e = "),
		Value(Typed({ type_name: "DATE", text: "2024-01-31" })),
	]),
)

expect shown(kinds) == Ok(["UPDATE t SET a = @p1, b = @p2, c = @p3, d = @p4 WHERE e = @p5"])
expect kinds.params() == Ok([[Null, Bool(Bool.True), Real(1.5), Bytes([0, 255]), Text("2024-01-31")]])

# A value right at the start and at the end of a literal.
edges : Sql.Prepared(Pg, List({ value : I64 }))
edges = Sql.Unchecked.query("${Int(1)}${Int(2)} x ${Int(3)}")

expect shown(edges) == Ok(["$1$2 x $3"])
expect edges.params() == Ok([[Int(1), Int(2), Int(3)]])

# Two statements in one request: each keeps its own numbering and values.
both : Sql.Prepared(Pg, (List(Person), Sql.Written))
both = pg_people.then(Sql.Unchecked.execute("DELETE FROM people WHERE id = ${Int(7)}"))

expect shown(both) == Ok(["SELECT id, name FROM people WHERE age >= $1 AND name <> $2", "DELETE FROM people WHERE id = $1"])
expect both.params() == Ok([[Int(18), Text("O'Brien")], [Int(7)]])

# A float that has no SQL value is a `Bind` error, as a captured one is.
nan : Sql.Prepared(Lite, Sql.Written)
nan = Sql.Unchecked.execute("UPDATE t SET f = ${Real(0.0 / 0.0)}")

expect nan.params().is_err()

main! = |_args| Ok({})
