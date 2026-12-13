# shop

A shop's JSON API on PostgreSQL, on basic-webserver (`PgServer`, one `Conn` for each request).

## What it shows

- Upserts on a key with `RETURNING`.
- A page and its total.
- A lookup on a `unique_index` of a nullable column.
- An order placed in one transaction (a short line rolls back the stock already taken).
- The latest order of each customer with `DISTINCT ON`.
- Best sellers ranked with a window function.

## Files

| File | What it holds |
| --- | --- |
| `Shop.roc` | The schema and the statements. |
| `server.roc` | The routes (listed at the top of the file) and the app. |
| `migrate.roc` | The migration tool (about 30 lines). |
| `Migrations.roc` | The list of the migration files; the tool writes it, and both the tool and the app import it. |
| `db/schema.sql` | The snapshot: the DDL text of the schema that the files make. |
| `db/migrations/` | The two numbered migration files (`0001_init.sql`, `0002_stock_and_barcodes.sql`). The second shows a change to a schema that has data: the `stock` column with a default and a check, a nullable column with a `unique_index`, new indexes. |

## Run it

It needs PostgreSQL 15. From the repository root:

```sh
docker run --rm -d --name shop-pg -p 127.0.0.1:5432:5432 -e POSTGRES_PASSWORD=shop -e POSTGRES_DB=shop postgres:15
export PGHOST=127.0.0.1 PGPORT=5432 PGPASSWORD=shop
roc examples/shop/migrate.roc -- up
roc examples/shop/server.roc
docker stop shop-pg
```

Then, for example:

```sh
curl -X PUT localhost:8000/products -d '{"sku":"MUG-1","name":"Mug","category":"kitchen","price":900,"stock":10}'
curl 'localhost:8000/products?page=1'
```

The server reads `PGHOST`, `PGPORT`, `PGUSER`, `PGPASSWORD` and `PGDATABASE` (default `shop`), and `HTTP_PORT` (default 8000). It also applies the migrations at start, so `up` is the step of a deploy that stops before the server when a file fails. Only `up` compares the database with the schema (`verify!`): the server leaves that check out, which keeps about 0.65 MB of code out of its binary. The driver sends no TLS: use it on the same host or a private network (see the [PostgreSQL driver](../../guide/postgres.md)).

## Migrations

The app has its own migration tool, `migrate.roc` (`MigrateCli` of the basic-cli adapters with the app's schema, files and connection), and its own `db/` folder: `db/schema.sql` is the snapshot, `db/migrations/` the numbered files that the tool wrote.

To change the schema, change the row types and the definitions in `Shop.roc`, then:

```sh
roc examples/shop/migrate.roc -- check                    # exit 1: the schema has changes that no file has
roc examples/shop/migrate.roc -- plan order_notes         # writes db/migrations/0003_order_notes.sql, db/schema.sql and Migrations.roc
roc examples/shop/migrate.roc -- up                       # applies the files that the database does not have
roc test examples/shop/migrate.roc                        # the snapshot check, for CI
```

Read the file that `plan` wrote. `plan` takes `--drop`, `--rename table.from=to` and `--rename-table old=new`; see the [migrations guide](../../guide/migrations.md). The tool also has `verify` (compare only), `files` (write `Migrations.roc` again) and `squash`. Its `up` logs in to PostgreSQL with the `PG*` variables above.

## Tests

- `scripts/all_tests.sh` runs `roc check` and `roc test` of `server.roc` and `migrate.roc`.
- The snapshot check: `scripts/snapshot_check.sh` runs `roc test` of `migrate.roc`, whose `expect Sql.check(snapshot, schema)` fails when the Roc schema has a change that no migration file has.
- `scripts/examples.sh postgres` (in the PostgreSQL jobs) makes a new database, applies the migrations with the tool, starts the server (whose start applies none), and runs `tests/shop_http.py`, which sends requests and compares each status and JSON body; `ok` or `FAIL` lines, exit 1 on a `FAIL`.
- The migration files' DDL also runs on PostgreSQL in CI (`tests/schema.py --snapshot`).
