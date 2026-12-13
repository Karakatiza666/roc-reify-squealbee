# Examples

Run each one from the repository root. `roc` is the `reify` fork's compiler (see [Setup](../guide/setup.md)).

| File | Platform | What it shows | How to run it |
| --- | --- | --- | --- |
| `main.roc` | none | A small shop (products, customers, orders): the schema with typed keys ([Typed keys](../guide/types.md#typed-keys)), checks, foreign keys and a `unique_index`; reads with filters, joins, a left join, a subquery, groups, a page and its total, a window function; inserts, updates, deletes; then `returning`, upserts and `distinct_on` where the dialect has them. Each statement is printed as the SQL of all five dialects: PostgreSQL, SQLite, DuckDB, MySQL and SQL Server. The best place to learn the query API. | `roc examples/main.roc` prints the script. No server needed. |
| `shop/` | basic-webserver | A shop's JSON API on PostgreSQL (`PgServer`, one `Conn` for each request). Upserts on a key with `RETURNING`, a page and its total, a lookup on a `unique_index` of a nullable column, an order placed in one transaction (a short line rolls back the stock already taken), the latest order of each customer with `DISTINCT ON`, best sellers ranked with a window function. `Shop.roc` holds the schema and the statements, `server.roc` the routes, `migrate.roc` the migration tool, `db/` the snapshot and two migration files. | Start PostgreSQL (below), then `roc examples/shop/migrate.roc -- up` and `roc examples/shop/server.roc`. Then, for example, `curl -X PUT localhost:8000/products -d '{"sku":"MUG-1","name":"Mug","category":"kitchen","price":900,"stock":10}'` and `curl 'localhost:8000/products?page=1'`. The routes are listed at the top of `server.roc`. |
| `tasks/` | basic-cli | A to-do list on the command line, on SQLite (`SqliteCli`). Each `add` is a transaction (the project is made when it is new, the task, its labels); a task with an outside reference is an upsert on a `unique_index` of a nullable column; `list` is a dynamic statement whose filters the command line chooses, with a page and its total; `next` keeps one task per project with a window function (SQLite has no `DISTINCT ON`); `stats` groups. `Tasks.roc` holds the schema and the statements, `cli.roc` the commands, `migrate.roc` the migration tool, `db/` the snapshot and two migration files. The app applies its migrations at start. | `roc examples/tasks/cli.roc -- add "Water the plants" --project home --due 2026-12-01`, then `-- list`, `-- done 1`, `-- next`, `-- stats`. The database is `tasks.sqlite` in the current folder, or `--db FILE`. No server needed. |

## Start here

1. `main.roc`, for the schema and query API. Read the Roc code and the SQL it prints.
2. `tasks/Tasks.roc`, then `tasks/cli.roc`: a complete app on basic-cli, with transactions and a dynamic statement.
3. `shop/Shop.roc`, then `shop/server.roc`: the same on basic-webserver and PostgreSQL, with one `Conn` for each request.
4. `tasks/migrate.roc` or `shop/migrate.roc`, and the `db/` folder next to it: how a schema change becomes a migration file.

## Migrations

Each app has its own migration tool, `migrate.roc` (about 30 lines: `MigrateCli` of the basic-cli adapters with the app's schema, files and connection), and its own `db/` folder: `db/schema.sql` is the snapshot (the DDL text of the schema that the files make), `db/migrations/` the numbered files that the tool wrote. `Migrations.roc` lists the files; the tool writes it, and both the tool and the app import it. Each app has two files, so that the second shows a change to a schema that has data: new columns (the shop's `stock` with a default and a check, a nullable column with a `unique_index` in each app), new indexes, and in `tasks/` a new table.

To change a schema, change the row types and the definitions in `Shop.roc` or `Tasks.roc`, then:

```sh
roc examples/tasks/migrate.roc -- check                   # exit 1: the schema has changes that no file has
roc examples/tasks/migrate.roc -- plan due_times          # writes db/migrations/0003_due_times.sql, db/schema.sql and Migrations.roc
roc examples/tasks/migrate.roc -- up tasks.sqlite         # applies the files that the database does not have
roc test examples/tasks/migrate.roc                       # the snapshot check, for CI
```

Read the file that `plan` wrote. `plan` takes `--drop`, `--rename table.from=to` and `--rename-table old=new`; see the [migrations guide](../guide/migrations.md). The tool also has `verify` (compare only), `files` (write `Migrations.roc` again) and `squash`. The shop's tool is the same, and its `up` logs in to PostgreSQL with `PGHOST`, `PGPORT`, `PGUSER`, `PGPASSWORD` and `PGDATABASE` (default `shop`).

## The engines

SQLite needs nothing: basic-cli bundles it. For the shop, PostgreSQL 15:

```sh
docker run --rm -d --name shop-pg -p 127.0.0.1:5432:5432 -e POSTGRES_PASSWORD=shop -e POSTGRES_DB=shop postgres:15
export PGHOST=127.0.0.1 PGPORT=5432 PGPASSWORD=shop
roc examples/shop/migrate.roc -- up
roc examples/shop/server.roc
docker stop shop-pg
```

The server reads the same variables, and `HTTP_PORT` (default 8000). It also applies the migrations at start, so `up` is the step of a deploy that stops before the server when a file fails. Only `up` compares the database with the schema (`verify!`): the server leaves that check out, which keeps about 0.65 MB of code out of its binary. The driver sends no TLS: use it on the same host or a private network (see the [PostgreSQL driver](../guide/postgres.md)).

## How the apps are tested

- `scripts/all_tests.sh` runs `roc check` and `roc test` of every app (the expects next to the code: the SQL text of a statement, the parsing of the arguments), and `main.roc` against its golden output `tests/expected/main.txt`.
- The snapshot check: `scripts/snapshot_check.sh` runs `roc test` of each `migrate.roc`, whose `expect Sql.check(snapshot, schema)` fails when the Roc schema has a change that no migration file has.
- `scripts/examples.sh sqlite` (in the SQLite jobs of `scripts/ci_local.sh` and CI): applies the migrations of `tasks/` to a new file, twice (the second runs no file), then runs `cli.roc -- check`, which adds, lists, finishes and counts tasks and compares each result with the value it must be. It prints one `ok` or `FAIL` line each, and exits 1 on a `FAIL`.
- `scripts/examples.sh postgres` (in the PostgreSQL jobs): makes a new database, applies the migrations of `shop/` with its tool, starts the server (whose start applies none), and runs `tests/shop_http.py`, which sends requests and compares each status and JSON body; `ok` or `FAIL` lines, exit 1 on a `FAIL`.
- The migration files' DDL also runs on SQLite 3.37.2 and the runner's SQLite (`tests/schema.py --snapshot`).

## Files that moved to `tests/`

Programs that only serve the tests are in `tests/`: `tests/e2e/` (the end-to-end checks of reads, writes, transactions and migrations on both platforms and every engine, and the race of two migration runners), `tests/search/` (the checks of a dynamic search), `tests/snapshot/` (the two-dialect migration tool with its schema, which the snapshot check's teeth test changes) and `tests/types/` (the database types).
