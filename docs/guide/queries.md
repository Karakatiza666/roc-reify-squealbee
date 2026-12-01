# Queries

A query is a chain of calls on a table handle. Each call takes a Roc lambda over the row. When the compiler builds your program, it reads each lambda, translates the chain to SQL for the dialect of the table's database type, and keeps only the finished SQL text. Run-time values become bound parameters.

<!-- snippet: docs/guide/snippets/queries.roc#read -->
```roc
## The run-time values (`min`, `n`) are captures of the lambdas, or the
## value of `limit`: each one becomes a bound parameter.
top_posts : I32, U64 -> Sql.Prepared(Pg, List({ title : Str, by : Str }))
top_posts = |min, n|
	Sql.from(posts)
		.join(authors, |p, a| p.author == a.id)
		.filter(|(p, _)| p.score >= min)
		.order_by(|(p, _)| p.score, Desc)
		.limit(n)
		.select(|(p, a)| { title: p.title, by: a.name })
		.ready()

```

| Call | What it does |
| --- | --- |
| `Sql.from(table)` | Starts a read |
| `filter(\|r\| ..)` | `WHERE`. `==` keeps Roc's meaning for absent values: two absent values are equal |
| `join`, `left_join`, `cross_join` | Joins. The join's lambda takes two rows; the lambdas after it take a tuple `(a, b)`. A `left_join` gives `Try(b, [Null])` for the absent side. `right_join` and `full_join` need the capability `right_join` (PostgreSQL; `Sqlite.right_join` for SQLite 3.39 and newer) |
| `order_by(\|r\| key, Asc)`, `order_by_nulls(.., NullsLast)` | `ORDER BY`. An absent key comes first when ascending, last when descending, on both engines |
| `limit(n)`, `offset(n)` | Bound parameters |
| `select(\|r\| { .. })` | The result type: a record, a tuple or one value |
| `group_by(\|r\| key).aggregate(\|key, rows\| { .. })`, `totals(\|rows\| ..)` | Aggregates: `rows.len()`, `rows.map(..).sum()`, `Sql.max_of`, `min_of`, `avg_of`, `count_distinct`, `keep_if`, `any` |
| `filter_with(\|s, r\| other.rows(s).any(..))` | Subqueries. `rows` needs the scope `s`, so a table of another database is a type error |
| `distinct()`, `distinct_on(\|r\| key, Asc)` | `SELECT DISTINCT`; `DISTINCT ON (key)`, one row for each key (see below) |
| `union`, `union_all`, `intersect`, `except` | Set operations |
| `ready()` | The finished statement: `Sql.Prepared(db, List(row))` |
| `ready_one()` | The first row, or `NotFound`: `Sql.Prepared(db, Try(row, [NotFound]))` (see below) |
| `ready_value()` | After `totals`: its one row, `Sql.Prepared(db, out)` |
| `ready_paged()` | The page and the number of all rows, `{ rows, total }`, as two statements |

`conn.run!(prepared)` sends it and decodes the rows into the Roc type.

## One row, one value: `ready_one`, `ready_value`

`ready_one()` ends any read (`Sql.from`, `select`, a set operation, `for_update`, and a dynamic statement) with its first row: `Ok(row)`, or `Err(NotFound)` when the read has no row. It adds `LIMIT 1` unless the chain has a `limit` of its own. More rows than one are not an error: the first one in the order of the query is the result. A filter on a unique key gives the row of that key; `order_by(..).ready_one()` gives the top row; without an order, the engine picks the row.

`ready_value()` ends a `totals`: an aggregate over every row gives exactly one row, also over no rows (`rows.len()` is 0), so the result has no `Try` and no list. After `group_by`, `select`, or a `filter`, `limit` or `offset` after `totals`, the read can give no row or several, and the build stops ([errors](errors.md)); use `ready_one()` there.

<!-- snippet: docs/guide/snippets/queries.roc#one -->
```roc
## One row by key: the row, or `NotFound`.
post : I64 -> Sql.Prepared(Pg, Try(Post, [NotFound]))
post = |id| Sql.from(posts).filter(|p| p.id == id).ready_one()

## The top row: the first one in the order of the query.
best_title : I64 -> Sql.Prepared(Pg, Try(Str, [NotFound]))
best_title = |author| Sql.from(posts).filter(|p| p.author == author).order_by(|p| p.score, Desc).select(|p| p.title).ready_one()

## One value: `totals` always gives one row.
post_count : I64 -> Sql.Prepared(Pg, U64)
post_count = |author| Sql.from(posts).filter(|p| p.author == author).totals(|rows| rows.len()).ready_value()

# `ready_one` adds `LIMIT 1`.
expect match post(7).to_sql() {
	Ok([step]) => step.sql.ends_with(" LIMIT 1")
	_ => Bool.False
}
```

