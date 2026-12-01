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
| `filter_with(\|s, r\| other.rows(s).any(..))` | Subqueries. `rows` needs the scope `s`, so a table of another database is a type error. The scope also reads the database clock: `Sql.now(s)` (below) |
| `s.contains(t)`, `with_ascii_lowercased()`, `with_ascii_uppercased()`, `caseless_ascii_equals(t)` | Text search on every dialect; never `LIKE` (below) |
| `distinct()`, `distinct_on(\|r\| key, Asc)` | `SELECT DISTINCT`; `DISTINCT ON (key)`, one row for each key (see below) |
| `union`, `union_all`, `intersect`, `except` | Set operations |
| `ready()` | The finished statement: `Sql.Prepared(db, List(row))` |
| `ready_paged()` | The page and the number of all rows, `{ rows, total }`, as two statements |

`conn.run!(prepared)` sends it and decodes the rows into the Roc type.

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

## The database clock

`Sql.now(s)` is the database's clock, in UTC, as a `Sql.Timestamp`: the time the statement started (on PostgreSQL and DuckDB, the time its transaction started). It needs the scope `s`, so it is read in a lambda that gets one: `filter_with`, `select_with`, `clause_with` and `update_with` (an `update` whose two lambdas get the scope too). `Def.default_now(|r| r.column)` makes the clock a column's default: an insert that leaves the column out (a `?:` field of the insert type) gets the time of the insert.

<!-- snippet: docs/guide/snippets/queries.roc#clock -->
```roc
## `at` and `seen` take the database clock when an insert leaves them out.
event_def : Sql.Defined(Pg)
event_def = events.define().identity(|e| e.id).default_now(|e| e.at).default_now(|e| e.seen).done()

## The events that have happened, by the database clock.
past : Sql.Prepared(Pg, List(Str))
past = Sql.from(events).filter_with(|s, e| e.at <= Sql.now(s)).select(|e| e.name).ready()

## One event seen now.
mark_seen : I64 -> Sql.Prepared(Pg, Sql.Written)
mark_seen = |id| Sql.update_with(events, |_, e| e.id == id, |s, e| { ..e, seen: Sql.now(s) }).ready()

# A `TIMESTAMP` in UTC, whatever the session's time zone.
expect match past.to_sql() {
	Ok([step]) => step.sql.contains("(CURRENT_TIMESTAMP AT TIME ZONE 'UTC')")
	_ => Bool.False
}
```

| Dialect | `Sql.now(s)` | Stored as |
| --- | --- | --- |
| PostgreSQL | `(CURRENT_TIMESTAMP AT TIME ZONE 'UTC')`, microseconds | `TIMESTAMP` |
| SQLite | `strftime('%Y-%m-%dT%H:%M:%f000Z', 'now')`, milliseconds (the last three digits are `000`) | `TEXT` in the package's fixed-width form ([types](types.md)) |
| DuckDB | `CAST(now() AT TIME ZONE 'UTC' AS TIMESTAMP)`, microseconds | `TIMESTAMP` |
| MySQL | `UTC_TIMESTAMP(6)`, microseconds | `DATETIME(6)` |
| SQL Server | `SYSUTCDATETIME()` | `DATETIME2(6)` |

None of them reads the session's time zone. `Postgres.now_tz(s)` is the same clock as a `Postgres.Timestamptz` (`now()`), on PostgreSQL and DuckDB.

A migration that adds a NOT NULL column with `default_now` to a table with rows gives the old rows the time of the migration. SQLite's `ADD COLUMN` takes a constant default only, so there the plan rebuilds the table; DuckDB 2.0.1 fails to add such a column to a table with a key ("Cannot create index with outstanding updates"), so there the plan copies the table.

## Text search

`contains`, `with_ascii_lowercased`, `with_ascii_uppercased` and `caseless_ascii_equals` have a SQL form on every dialect, with Roc's meaning: only the ASCII letters `A` to `Z` change case, so `"É"` stays `"É"` and `"ß"` stays `"ß"`. The package writes `translate(s, 'AB..Z', 'ab..z')` (nested `REPLACE` on SQLite and MySQL), never the engine's `lower` or `upper`, whose result depends on the locale (PostgreSQL), on an ICU build (SQLite) or on Unicode (MySQL). `contains` is a position test (`strpos`, `instr`, `CHARINDEX`), never `LIKE`, so `%` and `_` in the text are plain characters.

