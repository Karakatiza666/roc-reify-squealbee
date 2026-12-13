# tasks

A to-do list on the command line, on SQLite (`SqliteCli` of the basic-cli adapters). SQLite needs nothing: basic-cli bundles it, so no server is needed.

## What it shows

- Each `add` is a transaction: the project is made when it is new, then the task, then its labels.
- A task with an outside reference is an upsert on a `unique_index` of a nullable column.
- `list` is a dynamic statement whose filters the command line chooses, with a page and its total.
- `next` keeps one task per project with a window function (SQLite has no `DISTINCT ON`).
- `stats` groups.
- The app applies its migrations at start.

## Files

| File | What it holds |
| --- | --- |
| `Tasks.roc` | The schema and the statements. |
| `cli.roc` | The commands (the app). |
| `migrate.roc` | The migration tool (about 30 lines). |
| `Migrations.roc` | The list of the migration files; the tool writes it, and both the tool and the app import it. |
| `db/schema.sql` | The snapshot: the DDL text of the schema that the files make. |
| `db/migrations/` | The two numbered migration files (`0001_init.sql`, `0002_tags_and_refs.sql`). The second shows a change to a schema that has data: a nullable column with a `unique_index`, new indexes and a new table. |

## Run it

From the repository root:

```sh
roc examples/tasks/cli.roc -- add "Water the plants" --project home --due 2026-12-01
roc examples/tasks/cli.roc -- list
roc examples/tasks/cli.roc -- done 1
roc examples/tasks/cli.roc -- next
roc examples/tasks/cli.roc -- stats
```

The database is `tasks.sqlite` in the current folder, or `--db FILE`.

## Migrations

The app has its own migration tool, `migrate.roc` (`MigrateCli` of the basic-cli adapters with the app's schema, files and connection), and its own `db/` folder: `db/schema.sql` is the snapshot, `db/migrations/` the numbered files that the tool wrote.

To change the schema, change the row types and the definitions in `Tasks.roc`, then:

```sh
roc examples/tasks/migrate.roc -- check                   # exit 1: the schema has changes that no file has
roc examples/tasks/migrate.roc -- plan due_times          # writes db/migrations/0003_due_times.sql, db/schema.sql and Migrations.roc
roc examples/tasks/migrate.roc -- up tasks.sqlite         # applies the files that the database does not have
roc test examples/tasks/migrate.roc                       # the snapshot check, for CI
```

Read the file that `plan` wrote. `plan` takes `--drop`, `--rename table.from=to` and `--rename-table old=new`; see the [migrations guide](../../guide/migrations.md). The tool also has `verify` (compare only), `files` (write `Migrations.roc` again) and `squash`.

## Tests

- `scripts/all_tests.sh` runs `roc check` and `roc test` of `cli.roc` and `migrate.roc` (the expects next to the code: the SQL text of a statement, the parsing of the arguments).
- The snapshot check: `scripts/snapshot_check.sh` runs `roc test` of `migrate.roc`, whose `expect Sql.check(snapshot, schema)` fails when the Roc schema has a change that no migration file has.
- `scripts/examples.sh sqlite` (in the SQLite jobs of `scripts/ci_local.sh` and CI) applies the migrations to a new file, twice (the second runs no file), then runs `cli.roc -- check`, which adds, lists, finishes and counts tasks and compares each result with the value it must be. It prints one `ok` or `FAIL` line each, and exits 1 on a `FAIL`.
- The migration files' DDL also runs on SQLite 3.37.2 and the runner's SQLite (`tests/schema.py --snapshot`).