Use these rather than `ready().map(|rows| ..)`: `Prepared.map` in a chain whose lambda captures a run-time value (`id` above) is refused with `cannot bind this captured value`, and the compiler points at the lambda that captures, not at the `map` ([errors](errors.md)).

## One row for each key: `distinct_on`

`distinct_on(|r| key, direction)` after `select` keeps one row for each value of `key` (a field of the result, or a record or tuple of fields). Absent values are one key. It needs the capability `distinct_on`, which PostgreSQL and DuckDB have; on SQLite, MySQL and SQL Server it is a type error.

PostgreSQL requires the `ORDER BY` to start with the `DISTINCT ON` expressions, so `distinct_on` writes `key` in `direction` at the front of the `ORDER BY`, before every sort key of the chain, also one given before it. An `order_by` after it decides which row each key keeps; without one, the engine keeps any row of the key.

<!-- snippet: docs/guide/snippets/queries.roc#distinct_on -->
```roc
## The latest post of each author: `DISTINCT ON (author)`, then the highest
## id first within each author. Needs `distinct_on` (PostgreSQL, DuckDB).
latest_per_author : Sql.Prepared(Pg, List(Post))
latest_per_author =
	Sql.from(posts)
		.select(|p| p)
		.distinct_on(|p| p.author, Asc)
		.order_by(|p| p.id, Desc)
		.ready()

# The `ORDER BY` starts with the key, as PostgreSQL requires.
expect match latest_per_author.to_sql() {
	Ok([step]) => step.sql.ends_with(" ORDER BY \"t1\".\"author\" ASC, \"t1\".\"id\" DESC")
	_ => Bool.False
}
```

On the other engines, the same rows come from a window function: number the rows of each key with `Sql.row_number` over a window partitioned by the key, read the query with `Sql.from_query`, and keep the rows numbered 1.

## Run-time values

Rule: a function that returns `Prepared`, `Clause`, `Order` or `Dynamic` takes its run-time values only as captures of its lambdas, or as the value of `limit` and `offset`. In `top_posts` above, `min` is a capture and `n` is the value of `limit`.

A run-time value given to the chain in another way (for example a sort direction given as an argument to `order_by` from outside a lambda) still compiles and gives the same SQL. But then the chain runs when the program runs, so the translator becomes part of the program: a larger binary and a slower build. For a sort direction known only at run time, use a dynamic statement: `Sql.Dynamic.order(key, Asc | Desc)`.

## Shared bases

When two statements start with the same joins and filters, write that base inside each chain. A base kept in a top-level value (or returned by a function) compiles, but it puts the translator in the program, as above (fork change F7: the cause is not known yet).

<!-- snippet: docs/guide/snippets/queries.roc#bases -->
```roc
## Two statements on the same base: write the base inside each chain.
by_author : I64 -> Sql.Prepared(Pg, List(Post))
by_author = |id| Sql.from(posts).filter(|p| p.author == id and p.score > 0).ready()

titles_by_author : I64 -> Sql.Prepared(Pg, List(Str))
titles_by_author = |id| Sql.from(posts).filter(|p| p.author == id and p.score > 0).select(|p| p.title).ready()

# Do not do this: a base in a top-level value compiles and gives the same SQL,
# but the translator becomes part of the program (a larger binary, a slower build).
#   visible = Sql.from(posts).filter(|p| p.score > 0)
#   titles = |id| visible.filter(|p| p.author == id).select(|p| p.title).ready()
```

## Dynamic statements

When the program decides at run time which filters a statement has (a search form), make each condition a value with `table.clause(|r| ..)` and each sort key with `table.order(|r| ..)`. The compiler translates each one; the program puts them together with `table.dynamic().filter(clause).order(key, Desc).limit(n).ready()`. `examples/tasks/Tasks.roc` (`list`) is a complete example.

A clause that captures a name bound by a `match` pattern is refused: write the clause in a helper function that takes the value as an argument.

## Types

See [types](types.md) for the column types and how they compare.