For a search that ignores the case of every letter, PostgreSQL has `Postgres.ilike(s, text, pattern)` (`ILIKE`, by the database's locale; a type error on the other dialects). Its pattern has wildcards: put a user's text through `Postgres.like_escaped` first, in the caller of the statement function. A value computed inside the statement function from a captured value becomes part of the lambda's description, and `like_escaped` has no SQL form (`` `Str.replace_each` has no SQL form ``).

<!-- snippet: docs/guide/snippets/queries.roc#search -->
```roc
## A case-insensitive search of the ASCII letters, on every dialect: only `A`
## to `Z` change, as in Roc (`É` stays `É`).
search : Str -> Sql.Prepared(Pg, List(Str))
search = |text| Sql.from(authors).filter(|a| a.name.with_ascii_lowercased().contains(text.with_ascii_lowercased())).select(|a| a.name).ready()

## PostgreSQL's `ILIKE`: the case of every letter, by the database's locale.
## The caller builds the pattern: `like_escaped` makes `%` and `_` of the
## text literal.
search_pg : Str -> Sql.Prepared(Pg, List(Str))
search_pg = |pattern| Sql.from(authors).filter_with(|s, a| Postgres.ilike(s, a.name, pattern)).select(|a| a.name).ready()

expect search_pg("%${Postgres.like_escaped("50%_off")}%").to_sql().is_ok()
```

## Reusable pieces

A condition that several statements share, with a run-time value in it, is a plain row function that takes the value as an argument. Each statement writes its own lambda and calls the function inside it: the translator reads the function's body as part of the lambda, and the value is a capture of the statement's own chain, so it is bound as a parameter. A function of the row alone works the same way (`filter(visible)`), and so does one over an open record (`{ score : I32, ..r } -> Bool`), which fits every row type with that field.

<!-- snippet: docs/guide/snippets/queries.roc#pieces -->
```roc
## A reusable condition: a row function that takes the run-time value as an
## argument. It has no SQL of its own; each statement calls it in its lambda.
visible_to : Post, I64 -> Bool
visible_to = |p, reader| p.score > 0 or p.author == reader

feed : I64 -> Sql.Prepared(Pg, List(Post))
feed = |reader| Sql.from(posts).filter(|p| visible_to(p, reader)).ready()

feed_titles : I64 -> Sql.Prepared(Pg, List(Str))
feed_titles = |reader| Sql.from(posts).filter(|p| visible_to(p, reader)).order_by(|p| p.id, Desc).select(|p| p.title).ready()

# Refused: a function of a query that captures its value has no place to
# bind it ("reified function captures a value").
#   mine = |q, id| q.filter(|p| p.author == id)
```

A function that takes the query and the value and adds the filter itself (`|q, id| q.filter(|p| p.author == id)`) does not compile: `reified function captures a value`, `The chain ends in a value of type Sql.Query(..)`. The lambda's capture can only be bound by a chain that ends in a finished statement (`ready()`), a `Clause`, an `Order` or a `Dynamic` in the same function, and this chain ends in a `Query`. A function of the query with no run-time value compiles, but puts the translator in the program (see [Shared bases](#shared-bases)). For pieces chosen when the program runs, use clauses (next section).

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

Clauses combine: `Sql.Clause.any_of(clauses)` holds when one of them holds (`OR`; `any_of([])` holds for no row), `Sql.Clause.all_of(clauses)` when all of them hold (`AND`; `all_of([])` holds for every row), and `Sql.Clause.negated(clause)` where the clause does not. `negated` keeps Roc's `!`, so `negated(t.clause(|p| p.team == Ok(1)))` keeps the rows with no team. Each clause keeps its own captured values.

A dynamic statement is put together when the program runs, so a clause of another query is an error then, not at build time. `p.checked()` gives that error before anything is sent (`Ok(p)` when the statement is sound): call it in a test, or once at start.

<!-- snippet: docs/guide/snippets/queries.roc#combine -->
```roc
written_by : I64 -> Sql.Clause(Pg, Post)
written_by = |id| posts.clause(|p| p.author == id)

popular : I32 -> Sql.Clause(Pg, Post)
popular = |min| posts.clause(|p| p.score >= min)

## The popular posts of none of the authors `ids`.
others_popular : List(I64), I32 -> Sql.Prepared(Pg, List(Post))
others_popular = |ids, min|
	posts.dynamic()
		.filter(Sql.Clause.all_of([Sql.Clause.negated(Sql.Clause.any_of(ids.map(written_by))), popular(min)]))
		.ready()

# A dynamic statement renders when the program runs: `checked` is its error, if any.
expect others_popular([1, 2], 3).checked().is_ok()
```

## Types

See [types](types.md) for the column types and how they compare.
