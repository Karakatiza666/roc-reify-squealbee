# Types

A field of the row type is a column. `?:` and `Try(a, [Null])` are nullable columns.

| Roc | PostgreSQL | SQLite |
| --- | --- | --- |
| `Bool` | `BOOLEAN` | `INTEGER` 0 or 1 |
| `I8` to `I64`, `U8` to `U32` | `SMALLINT`, `INTEGER`, `BIGINT` (a `CHECK` keeps a narrower range) | `INTEGER` with a `CHECK` |
| `F32`, `F64` | `REAL`, `DOUBLE PRECISION` | `REAL` |
| `Dec` | `NUMERIC` | Refused: store an `I64` in fixed units, or an `F64` |
| `Str`, `List(U8)` | `TEXT`, `BYTEA` | `TEXT`, `BLOB` |
| A tag union with no payloads | `TEXT` with a `CHECK` of the tag names | The same |
| `Sql.Date`, `Sql.Time`, `Sql.Timestamp` | `DATE`, `TIME`, `TIMESTAMP` | `TEXT` in the package's fixed-width form |
| `Sql.Uuid`, `Sql.JsonOf(a)` | `UUID`, `JSONB` | `TEXT` (`JsonOf` has `CHECK (json_valid(..))`, which needs `json1`) |
| `Postgres.Timestamptz` | `TIMESTAMPTZ` | Refused |

Refused: `U64`, `I128`, `U128`, records, tuples, unions with payloads, nested nullables. The message names the type to use.

DuckDB, MySQL and SQL Server take the Roc types that PostgreSQL takes, and refuse the ones listed above; this table does not list their column types yet. Their pages give what differs: text and key columns, identity columns and `Postgres.Timestamptz`, which has no column type on MySQL and SQL Server ([DuckDB](duckdb.md), [MySQL](mysql.md), [SQL Server](mssql.md)). One range differs: a `Dec` column is `DECIMAL(38, 18)` on SQL Server and DuckDB, so it holds 20 digits before the point, not 21, and a larger value fails when it is written (SQL Server: error 8115).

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

## Dates and times on SQLite

SQLite has no date type. The package writes `Sql.Date`, `Sql.Time` and `Sql.Timestamp` as text of one fixed width, so text order is time order, and `<`, `<=`, `>`, `>=` and `==` in a lambda compare correctly. A value that another program wrote in another form (for example `CURRENT_TIMESTAMP`, which has no fraction and a space) compares wrongly with the package's values, and may not decode. Write dates through the package, or in its form: `YYYY-MM-DDTHH:MM:SS.ffffffZ`.
