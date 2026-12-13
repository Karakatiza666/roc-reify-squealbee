# Examples

Three example projects, one folder each. Run them from the repository root with the pinned compiler ([Setup](../guide/setup.md)).

| Example | Platform | Database | In one line |
| --- | --- | --- | --- |
| [`sql-tour/`](sql-tour/README.md) | none | none | The query API: each statement of a small shop, printed as the SQL of all five dialects. |
| [`tasks/`](tasks/README.md) | basic-cli | SQLite | A to-do list on the command line: transactions, an upsert, a dynamic statement, a window function. |
| [`shop/`](shop/README.md) | basic-webserver | PostgreSQL | The shop's JSON API: one `Conn` for each request, an order in one transaction, `DISTINCT ON`. |

## Start here

New to squealbee? Read the [tutorial](../tutorial/README.md) first. Then:

1. [`sql-tour/`](sql-tour/README.md), for the schema and the query API. Read the Roc code and the SQL it prints.
2. [`tasks/`](tasks/README.md) (`Tasks.roc`, then `cli.roc`): a complete app on basic-cli, with transactions and a dynamic statement.
3. [`shop/`](shop/README.md) (`Shop.roc`, then `server.roc`): the same on basic-webserver and PostgreSQL, with one `Conn` for each request.
4. `migrate.roc` of `tasks/` or `shop/`, and the `db/` folder next to it: how a schema change becomes a migration file (see [Migrations in `tasks/`](tasks/README.md#migrations)).

## How the examples are tested

`scripts/all_tests.sh` runs `roc check` and `roc test` of every app, and the golden output of the tour. The details are in each README ([sql-tour](sql-tour/README.md#tests), [tasks](tasks/README.md#tests), [shop](shop/README.md#tests)).

Programs that only serve the tests are in `tests/`, not here: `tests/e2e/` (the end-to-end checks of reads, writes, transactions and migrations on both platforms and every engine, and the race of two migration runners), `tests/search/` (the checks of a dynamic search), `tests/snapshot/` (the two-dialect migration tool with its schema, which the snapshot check's teeth test changes) and `tests/types/` (the database types).
