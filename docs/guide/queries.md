# Queries

A query is a chain of calls on a table handle. Each call takes a Roc lambda over the row. When the compiler builds your program, it reads each lambda, translates the chain to SQL for the dialect of the table's database type, and keeps only the finished SQL text. Run-time values become bound parameters.

The examples of this page read two tables. Each row names itself in its key ([typed keys](types.md#typed-keys)):

<!-- snippet: docs/guide/snippets/queries.roc#rows -->
```roc
## Each row names itself in its key: `Sql.Key(Author)` is the key of an
## author, never of a post. `parser_for : _` lets a read return the row;
## `is_eq : _` lets a test compare rows.
Author := { id : Sql.Key(Author), name : Str }.{
	parser_for : _
	is_eq : _
}

Post := { id : Sql.Key(Post), author : Sql.Key(Author), title : Str, score : I32 }.{
	parser_for : _
	is_eq : _
}

authors : Sql.Table(Pg, Author)
authors = Sql.table("authors")

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

```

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
| `select_with(\|s, r\| { .., xs: other.rows(s).keep_if(..).map(..) })` | A list of related rows in each row, in one statement (see below) |
| `distinct()`, `distinct_on(\|r\| key, Asc)` | `SELECT DISTINCT`; `DISTINCT ON (key)`, one row for each key (see below) |
| `union`, `union_all`, `intersect`, `except` | Set operations |
| `ready()` | The finished statement: `Sql.Prepared(db, List(row))` |
| `ready_one()` | The first row, or `NotFound`: `Sql.Prepared(db, Try(row, [NotFound]))` (see below) |
| `ready_single()` | The one row, `NotFound`, or `MoreThanOne`: `Sql.Prepared(db, Try(row, [NotFound, MoreThanOne]))` (see below) |
| `ready_value()` | After `totals`: its one row, `Sql.Prepared(db, out)` |
| `ready_paged()` | The page and the number of all rows, `{ rows, total }`, as two statements |

`conn.run!(prepared)` sends it and decodes the rows into the Roc type.

## One row, one value: `ready_one`, `ready_single`, `ready_value`

| End | Rows the engine may give | Result | SQL added |
| --- | --- | --- | --- |
| `ready_one()` | Any number | The first row, or `Err(NotFound)` | `LIMIT 1` unless the chain has a limit |
| `ready_single()` | Any number | The one row, `Err(NotFound)`, or `Err(MoreThanOne)` | `LIMIT 2` unless the chain has a limit |
| `ready_value()` | Exactly one (after `totals`) | The row, with no `Try` | None |

`ready_one()` ends any read (`Sql.from`, `select`, a set operation, `for_update`, and a dynamic statement) with its first row: `Ok(row)`, or `Err(NotFound)` when the read has no row. It adds `LIMIT 1` unless the chain has a `limit` of its own. More rows than one are not an error: the first one in the order of the query is the result. A filter on a unique key gives the row of that key; `order_by(..).ready_one()` gives the top row; without an order, the engine picks the row.

`ready_single()` ends the same reads, for a lookup that must find at most one row: a key you believe unique, or a join that must not repeat a row. It adds `LIMIT 2` unless the chain has a `limit`, so the engine stops at the second row: `Ok(row)` for one row, `Err(NotFound)` for none, `Err(MoreThanOne)` for more. The outcome is in the result, not in `Sql.Error`, so `?` on the `run!` keeps it. A chain with a `limit` of its own keeps it (with `limit(1)`, `MoreThanOne` cannot happen).

`ready_value()` ends a `totals`: an aggregate over every row gives exactly one row, also over no rows (`rows.len()` is 0), so the result has no `Try` and no list. After `group_by`, `select`, or a `filter`, `limit` or `offset` after `totals`, the read can give no row or several, and the build stops ([errors](errors.md)); use `ready_one()` there.

<!-- snippet: docs/guide/snippets/queries.roc#one -->
```roc
## One row by key: the row, or `NotFound`.
post : Sql.Key(Post) -> Sql.Prepared(Pg, Try(Post, [NotFound]))
post = |id| Sql.from(posts).filter(|p| p.id == id).ready_one()

## The top row: the first one in the order of the query.
best_title : Sql.Key(Author) -> Sql.Prepared(Pg, Try(Str, [NotFound]))
best_title = |author| Sql.from(posts).filter(|p| p.author == author).order_by(|p| p.score, Desc).select(|p| p.title).ready_one()

## At most one row: the row, `NotFound`, or `MoreThanOne` when the
## title you believed unique is not.
titled : Str -> Sql.Prepared(Pg, Try(Post, [NotFound, MoreThanOne]))
titled = |title| Sql.from(posts).filter(|p| p.title == title).ready_single()

## One value: `totals` always gives one row.
post_count : Sql.Key(Author) -> Sql.Prepared(Pg, U64)
post_count = |author| Sql.from(posts).filter(|p| p.author == author).totals(|rows| rows.len()).ready_value()

# `ready_one` adds `LIMIT 1`.
expect match post(Sql.Key.of(7)).to_sql() {
	Ok([step]) => step.sql.ends_with(" LIMIT 1")
	_ => Bool.False
}

# `ready_single` adds `LIMIT 2`: the engine stops at the second row.
expect match titled("Hello").to_sql() {
	Ok([step]) => step.sql.ends_with(" LIMIT 2")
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
mark_seen : Sql.Key(Event) -> Sql.Prepared(Pg, Sql.Written)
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

On SQLite before 3.46, keep to one case mapping in an expression: each one is 26 nested `replace` calls, and a mapping inside another (`"x${s.with_ascii_uppercased()}".with_ascii_lowercased()`) is too deep for the parser of SQLite 3.37.2, which fails the statement with `parser stack overflow`. SQLite 3.46 runs it.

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
visible_to : Post, Sql.Key(Author) -> Bool
visible_to = |p, reader| p.score > 0 or p.author == reader

feed : Sql.Key(Author) -> Sql.Prepared(Pg, List(Post))
feed = |reader| Sql.from(posts).filter(|p| visible_to(p, reader)).ready()

feed_titles : Sql.Key(Author) -> Sql.Prepared(Pg, List(Str))
feed_titles = |reader| Sql.from(posts).filter(|p| visible_to(p, reader)).order_by(|p| p.id, Desc).select(|p| p.title).ready()

# Refused: a function of a query that captures its value has no place to
# bind it ("reified function captures a value").
#   mine = |q, id| q.filter(|p| p.author == id)
```

A function that takes the query and the value and adds the filter itself (`|q, id| q.filter(|p| p.author == id)`) does not compile: `reified function captures a value`, `The chain ends in a value of type Sql.Query(..)`. The lambda's capture can only be bound by a chain that ends in a finished statement (`ready()`), a `Clause`, an `Order` or a `Dynamic` in the same function, and this chain ends in a `Query`. A function of the query with no run-time value compiles, but puts the translator in the program (see [Shared bases](#shared-bases)). For pieces chosen when the program runs, use clauses (next section).

## Functions in lambdas

A lambda may call these Roc functions; each one gives the answer Roc gives on every engine (the differential suite runs each one on all five). Any other function is refused at the build (`translation refused`, see [errors](errors.md#refused-translations)).

| Roc | SQL |
| --- | --- |
| `==`, `!=`, `<`, `<=`, `>`, `>=` | `=`, `NOT (.. = ..)`, `<`, `<=`. `==` on absent values keeps Roc's meaning: two absent values are equal |
| `and`, `or`, `!` | `AND`, `OR`, `NOT` |
| `+`, `-`, `*`, unary `-` on integers and floats; `to_f64` of an integer | The same; `CAST(.. AS DOUBLE PRECISION)` |
| `"${a}-${b}"`, `Str.concat` | `\|\|` (`CONCAT` on MySQL and SQL Server) |
| `s.starts_with(p)`, `s.ends_with(p)` | The start or the end of `s`, cut to the length of `p`, `= p` |
| `s.contains(p)` | `0 < strpos(s, p)`: `instr` on SQLite and MySQL, `CHARINDEX` on SQL Server. Never `LIKE`: a `%` or `_` in `p` is only itself. Case counts, and the empty text is in every text |
| `s.with_ascii_lowercased()`, `s.with_ascii_uppercased()`, `a.caseless_ascii_equals(b)` | `translate(s, 'AB..Z', 'ab..z')` (nested `replace` on SQLite and MySQL): only `A` to `Z` change ([Text search](#text-search)) |
| `Sql.now(s)` | The database clock in UTC ([The database clock](#the-database-clock)) |
| `s.count_utf8_bytes()`, `s.is_empty()` | `octet_length(s)` (each engine's form), `s = ''` |
| `x ?? d`, `is_ok`, `is_err`, `map_ok` on a nullable value | `COALESCE`, `IS NOT NULL`, `IS NULL`, `CASE` |
| `xs.contains(x)`, `len`, `sum`, `map`, `keep_if`, `any`, `is_empty` on a captured list, a table's `rows(s)` or a group's rows | `IN`, `EXISTS`, aggregates |
| `sort_by`, `sort_by_reversed` on a table's `rows(s)` read whole as a list | The order of a nested list (see below) |

A text function takes a `Str`, so a nullable value is unwrapped first: `(u.?bio ?? "").contains("x")`, or `Sql.null(u.?bio).map_ok(|b| b.contains("x"))`, which stays absent where `bio` is.

Refused: `//`, `%` and `/` (division by zero differs between engines), the engine's own case changes such as `upper` and `lower` (locale-dependent; the ASCII mappings above are the portable form), `Dec` multiplication and `F32` arithmetic (the engines keep other digits).

Text compares by code point, case and accent exact, on every engine (binary collations on MySQL and SQL Server). On SQL Server, `==`, `starts_with` and `ends_with` ignore trailing spaces ([SQL Server](mssql.md)); `contains` does not.

## Related rows as a list

`select_with(|s, r| ..)` can put another table's rows into a list field of each row: `other.rows(s).keep_if(..).map(..)`, with `sort_by(..)` or `sort_by_reversed(..)` for their order. The statement stays one statement: the list is a subquery that gives one JSON array for each row (`json_agg` on PostgreSQL, `json_group_array` on SQLite, `to_json(list(..))` on DuckDB, `JSON_ARRAYAGG` on MySQL, `FOR JSON PATH` on SQL Server), and `run!` decodes it into the list. A row with no related rows gets `[]`, never an absent value.

<!-- snippet: docs/guide/snippets/queries.roc#nested -->
```roc
## A post with its author and its comments, oldest first, in one statement.
## Each row's `comments` is one JSON array that the package decodes; a post
## with no comment has `[]`.
PostPage : { title : Str, by : Str, comments : List({ id : Sql.Key(Comment), body : Str }) }

post_page : Sql.Key(Post) -> Sql.Prepared(Pg, List(PostPage))
post_page = |id|
	Sql.from(posts)
		.join(authors, |p, a| p.author == a.id)
		.filter(|(p, _)| p.id == id)
		.select_with(
			|s, (p, a)| {
				title: p.title,
				by: a.name,
				comments: comments.rows(s)
					.keep_if(|c| c.post == p.id)
					.sort_by(|c| c.id)
					.map(|c| { id: c.id, body: c.body }),
			},
		)
		.ready()

expect match post_page(Sql.Key.of(1)).to_sql() {
	Ok([step]) => step.sql.contains("json_agg(json_build_object('body', \"s1j\".\"body\", 'id', \"s1j\".\"id\") ORDER BY \"s1j\".\"__o0\" ASC)")
	_ => Bool.False
}
```

The rules:

| Question | Answer |
| --- | --- |
| Order | The order of `sort_by` (ascending) and `sort_by_reversed` (descending). As in Roc, the last `sort_by` is the first key. Without one, the order is the engine's |
| No related rows | `[]` |
| Element types | A value, or a record or tuple of values: integers, `F32`, `F64`, `Bool`, `Str`, a tag union without payloads, and each of them as `Try(a, [Null])`. Refused at build time: `Dec` (a JSON number does not keep its digits), `List(U8)`, `Sql.Date`, `Sql.Time`, `Sql.Timestamp`, `Sql.Uuid`, `Sql.JsonOf`, `Postgres.Timestamptz` and plugin types (each engine writes them into JSON in its own form), and a nested list inside a nested list |
| Where | In `select_with` and `select_w`, after joins and filters, and in a statement for `ready_paged()` or `dynamic()`. Not over the rows of a group (`aggregate`) |
| SQLite | Needs JSON1 (the capability `json1`, as `Sqlite.Json1`); without it the build stops with `needs the capability json1`. SQLite has no `ORDER BY` inside an aggregate before 3.44, so the rows are ordered in a subquery, which SQLite keeps |
| MySQL | `JSON_ARRAYAGG` has no `ORDER BY` and MySQL drops the order of a derived table, so a sorted list is a window function over the order |

When a list needs a type that is refused, read the related rows with a second statement and put them together in Roc with `Sql.group_children(parents, parent_key, children, child_key)`:

<!-- snippet: docs/guide/snippets/queries.roc#two_queries -->
```roc
## The same in two statements, put together in Roc: the posts, then all
## their comments, each comment under the post it belongs to.
posts_of : Sql.Key(Author) -> Sql.Prepared(Pg, List(Post))
posts_of = |author| Sql.from(posts).filter(|p| p.author == author).order_by(|p| p.id, Asc).ready()

comments_of : Sql.Key(Author) -> Sql.Prepared(Pg, List(Comment))
comments_of = |author|
	Sql.from(comments)
		.filter_with(|s, c| posts.rows(s).any(|p| p.id == c.post and p.author == author))
		.order_by(|c| c.id, Asc)
		.ready()

with_comments : List(Post), List(Comment) -> List((Post, List(Comment)))
with_comments = |ps, cs| Sql.group_children(ps, |p| p.id, cs, |c| c.post)

expect {
	p : Post
	p = { id: Sql.Key.of(1), author: Sql.Key.of(1), title: "a", score: 0 }
	c : Comment
	c = { id: Sql.Key.of(5), post: Sql.Key.of(1), body: "hi" }
	with_comments([p], [c]) == [(p, [c])]
}
```

## Run-time values

Rule: a function that returns `Prepared`, `Clause`, `Order` or `Dynamic` takes its run-time values only as captures of its lambdas, or as the value of `limit` and `offset`. In `top_posts` above, `min` is a capture and `n` is the value of `limit`.

A run-time value given to the chain in another way (for example a sort direction given as an argument to `order_by` from outside a lambda) still compiles and gives the same SQL. But then the chain runs when the program runs, so the translator becomes part of the program: a larger binary and a slower build. For a sort direction known only at run time, use a dynamic statement: `Sql.Dynamic.order(key, Asc | Desc)`.

## Shared bases

When two statements start with the same joins and filters, write that base inside each chain. A base kept in a top-level value (or returned by a function) compiles, but it puts the translator in the program, as above (fork change F7: the cause is not known yet).

<!-- snippet: docs/guide/snippets/queries.roc#bases -->
```roc
## Two statements on the same base: write the base inside each chain.
by_author : Sql.Key(Author) -> Sql.Prepared(Pg, List(Post))
by_author = |id| Sql.from(posts).filter(|p| p.author == id and p.score > 0).ready()

titles_by_author : Sql.Key(Author) -> Sql.Prepared(Pg, List(Str))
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
written_by : Sql.Key(Author) -> Sql.Clause(Pg, Post)
written_by = |id| posts.clause(|p| p.author == id)

popular : I32 -> Sql.Clause(Pg, Post)
popular = |min| posts.clause(|p| p.score >= min)

## The popular posts of none of the authors `ids`.
others_popular : List(Sql.Key(Author)), I32 -> Sql.Prepared(Pg, List(Post))
others_popular = |ids, min|
	posts.dynamic()
		.filter(Sql.Clause.all_of([Sql.Clause.negated(Sql.Clause.any_of(ids.map(written_by))), popular(min)]))
		.ready()

# A dynamic statement renders when the program runs: `checked` is its error, if any.
expect others_popular([Sql.Key.of(1), Sql.Key.of(2)], 3).to_sql().is_ok()
```

## Sequences and round trips

`then`, `Sql.all`, `ready_paged()` and `atomic()` put statements in one `Prepared`. Each statement keeps its own text and its own result. What the runner sends depends on the steps and on the driver: a driver with `run_all!` (the PostgreSQL drivers of this package; [a driver of your own](postgres.md#a-driver-of-your-own)) sends several statements in one write, a flight, and reads their replies together.

| Sequence | PostgreSQL drivers (`run_all!`) | Other drivers |
| --- | --- | --- |
| One statement | 2 round trips: the busy guard's Sync, then the statement ([PostgreSQL](postgres.md#the-busy-guard-costs-one-round-trip)) | 1 |
| Two or more reads (`then`, `all`, `ready_paged()`) | 2 round trips for any number, and one snapshot: the page and its count agree | One per statement |
| A sequence with a write, not `atomic()` | Step by step, 2 round trips each: a step that fails leaves the earlier writes done | One per statement, same meaning |
| `atomic()`, or an insert written as several statements | 2 round trips: one implicit transaction, all kept or none | `BEGIN`, each statement, `COMMIT` |
| `atomic()` inside `tx.run!` | 1 round trip: `SAVEPOINT`, the statements, `RELEASE`; one more to undo on failure | One per statement, in a savepoint |
| A script (`Sql.Unchecked.script`) | Alone, with the simple protocol; inside `atomic()`, between `BEGIN` and `COMMIT` | `Unsupported` without the driver's `script!` |

A read is a `SELECT` or a set operation of the builder (row locks included). `Sql.Unchecked.query` counts as a write: the package cannot see what its text does. A failure inside a flight is the error of the step that failed, the same as when it runs alone.

<!-- snippet: docs/guide/snippets/queries.roc#sequences -->
```roc
## Two reads: one round trip on PostgreSQL, and one snapshot, so the
## two lists agree. (`Sql.Unchecked.query` counts as a write.)
authors_and_posts : Sql.Prepared(Pg, (List(Author), List(Post)))
authors_and_posts = Sql.from(authors).ready().then(Sql.from(posts).ready())

## A write, then a read: two round trips, and the write stays when the read
## fails. `.atomic()` makes them all or nothing, in one round trip.
renamed : Sql.Key(Author), Str -> Sql.Prepared(Pg, (Sql.Written, List(Author)))
renamed = |id, name| Sql.update(authors, |a| a.id == id, |a| { ..a, name: name }).ready().then(Sql.from(authors).ready()).atomic()

expect authors_and_posts.to_sql().map_ok(|steps| steps.map(|s| s.kind)) == Ok([Read, Read])
expect renamed(Sql.Key.of(1), "Ann").to_sql().map_ok(|steps| steps.map(|s| s.kind)) == Ok([Write, Read])
```

## Raw SQL: `Sql.Unchecked`

For a statement that the typed API cannot write, write the SQL text yourself. `Sql.Unchecked.query(text)` gives a `Prepared` whose rows decode into the result type, and `Sql.Unchecked.execute(text)` a `Prepared` of a statement with no rows (DDL, maintenance), whose result is the count of changed rows (`Sql.Written`). Run them as any statement: `conn.run!(..)`, `tx.run!(..)` in a transaction, `then`, `all`, `atomic`. They work on every dialect and every driver. The name `Unchecked` shows at each use, so a reviewer sees where no type checks the text.

<!-- snippet: docs/guide/snippets/queries.roc#unchecked -->
```roc
## SQL text of your own. Each `${..}` is a value, bound as a parameter;
## the rows decode into the annotated record type.
Count : { author : Sql.Key(Author), posts : I64 }

prolific : I64 -> Sql.Prepared(Pg, List(Count))
prolific = |min| Sql.Unchecked.query("SELECT author, COUNT(*) AS posts FROM posts GROUP BY author HAVING COUNT(*) >= ${Int(min)}")

## A statement with no rows: the result is the count of changed rows.
reindex : Sql.Prepared(Pg, Sql.Written)
reindex = Sql.Unchecked.execute("REINDEX TABLE posts")

expect prolific(3).to_sql().map_ok(|steps| steps.map(|s| s.sql)) == Ok(["SELECT author, COUNT(*) AS posts FROM posts GROUP BY author HAVING COUNT(*) >= $1"])
expect prolific(3).params() == Ok([[Int(3)]])
```

The text is a string literal. Each `${..}` in it is a value, a `Dialect.Param`: `Int(n)`, `Text(s)`, `Real(f)`, `Bool(b)`, `Bytes(bs)` or `Null`. It becomes the dialect's own placeholder, and its value is bound when the statement runs:

| Dialect | Placeholders |
| --- | --- |
| PostgreSQL, DuckDB | `$1`, `$2`, .. |
| SQLite | `?1`, `?2`, .. |
| MySQL | `?` |
| SQL Server | `@p1`, `@p2`, .. |

A `Str` in a `${..}` is a type error (`Str` against `Dialect.Param`), and so is a `Str` given as the whole text: neither can paste text into the statement. For text that the program builds, such as a column chosen from a fixed list, give the parts with `Sql.Unchecked.pieces`. A `Text(s)` piece is sent as it is, and a `Value(param)` piece is bound:

<!-- snippet: docs/guide/snippets/queries.roc#unchecked_pieces -->
```roc
## Text that the program builds: give each part as a piece. A `Text` piece
## is sent as it is, so it must never hold text from outside the program.
by_column : Bool, Str -> Sql.Prepared(Pg, List(Author))
by_column = |by_name, value| {
	column = if (by_name) "name" else "CAST(id AS TEXT)"
	Sql.Unchecked.query(Sql.Unchecked.pieces([Text("SELECT id, name FROM authors WHERE ${column} = "), Value(Text(value))]))
}

expect by_column(Bool.True, "Ann").to_sql().map_ok(|steps| steps.map(|s| s.sql)) == Ok(["SELECT id, name FROM authors WHERE name = $1"])
```

What is checked, and what is not:

| Part | Checked | When |
| --- | --- | --- |
| A value is bound, never written into the text | Yes | Build: a `Str` value or text is a type error |
| The result type can be decoded (`Sql.Readable`) | Yes | Build |
| The statement and the connection have one database type | Yes | Build, as for any `Prepared` |
| The SQL text: its syntax, its tables and columns, the dialect | No | Run: a `Server(..)` error |
| The columns of the reply against the fields of the result type | At run time | Run: a `Decode` error that names the column (see [errors](errors.md#run-time-errors)). Two columns of one name are refused before any row is read; on PostgreSQL, whose driver gives the reply's column types, a field with no column and a column whose type the field cannot read (`I64` from `text`, `Str` from `int8`) are refused also when there are no rows |
| The number of values against the placeholders the text expects | No | Each `${..}` is one placeholder, so they agree unless the text writes a placeholder of its own |

The rows are read as a builder's rows are: each field of the record reads the column of its name (write `AS name` for an expression), a `Try(a, [Null])` field reads `NULL` as `Err(Null)`, and the conversions are the same (see [types](types.md)). A column of the reply that the type does not name is ignored.

On PostgreSQL the placeholders have no type, so the server infers each one from where it stands, as for any parameter. Where it cannot (`SELECT ${Int(1)} AS n` is read as text), write a cast in the text: `${Int(1)}::bigint`. A `Typed` value is bound as its text.

### Rows of any shape

`Sql.Unchecked.rows(text)` reads rows whose columns the program does not know when it is built, such as an admin page or an export: the result is `Sql.Unchecked.Rows`, `{ columns, rows }`, the column names in order and each row as `Dialect.Row` (a list of `{ name, cell }`). `columns` comes from the driver's reply when it gives the columns (PostgreSQL: also for no rows; [a driver of your own](postgres.md#a-driver-of-your-own)), else from the first row (none for no rows). `Sql.Unchecked.cell(row, name)` is one cell (`Err(NoColumn(name))` when the row has none), `Sql.Unchecked.cell_text(cell)` a cell as text (`NULL` as `""`, bytes as `\x` and hex, numbers and booleans as Roc writes them), and `Sql.Unchecked.read(row)` one row read into a type, as `query` reads it.

<!-- snippet: docs/guide/snippets/queries.roc#raw_rows -->
```roc
## Rows of a shape known only when the program runs: the column names, and
## each row's cells. Here, one CSV line per row (no quoting, for brevity).
dump : Sql.Prepared(Pg, Sql.Unchecked.Rows)
dump = Sql.Unchecked.rows("SELECT * FROM authors ORDER BY id")

csv : Sql.Unchecked.Rows -> List(Str)
csv = |r| [Str.join_with(r.columns, ",")].concat(r.rows.map(|row| Str.join_with(row.map(|c| Sql.Unchecked.cell_text(c.cell)), ",")))

## One row read into a type, as `query` reads it; one cell by name.
first_author : Sql.Unchecked.Rows -> Try(Author, Sql.Error)
first_author = |r| Sql.Unchecked.read(r.rows.first() ?? [])

expect csv({ columns: ["id", "name"], rows: [[{ name: "id", cell: Int(1) }, { name: "name", cell: Text("Ann") }]] }) == ["id,name", "1,Ann"]
expect first_author({ columns: ["id", "name"], rows: [[{ name: "id", cell: Int(1) }, { name: "name", cell: Text("Ann") }]] }) == Ok({ id: Sql.Key.of(1), name: "Ann" })
expect Sql.Unchecked.cell([{ name: "id", cell: Int(1) }], "name") == Err(NoColumn("name"))
```

A raw SQL expression inside a lambda of a typed query (`Sql.Unchecked.expr`) is not built: write the whole statement with `Sql.Unchecked.query`.

### Scripts

`Sql.Unchecked.script(text)` sends a text of several statements as it is, with no values: seeds, fixtures, dumps. On PostgreSQL it is the simple protocol: the server splits the text, so a `;` inside a string or a function body is safe. Outside a transaction the statements are one implicit transaction (a failure keeps none of them) unless the text has its own `BEGIN` and `COMMIT`. The result is `{}`. The text is a string literal with no `${..}`, or `Sql.Unchecked.Script.from_text(text)` for a text the program reads, such as a fixture file; never text from a user.

<!-- snippet: docs/guide/snippets/queries.roc#script -->
```roc
## A seed: several statements in one text, sent as it is. A `;` inside a
## string is safe: the server splits the text. A script has no values, so a
## `${..}` in its literal is a type error.
seed : Sql.Prepared(Pg, {})
seed = Sql.Unchecked.script("INSERT INTO authors (name) VALUES ('Ann; the first'); INSERT INTO authors (name) VALUES ('Bo')")

## A fixture file that the program read: `Script.from_text`. Never text from a user.
fixture : Str -> Sql.Prepared(Pg, {})
fixture = |text| Sql.Unchecked.script(Sql.Unchecked.Script.from_text(text))

expect seed.to_sql().map_ok(|steps| steps.map(|s| (s.sql, s.kind))) == Ok([("INSERT INTO authors (name) VALUES ('Ann; the first'); INSERT INTO authors (name) VALUES ('Bo')", Script)])
```

A driver needs `script!` for it (the PostgreSQL drivers and `SqliteCli` have it; an app's driver of DuckDB, MySQL or SQL Server can give it); on `SqliteServer`, and on any driver without `script!`, a script is ``Unsupported("this driver cannot run a script: its connection has no `script!`")`` and nothing is sent ([errors](errors.md#run-time-errors)). A statement text that holds the byte 0 is refused before it is sent, on every driver.

Each engine splits and runs the text by its own rules (03 R418, R419):

| Engine | How the driver sends it | A failed statement | Rules for the text |
| --- | --- | --- | --- |
| PostgreSQL | One simple-protocol Query; inside `atomic()` between `BEGIN` and `COMMIT` | Outside a transaction the statements are one implicit transaction: none is kept (unless the text has its own `BEGIN` and `COMMIT`) | A `;` in a string or a function body is safe |
| SQLite | `SqliteCli`: the platform's `execute_script!`. `SqliteServer`: none (`Unsupported`) | SQLite stops at it; the statements before it stay, unless the text has its own `BEGIN` or the script runs in `transaction!` ([SQLite](sqlite.md#scripts)) | A `;` in a string is safe |
| DuckDB | `duckdb_query` of the whole text | DuckDB stops at it. Outside a transaction each statement before it stays (each commits alone); inside `transaction!` nothing stays ([DuckDB](duckdb.md#scripts)) | A text with its own `BEGIN` that fails leaves an aborted transaction: the driver sends `ROLLBACK` |
| MySQL | One `COM_QUERY` with `CLIENT_MULTI_STATEMENTS` | The server stops at it; the statements before it stay. Each DDL statement commits, also inside a transaction ([MySQL](mysql.md#scripts)) | No `DELIMITER` (a command of the `mysql` client, not SQL) |
| SQL Server | One batch (a TDS `SQLBatch`) | Without `SET XACT_ABORT ON` a constraint error ends only its statement: the others before and after it stay. With it the batch stops, and inside a transaction the whole transaction rolls back ([SQL Server](mssql.md#scripts)) | No `GO`; `CREATE VIEW`, `PROCEDURE`, `FUNCTION`, `TRIGGER` and `SCHEMA` alone, one per script; balance `BEGIN TRANSACTION` and `COMMIT` (else error 266) |

## Types

See [types](types.md) for the column types and how they compare.
