# Types

A field of the row type is a column. `?:` and `Try(a, [Null])` are nullable columns.

The column type of each Roc type, for each dialect. Where a SQL type holds more than the Roc type, a `CHECK` keeps the column to the Roc type's range or names.

| Roc | PostgreSQL | SQLite | DuckDB | MySQL | SQL Server |
| --- | --- | --- | --- | --- | --- |
| `Bool` | `BOOLEAN` | `INTEGER`, `CHECK` 0 or 1 | `BOOLEAN` | `TINYINT`, `CHECK` 0 or 1 | `BIT` |
| `I8`, `U8`, `I16` | `SMALLINT` (`CHECK` for `I8`, `U8`) | `INTEGER` with a `CHECK` | As PostgreSQL | As PostgreSQL | As PostgreSQL |
| `U16`, `I32` | `INTEGER` (`CHECK` for `U16`) | `INTEGER` with a `CHECK` | As PostgreSQL | `INT` (`CHECK` for `U16`) | `INT` (`CHECK` for `U16`) |
| `U32`, `I64` | `BIGINT` (`CHECK` for `U32`) | `INTEGER` (`CHECK` for `U32`) | As PostgreSQL | As PostgreSQL | As PostgreSQL |
| `F32` | `REAL` | `REAL` | `REAL` (`FLOAT`) | `FLOAT` | `REAL` |
| `F64` | `DOUBLE PRECISION` | `REAL` | `DOUBLE` | `DOUBLE` | `FLOAT` |
| `Dec` | `NUMERIC(39, 18)` | Refused: store an `I64` in fixed units, or an `F64` | `DECIMAL(38, 18)` | `DECIMAL(39, 18)` | `DECIMAL(38, 18)` |
| `Str` | `TEXT` | `TEXT` | `VARCHAR` | `LONGTEXT`; `VARCHAR(255)` in a key or an index | `NVARCHAR(MAX)`; `NVARCHAR(450)` in a key or an index |
| `List(U8)` | `BYTEA` | `BLOB` | `BLOB` | `LONGBLOB`; `VARBINARY(255)` in a key or an index | `VARBINARY(MAX)`; `VARBINARY(900)` in a key or an index |
| A tag union with no payloads | `TEXT` with a `CHECK` of the tag names | The same | `VARCHAR` with the same `CHECK` | `VARCHAR(n)` with the same `CHECK`, `n` the longest name | `NVARCHAR(n)` with the same `CHECK`, `n` the longest name |
| A type of your own mapped by `Postgres.native_type` (MySQL: `Mysql.enum_type`) | The database's enum or domain, with no `CHECK` ([below](#native-enum-and-domain-columns)) | Refused: the config does not compile | An enum of `CREATE TYPE .. AS ENUM`, named in DDL (`mood`) ([DuckDB](duckdb.md#native-enum-types)) | The inline `ENUM('Calm','Happy')` of the column ([MySQL](mysql.md#native-enum-columns)) | Refused: the config does not compile |
| `Sql.Date` | `DATE` | `TEXT` in the package's fixed-width form | `DATE` | `DATE` | `DATE` |
| `Sql.Time` | `TIME` | The same | `TIME` | `TIME(6)` | `TIME(6)` |
| `Sql.Timestamp` | `TIMESTAMP` | The same | `TIMESTAMP` | `DATETIME(6)` | `DATETIME2(6)` |
| `Postgres.Timestamptz` | `TIMESTAMPTZ` | Refused | `TIMESTAMPTZ` | Refused | Refused |
| `Sql.Uuid` | `UUID` | `TEXT` | `UUID` | `CHAR(36)` | `CHAR(36)` |
| `Sql.Numeric` | `NUMERIC`; `NUMERIC(p, s)` with `Def.numeric` ([below](#exact-decimals-of-any-size)) | Refused | `DECIMAL(p, s)` with `Def.numeric`, `p` at most 38; refused without it ([DuckDB](duckdb.md#exact-decimals)) | `DECIMAL(p, s)` with `Def.numeric`, `p` at most 65, `s` at most 30; refused without it ([MySQL](mysql.md#exact-decimals)) | As DuckDB ([SQL Server](mssql.md#exact-decimals)) |
| `Sql.JsonOf(a)` | `JSONB` | `TEXT` with `CHECK (json_valid(..))`, which needs `json1` | `JSON` | `JSON` | `NVARCHAR(MAX)` with `CHECK (ISJSON(..) = 1)` |
| A list of an item type that needs no `CHECK`: `List(I64)`, `List(Str)`, `List(Bool)`, `List(F64)`, `List(Sql.Date)`, .. | An array: `BIGINT[]`, `TEXT[]`, ..; reads back as a `List` ([below](#lists-on-postgresql)) | Refused: use `Sql.JsonOf(List(a))` | An array, as PostgreSQL (`VARCHAR[]`, ..); reads back as a `List` ([DuckDB](duckdb.md#lists)) | Refused, as SQLite | Refused, as SQLite |

On MySQL and SQL Server a text column has a binary collation (`utf8mb4_0900_bin`, `Latin1_General_100_BIN2`), so `'a' = 'A'` is false there, as in Roc. On SQLite and DuckDB text compares by its bytes. On PostgreSQL a text column takes the database's collation: `=` is exact, but `<` and `ORDER BY` follow the collation's locale, so text sorts as in Roc only in a database made with the `C` locale (`initdb --locale=C`, or `CREATE DATABASE .. LOCALE 'C' TEMPLATE template0`). See [PostgreSQL](postgres.md#text-order-follows-the-databases-collation).

Refused on every dialect: `U64`, `I128`, `U128`, records, tuples, unions with payloads, nested nullables, and lists of the other types (a list of `I8` to `U32` or of a tag union: its items' range or names would not be checked). The message names the type to use.

## Typed keys

A key column can carry the row it belongs to: `Sql.Key(Author)` is the key of an author, never of a post. Then `p.author == a.id` is checked by the type checker, and so is every insert, filter and join through a key: a key of the wrong table is a type error at the line, and a `references` to the wrong table stops the build at `done()` with both key types named.

<!-- snippet: docs/guide/snippets/keys.roc#rows -->
```roc
## A nominal row (`:=`) names itself in its key. `Sql.Key(Author)` is
## stored as an `I64`; `Sql.KeyOf(Country, Str)` is a key stored as text.
## A foreign key has the type of the key it references, also to the row's
## own table (`mentor`).
Country := { code : Sql.KeyOf(Country, Str), name : Str }.{
	parser_for : _
}

Author := { id : Sql.Key(Author), name : Str, country : Sql.KeyOf(Country, Str), mentor : Try(Sql.Key(Author), [Null]) }.{
	parser_for : _
}

Post := { id : Sql.Key(Post), author : Sql.Key(Author), title : Str, score : I32 }.{
	parser_for : _
}

countries : Sql.Table(Pg, Country)
countries = Sql.table("countries")

authors : Sql.Table(Pg, Author)
authors = Sql.table("authors")

posts : Sql.Table(Pg, Post)
posts = Sql.table("posts")

## `identity` takes a `Sql.Key`; `references` checks that both sides are
## keys of one row.
schema : List(Sql.Defined(Pg))
schema = [
	countries.define().primary_key(|c| c.code).done(),
	authors.define().identity(|a| a.id).references(|a| a.country, countries, |c| c.code, Restrict).references(|a| a.mentor, authors, |m| m.id, SetNull).done(),
	posts.define().identity(|p| p.id).references(|p| p.author, authors, |a| a.id, Cascade).done(),
]

```

| Item | What it is |
| --- | --- |
| `Sql.Key(Row)` | A key stored as an `I64` (`BIGINT`); the common form. `Row` is the row's type |
| `Sql.KeyOf(Row, Str)` | A key stored as another type: `Str`, `I32`, `Sql.Uuid`. The column type is the storage type's |
| The row | A nominal row (`Author := { .. }`), so it can name itself in its key. `.{ parser_for : _ }` lets a read return it; add `is_eq : _` to compare rows in tests |
| The SQL | The same text as a plain column: the same column type, the same placeholder (`$1::BIGINT`) |
| `identity` | Takes a `Sql.Key(Row)` or an `I64`; another type stops the build at `done()` |
| `==`, `<`, `>`, `sort_by` | On two keys of one row type, in a lambda and in Roc |

<!-- snippet: docs/guide/snippets/keys.roc#queries -->
```roc
## The queries do not change. `p.author == a.id` compiles; `p.id == a.id`
## is a type error (`Sql.Key(Post)` is not `Sql.Key(Author)`).
titles : Sql.Prepared(Pg, List({ title : Str, by : Str }))
titles = Sql.from(posts).join(authors, |p, a| p.author == a.id).select(|(p, a)| { title: p.title, by: a.name }).ready()

## A key from outside the program (an HTTP path, a form) is made with
## `Sql.Key.of`; `k.value()` gives the stored value back.
post_of_path : Str -> Try(Sql.Key(Post), [BadId])
post_of_path = |text| I64.from_str(text).map_ok(Sql.Key.of).map_err(|_| BadId)

post : Sql.Key(Post) -> Sql.Prepared(Pg, Try(Post, [NotFound]))
post = |id| Sql.from(posts).filter(|p| p.id == id).ready_one()

## A literal key in a lambda: `Sql.Key.of(1)`, never a bare `1`.
first_posts : Sql.Prepared(Pg, List(Post))
first_posts = Sql.from(posts).filter(|p| p.author == Sql.Key.of(1)).ready()

## The generated key of an insert is typed.
add : Sql.Key(Author), Str -> Sql.Prepared(Pg, Sql.Key(Post))
add = |who, title| Sql.insert_new(posts, { author: who, title, score: 0 }).returning_one(|p| p.id).ready()

expect post_of_path("12").map_ok(|k| k.value()) == Ok(12)
expect post_of_path("x").is_err()
```

A key is not a number: a bare `1` against a key is a type error. Write `Sql.Key.of(1)` in a lambda, `Sql.Key.of(n)` for a value from outside, and `k.value()` for the stored value. A key in JSON is its stored value, both ways.

Change one table and the foreign keys to it at a time, starting with the tables that nothing references: a typed key against a plain column is a type error (`tests/must-not-compile/key_against_plain.roc`), which shows each place to change.

Not caught: two foreign keys of one row to the same table swapped (`p.author` for `p.editor`), and a key of the right table with the wrong value. They have the same type.

A captured key stored as a `Sql.Uuid` (`Sql.KeyOf(Device, Sql.Uuid)`) is refused by the compiler ("a value of an opaque type inside a captured nominal value"). Capture the `Sql.Uuid` and write `Sql.KeyOf.of(raw)` in the lambda, or capture the whole row.

### Composite keys

<!-- snippet: docs/guide/snippets/keys.roc#composite -->
```roc
## A composite key has no key type of its own: it is several columns. Each
## column that is a key of a parent is a `Sql.Key` of that parent, and
## `references` checks the columns pair by pair, so a line of the wrong
## order table stops the build.
Order := { id : Sql.Key(Order), note : Str }.{
	parser_for : _
}

Line := { order : Sql.Key(Order), line : I32, sku : Str }.{
	parser_for : _
}

Refund := { order : Sql.Key(Order), line : I32, amount : I64 }.{
	parser_for : _
}

orders : Sql.Table(Pg, Order)
orders = Sql.table("orders")

lines : Sql.Table(Pg, Line)
lines = Sql.table("lines")

refunds : Sql.Table(Pg, Refund)
refunds = Sql.table("refunds")

order_schema : List(Sql.Defined(Pg))
order_schema = [
	orders.define().identity(|o| o.id).done(),
	lines.define().primary_key(|l| (l.order, l.line)).references(|l| l.order, orders, |o| o.id, Cascade).done(),
	refunds.define().primary_key(|r| (r.order, r.line)).references(|r| (r.order, r.line), lines, |l| (l.order, l.line), Cascade).done(),
]

```

### When an alias row is fine

<!-- snippet: docs/guide/snippets/keys.roc#alias -->
```roc
## An alias row is fine for a table that no key points to and whose own key
## nothing compares: a log, a join table. Its foreign keys can still be
## typed. A marker type (`Tags := []`) names a table whose rows stay aliases.
Visit : { post : Sql.Key(Post), at : Sql.Timestamp }

visits : Sql.Table(Pg, Visit)
visits = Sql.table("visits")

Tags := []

Tag : { id : Sql.Key(Tags), label : Str }

tags : Sql.Table(Pg, Tag)
tags = Sql.table("tags")

```

A function written for an open record (`{ score : I32, ..r } -> Bool`) takes a nominal row too, in Roc and in a lambda. A function annotated with the row's record type (`{ id : I64, .. } -> Bool`) does not: annotate it with the row (`Post -> Bool`).

## What differs between dialects

| Item | Where | What happens | What to do |
| --- | --- | --- | --- |
| `Dec` range | DuckDB, SQL Server | `DECIMAL(38, 18)`: 20 digits before the point, not 21 as on PostgreSQL and MySQL. A larger value fails when it is written (SQL Server: error 8115; DuckDB: `Casting value .. to type DECIMAL(38,18) failed: value is out of range!`) | Keep `Dec` values below 10^20 |
| `Dec` | SQLite | No column type | Store an `I64` in fixed units (cents), or an `F64` |
| Text in a key or an index | MySQL, SQL Server | A `Str` key is `VARCHAR(255)` on MySQL and `NVARCHAR(450)` on SQL Server; a `List(U8)` key is `VARBINARY(255)` and `VARBINARY(900)`. A longer value is an error, never cut: 1406 (`Data too long`) on MySQL, 2628 (`String or binary data would be truncated`) on SQL Server | Keep key texts to 255 (MySQL) or 450 (SQL Server) characters, and key bytes to 255 or 900 |
| Trailing spaces | SQL Server | `'a ' = 'a'` is true, also in keys, `GROUP BY` and `DISTINCT` ([SQL Server](mssql.md)) | Do not store text whose meaning is in its trailing spaces |
| `Postgres.Timestamptz` | SQLite, MySQL, SQL Server | No column type: the build stops. DuckDB's `TIMESTAMPTZ` is an instant, as on PostgreSQL | Store a `Sql.Timestamp` in UTC |
| Time zone of a session | PostgreSQL, DuckDB, MySQL | Each connection sets the session's time zone to UTC (`SET TimeZone = 'UTC'`; on MySQL `SET time_zone = '+00:00'`). A `TIMESTAMPTZ` (PostgreSQL, DuckDB) reads back with offset 0 | Nothing |
| `CURRENT_TIMESTAMP` (a default or `Ast.Keyword`) | DuckDB, MySQL, SQL Server | UTC: `now() AT TIME ZONE 'UTC'`, `UTC_TIMESTAMP(6)`, `SYSUTCDATETIME()`. A `Sql.Timestamp` is UTC, so it compares with them | Nothing |
| Fractions of a second | MySQL, SQL Server | `Sql.Time` and `Sql.Timestamp` are to the microsecond, and so are the columns: `TIME(6)`, `DATETIME(6)`, `DATETIME2(6)` | Nothing |
| Date range | DuckDB, MySQL, SQL Server | `Sql.Date` holds the years 1 to 9999. DuckDB 2.0.1, MySQL 8.4 and SQL Server 2022 store `0001-01-01` and `9999-12-31` in a date column, and `0001-01-01 00:00:00.000001` and `9999-12-31 23:59:59.999999` in a timestamp column | Nothing |
| `Bool` | MySQL, SQL Server | A `TINYINT` with `CHECK (.. IN (0, 1))` on MySQL, a `BIT` on SQL Server. A query reads it as a Roc `Bool`, as on the other dialects | Nothing |
| `Sql.JsonOf(a)` | SQL Server | Text with an `ISJSON` check; MySQL and DuckDB have a JSON type | Nothing |
| Lists | SQLite, MySQL, SQL Server | No array type: a list column stops the build | Use `Sql.JsonOf(List(a))` |
| Native enum types | SQLite, SQL Server | None: `Postgres.native_types` in the config stops the build (SQL Server cannot `CAST` to an alias type) | Use a tag union without payloads (a `CHECK` of its names) |
| `Sql.Numeric` column | DuckDB, MySQL, SQL Server | Needs `Def.numeric(c, p, s)`: `DECIMAL(p, s)`, refused above the engine's limit (38; MySQL 65 and scale 30), never clamped. `(39, 18)` is `Dec`'s form, `DECIMAL(38, 18)` on DuckDB and SQL Server | Give each `Sql.Numeric` column its precision and scale |
| A captured `Sql.Numeric` | DuckDB, MySQL, SQL Server | Bound in the engine's widest form: `DECIMAL(38, 18)` (MySQL `DECIMAL(65, 30)`). A value with more places or integer digits is a `Bind` error before anything is sent, never rounded | Round it in Roc first, or compare in Roc after the read |
| `Sql.Numeric` arithmetic in a lambda | MySQL, SQL Server | MySQL refuses `*` and a `round_to` whose places are captured; SQL Server refuses `+`, `-`, `*` and `round_to` (comparisons and unary `-` stay). The build stops; MySQL's `round_to` with captured places when the statement renders ([below](#exact-decimals-on-the-other-dialects)) | Do the arithmetic in Roc after the read, or use `Dec` |
| `Sql.Numeric` | SQLite | No exact decimal type: every `Sql.Numeric` stops the build | Store an `I64` in fixed units (cents), or an `F64` |

The dialect pages give the other differences ([DuckDB](duckdb.md), [MySQL](mysql.md), [SQL Server](mssql.md)).

## `Postgres.Timestamptz`

`==` and the four orders compare the instant, as PostgreSQL does. So two values with different offsets can be `==` and still have a different `to_str`. When the offset matters to you, compare `offset_minutes` too. `from_str` needs an offset (`Z`, `+02`, `+05:30`): a text with no offset names no instant, so it is refused. A value read from the database has offset 0: the session's time zone is UTC.

<!-- snippet: docs/guide/snippets/timestamptz.roc#compare -->
```roc
a = Postgres.Timestamptz.from_str("2026-11-25T12:00:00+02:00") ?? Postgres.Timestamptz.from_micros(0)

b = Postgres.Timestamptz.from_str("2026-11-25T10:00:00Z") ?? Postgres.Timestamptz.from_micros(0)

# One instant, two offsets: `==` is true, the text differs.
expect a == b
expect a.to_str() != b.to_str()
# When the offset matters, compare it too.
expect a.offset_minutes() == 120 and b.offset_minutes() == 0
# A text with no offset names no instant: it is refused.
expect Postgres.Timestamptz.from_str("2026-11-25T10:00:00").is_err()
```

## Exact decimals of any size

`Sql.Numeric` is PostgreSQL's `numeric`: an exact number of any size that keeps its scale (`1.50` has two places). Use it where `Dec`'s 18 places or 20 integer digits do not fit, or where the scale is part of the value (money). The column is `NUMERIC`, of any precision; `Def.numeric(|r| r.total, 12, 2)` makes it `NUMERIC(12, 2)`, and PostgreSQL then rounds a value with more places to 2 and refuses one with more than 10 integer digits. DuckDB, MySQL and SQL Server need `Def.numeric` and refuse some operations; SQLite has no form ([Exact decimals on the other dialects](#exact-decimals-on-the-other-dialects)).

<!-- snippet: docs/guide/snippets/numeric.roc#table -->
```roc
Invoice : { id : I64, total : Sql.Numeric, rate : Sql.Numeric }

invoices : Sql.Table(Pg, Invoice)
invoices = Sql.table("invoices")

# `total` is NUMERIC(12, 2); `rate` is NUMERIC, of any precision.
invoices_def : Sql.Defined(Pg)
invoices_def = invoices.define().identity(|i| i.id).numeric(|i| i.total, 12, 2).done()

# The amount due, rounded to cents by the database, as plain Roc would round it.
due : Sql.Numeric -> Sql.Prepared(Pg, List({ id : I64, due : Sql.Numeric }))
due = |least| Sql.from(invoices).filter(|i| i.total >= least).select(|i| { id: i.id, due: (i.total * i.rate).round_to(2) }).ready()

```

The arithmetic is PostgreSQL's, in plain Roc too, so a lambda gives the same value in the database and in the program:

| Operation | In a lambda | Scale of the result |
| --- | --- | --- |
| `a + b`, `a - b` | Yes | The larger of the two |
| `a * b` | Yes | The sum of the two (exact) |
| `-a` | Yes | The same |
| `a.round_to(s)` | Yes: `round(a, s)` | `s`; a tie goes away from zero (`2.5` to `3`, `-2.5` to `-3`) |
| `==`, `<`, `<=`, `>`, `>=` | Yes | By value: `1.5 == 1.50` |
| `/` | No: `Sql.Numeric` has no `div_by`, so it is a type error | PostgreSQL chooses the scale of a quotient by a rule of its own |
| `from_str`, `to_str`, `from_i64`, `from_dec`, `to_dec`, `scale` | No (compute them before or after the statement) | `to_str` keeps the scale; `to_dec` rounds to 18 places |

<!-- snippet: docs/guide/snippets/numeric.roc#values -->
```roc
num : Str -> Sql.Numeric
num = |text| Sql.Numeric.from_str(text) ?? Sql.Numeric.from_i64(0)

# `*` keeps every place: the scale is the sum of the two.
expect (num("19.99") * num("0.075")).to_str() == "1.49925"
# `round_to` rounds half away from zero.
expect (num("19.99") * num("0.075")).round_to(2).to_str() == "1.50"
# `+` and `-` keep the larger scale.
expect (num("123456789012345678901234567890.5") + num("0.50")).to_str() == "123456789012345678901234567891.00"
# Equal by value; the text keeps the scale.
expect num("1.5") == num("1.50")
expect num("1.5").to_str() != num("1.50").to_str()
# No exponent, no `NaN`.
expect Sql.Numeric.from_str("1e3").is_err()
```

A captured value binds as its text, `$1::NUMERIC`. PostgreSQL's `NaN` and `Infinity` are not `Sql.Numeric` values: reading one is a `Decode` error. PostgreSQL has no negative zero, and neither has `Sql.Numeric`: `-0.00` is `0.00`. A nested list (a list field read from another table) cannot hold a `Sql.Numeric`: the build stops (`the column type Sql.Numeric in a nested list has no form yet`), as for a `Dec`. A list column of `Sql.Numeric` (`NUMERIC[]`) reads back exactly ([Lists on PostgreSQL](#lists-on-postgresql)).

## Exact decimals on the other dialects

DuckDB, MySQL and SQL Server have `DECIMAL(p, s)` and no `NUMERIC` of any precision, and their arithmetic does not always give PostgreSQL's (and Roc's) result. So a `Sql.Numeric` column needs `Def.numeric(c, p, s)` there, a captured value takes one fixed form, and each operation that the engine gets wrong is refused (03 R406 to R411):

| Item | PostgreSQL | DuckDB | MySQL | SQL Server | SQLite |
| --- | --- | --- | --- | --- | --- |
| A column | `NUMERIC`, or `NUMERIC(p, s)` | `DECIMAL(p, s)`, `p` at most 38 | `DECIMAL(p, s)`, `p` at most 65, `s` at most 30 | `DECIMAL(p, s)`, `p` at most 38 | Refused |
| Without `Def.numeric` | `NUMERIC` | Refused | Refused | Refused | Refused |
| `Def.numeric(c, 39, 18)` | `NUMERIC(39, 18)` | `DECIMAL(38, 18)`, as `Dec` | `DECIMAL(39, 18)` | `DECIMAL(38, 18)`, as `Dec` | Refused, with `Dec`'s text |
| A captured value | `$1::NUMERIC` | `$1::DECIMAL(38, 18)` | `CAST(? AS DECIMAL(65, 30))` | `CAST(@p1 AS DECIMAL(38, 18))` | Refused |
| A captured value that does not fit | None | More than 18 places or 20 integer digits: a `Bind` error, nothing sent, never rounded | More than 30 places or 35 integer digits: the same | As DuckDB | |
| `==`, `<`, `<=`, `>`, `>=` | Yes | Yes | Yes | Yes | |
| `+`, `-` | Yes | Yes | Yes (an overflow is error 1690) | Refused | |
| Unary `-` | Yes | Yes | Yes | Yes | |
| `*` | Yes | Yes (a scale above 38 is an error) | Refused | Refused | |
| `round_to(x, s)` | Yes | Yes | Yes when `s` is a number in the code; refused when it is captured | Refused | |
| A cell | Text or an integer | The driver gives `Text` of the digits with the scale (`3.37500`), or `Int`; a `Real` is a `Decode` error | The same | The same | |

A refused operation stops the build with `` `Sql.Numeric.times` has no exact form on mysql: .. `` ([errors](errors.md#refused-translations)): do the arithmetic in Roc after the read (`Sql.Numeric` is exact there), or use `Dec`. On DuckDB a captured value has 18 places, so `price * k` has the scale of `price` plus 18: an equal value with another text ([DuckDB](duckdb.md#exact-decimals)). Each dialect page has the details: [DuckDB](duckdb.md#exact-decimals), [MySQL](mysql.md#exact-decimals), [SQL Server](mssql.md#exact-decimals), [SQLite](sqlite.md#exact-decimals).

## Native enum and domain columns

A tag union without payloads is a `TEXT` column with a `CHECK` of its tag names. A database made by hand often has its own types instead: an enum (`CREATE TYPE mood AS ENUM ..`) or a domain (`CREATE DOMAIN ..`). On PostgreSQL, `Postgres.native_type(proxy, name, Code.prim(T.is_eq))` maps a Roc type `T` of your own to such a type (`==` on it becomes SQL `=`), and the plugin `Postgres.native_types(types, setup)` adds the mappings and the statements that make the types to the config:

<!-- snippet: docs/guide/snippets/native.roc#types -->
```roc
## `CREATE TYPE mood AS ENUM ('Calm', 'Happy', 'Sad')`: the labels are tag names.
## Opaque, so `==` (its own `is_eq`) reaches the translator by name; its
## codecs write and read the label.
Mood :: [Calm, Happy, Sad].{
	from_tag : [Calm, Happy, Sad] -> Mood
	from_tag = |t| Mood.(t)

	tag : Mood -> [Calm, Happy, Sad]
	tag = |Mood.(t)| t

	to_str : Mood -> Str
	to_str = |Mood.(t)| match t {
		Calm => "Calm"
		Happy => "Happy"
		Sad => "Sad"
	}

	from_str : Str -> Try(Mood, [NotALabel(Str)])
	from_str = |text| match text {
		"Calm" => Ok(Mood.(Calm))
		"Happy" => Ok(Mood.(Happy))
		"Sad" => Ok(Mood.(Sad))
		_ => Err(NotALabel(text))
	}

	is_eq : Mood, Mood -> Bool
	is_eq = |Mood.(a), Mood.(b)| a == b

	## Bound as its label, `$1::mood`.
	encoder_for : Sql.BindFormat -> (Mood, List(U8) -> Try(List(U8), []))
	encoder_for = |_| |v, out| Sql.bind_text(v.to_str(), out)

	parser_for : encoding -> (state -> Try({ value : Mood, rest : state }, err))
		where [encoding.parse_str : encoding, state -> Try({ value : Str, rest : state }, err), encoding.invalid_value : encoding, state -> err]
	parser_for = |encoding| |state| {
		got = encoding.parse_str(state)?
		match Mood.from_str(got.value) {
			Ok(v) => Ok({ value: v, rest: got.rest })
			Err(_) => Err(encoding.invalid_value(state))
		}
	}
}

## `CREATE DOMAIN positive_int AS integer CHECK (VALUE > 0)`: an opaque `I32`.
PositiveInt :: I32.{
	from_value : I32 -> PositiveInt
	from_value = |v| PositiveInt.(v)

	value : PositiveInt -> I32
	value = |PositiveInt.(v)| v

	is_eq : PositiveInt, PositiveInt -> Bool
	is_eq = |PositiveInt.(a), PositiveInt.(b)| a == b

	## Bound as its digits, `$1::positive_int`; read as an `I32`.
	encoder_for : Sql.BindFormat -> (PositiveInt, List(U8) -> Try(List(U8), []))
	encoder_for = |_| |PositiveInt.(v), out| Sql.bind_text(v.to_str(), out)

	parser_for : encoding -> (state -> Try({ value : PositiveInt, rest : state }, err))
		where [encoding.parse_i32 : encoding, state -> Try({ value : I32, rest : state }, err)]
	parser_for = |encoding| |state| {
		got = encoding.parse_i32(state)?
		Ok({ value: PositiveInt.(got.value), rest: got.rest })
	}
}

mood_type : Code.Proxy(Mood)
mood_type = Code.proxy()

positive_int_type : Code.Proxy(PositiveInt)
positive_int_type = Code.proxy()

## The config: each Roc type and the SQL name of its type, and the statements
## that make the types (`Sql.setup`).
config : Sql.Config
config = Postgres.config([
	Postgres.native_types(
		[Postgres.native_type(mood_type, "mood", Code.prim(Mood.is_eq)), Postgres.native_type(positive_int_type, "positive_int", Code.prim(PositiveInt.is_eq))],
		["CREATE TYPE mood AS ENUM ('Calm', 'Happy', 'Sad')", "CREATE DOMAIN positive_int AS integer CHECK (VALUE > 0)"],
	),
])

App :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| config
}

Pg : Sql.Db(App, Postgres.Caps({ native_types : {} }))

```

A column of a mapped type is written with the type's name in DDL, with no `CHECK` of the package (the database checks the labels or the domain's rule), and a captured value binds with a cast to it:

<!-- snippet: docs/guide/snippets/native.roc#table -->
```roc
Person : { id : I64, mood : Mood, age : Try(PositiveInt, [Null]) }

people : Sql.Table(Pg, Person)
people = Sql.table("people")

# `"mood" mood NOT NULL`, `"age" positive_int`: no CHECK of the package.
people_def : Sql.Defined(Pg)
people_def = people.define().identity(|p| p.id).done()

# A captured value binds as `$1::mood`.
in_mood : Mood -> Sql.Prepared(Pg, List(I64))
in_mood = |m| Sql.from(people).filter(|p| p.mood == m).select(|p| p.id).ready()

```

| Rule | Why |
| --- | --- |
| The Roc type is opaque (`::`), with `is_eq` written by hand (`is_eq = \|Mood.(a), Mood.(b)\| a == b`); `native_type` takes `Code.prim(Mood.is_eq)` | A function of an opaque type reaches the translator by name, so `m == p.mood` in a lambda becomes SQL `=` through it. The translator reads the body of a nominal (`:=`) type's `is_eq`, a `match` with no SQL form, and a derived `is_eq : _` has no name for `Code.prim`. A structural `[Calm, Happy]` stays a `TEXT` column with a `CHECK` |
| A value in a lambda is a captured value (`in_mood(Mood.from_tag(Happy))`), not `Mood.from_tag(Happy)` written inside the lambda | A call of the type's own function inside a lambda has no SQL form |
| An enum's tag names are its labels exactly, and its `encoder_for` and `parser_for` write and read the label as text (`Sql.bind_text`, `parse_str`); a domain's read its base type (`parse_i32`) | A derived codec of an opaque type has no parameter form (`Bind({ message: "this value has no SQL parameter form", .. })`) |
| An enum with a label that is not a tag name (`in_progress`) is an opaque `Str` with its own `parser_for` and `encoder_for` (`Sql.bind_text`) | A label mapping is not designed yet; `MigrateCli import` writes such a type ([Migrations](migrations.md#start-from-an-existing-database)) |
| `name` is the SQL name as `format_type` writes it: `mood`, or `app.task_state` for a type outside the session's `search_path` | `verify!` compares the column's type in that form |
| PostgreSQL, DuckDB and MySQL take the plugin; on SQLite and SQL Server the config does not compile (`plugin conflict: the plugin native_types ..`) | SQLite has no such types; SQL Server has no enums and cannot `CAST` to an alias type (03 R415) |

On the other dialects:

| Dialect | Native types |
| --- | --- |
| PostgreSQL | Enums and domains, as above |
| DuckDB | Enums: `Postgres.native_type` and `Postgres.native_types` as on PostgreSQL, with `CREATE TYPE .. AS ENUM` as the setup statement; a slot is `$1::mood`. No domains: DuckDB's alias types read back as their base type, so `verify!` would report them ([DuckDB](duckdb.md#native-enum-types)) |
| MySQL | The column's own `ENUM('..')`: `Mysql.enum_type(proxy, labels, Code.prim(T.is_eq))` in `Postgres.native_types(types, [])`, with no setup statement; a captured value binds as its label ([MySQL](mysql.md#native-enum-columns)) |
| SQLite, SQL Server | None: the config does not compile ([errors](errors.md#schema-and-config-checks)); the message says that the plugin is for PostgreSQL, DuckDB and MySQL |

The setup statements are not in the snapshot or a plan. `Sql.setup({})` runs them (for tests); a migration file holds them by hand, at its top, as for a plugin ([Migrations](migrations.md#plugin-setup-statements)). A label added to an enum later (`ALTER TYPE .. ADD VALUE`) is a hand-written statement too, and it cannot be used in the transaction that adds it.

## Lists on PostgreSQL

A list column is an array (`BIGINT[]`, `TEXT[]`, `BOOLEAN[]`, `DOUBLE PRECISION[]`, `DATE[]`, ..). An insert writes a `List` value into it (an update sets it from a captured list of integers or of `Str`), and a query reads it back as a `List` of its item type, an empty array as `[]`. The driver gives the array to the package as the text of a JSON array, so a raw query (`Sql.Unchecked.query`, [Queries](queries.md#raw-sql-sqlunchecked)) reads arrays of `SMALLINT`, `INTEGER`, `BIGINT`, `REAL`, `DOUBLE PRECISION`, `BOOLEAN`, `TEXT`, `VARCHAR`, `CHAR`, `NUMERIC`, `DATE`, `TIME`, `TIMESTAMP`, `TIMESTAMPTZ`, `UUID` and `JSONB` too.

| Value in the database | Read as `List(a)` |
| --- | --- |
| `{}` | `[]` |
| A `NULL` element | A `Decode` error (it names the element's column, `value`, not the list's); `List(Try(a, [Null]))` reads it as `Err(Null)` (a raw query only: a list column of nullable items has no column type) |
| A two-dimensional array, an array with bounds (`[2:3]={..}`), a float `NaN` or `Infinity` element | A `Decode` error that names the column: JSON has no form for them |

A `Str` read from an array column gets the JSON text (`["a","b"]`), not PostgreSQL's (`{a,b}`).

DuckDB's list columns (`T[]`) work the same way: a captured list is bound as JSON text and cast, and the driver gives a `LIST` cell as the text of a JSON array ([DuckDB](duckdb.md#lists)). SQLite, MySQL and SQL Server have no array type: use `Sql.JsonOf(List(a))`.

## The text of dates and times

`to_str` of `Sql.Date`, `Sql.Time` and `Sql.Timestamp` writes the package's fixed-width form: `2024-02-29`, `10:30:00.250000` and `2024-02-29T10:00:00.000000Z` (six places, a `T`, a `Z`). For a time and a timestamp, this is not PostgreSQL's text form (`10:30:00.25`, `2024-02-29 10:00:00`). Do not compare it with a text that the database wrote; compare the values.

## Dates and times on SQLite

SQLite has no date type. The package writes `Sql.Date`, `Sql.Time` and `Sql.Timestamp` as text of one fixed width, so text order is time order, and `<`, `<=`, `>`, `>=` and `==` in a lambda compare correctly. A value that another program wrote in another form (for example `CURRENT_TIMESTAMP`, which has no fraction and a space) compares wrongly with the package's values, and may not decode. Write dates through the package, or in its form: `YYYY-MM-DDTHH:MM:SS.ffffffZ`.
