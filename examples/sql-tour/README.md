# sql-tour

A tour of the query API with no platform, no database and no server. It defines one small shop (products, customers, orders) and prints each statement as the SQL of all five dialects: PostgreSQL, SQLite, DuckDB, MySQL and SQL Server. It is the best place to learn the query API: read the Roc code, then the script that it prints.

## What it shows

- The schema with typed keys ([Typed keys](../../guide/types.md#typed-keys)), checks, foreign keys and a `unique_index`.
- Reads with filters, joins, a left join, a subquery, groups, a page and its total, a window function.
- Inserts, updates and deletes.
- `returning`, upserts and `distinct_on` where the dialect has them (a dialect without a capability is a type error, so those sections show only the dialects that have it).

## Files

| File | What it holds |
| --- | --- |
| `main.roc` | The schema, the statements, and the code that prints each one on each dialect. |

The golden output is `tests/expected/main.txt`.

## Run it

```sh
roc examples/sql-tour/main.roc
```

It prints the script. No server needed. `roc` is the `reify` fork's compiler ([Setup](../../guide/setup.md)).

## Tests

`scripts/all_tests.sh` (part `apps`) runs `roc check` and `roc test` of `main.roc`, and compares its output with `tests/expected/main.txt`.
