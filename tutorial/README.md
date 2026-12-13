# Tutorial

squealbee is a typed SQL query builder for the `reify` fork of Roc. You write
queries as ordinary Roc lambdas, such as `|p| p.score >= min`. A lambda is never
called on Roc values: the compiler hands its body to a translator, which writes
SQL for the database that the table's type names, at compile time. Values that a
lambda captures become bound parameters. Keep that one idea in mind and the rest
follows.

The seven steps below are small apps that teach just enough to read the
[guide](../guide/README.md). They share one example, a blog with authors and posts.

## What you need

The pinned compiler, a nightly of the `reify` fork of Roc ([setup](../guide/setup.md)).
Nothing else: every step uses an in-memory SQLite database that basic-cli brings.
Run a step from the root of this repository:

```sh
roc tutorial/01-first-rows.roc
```

The output of each step is in `tutorial/expected/`. Each app is short; read the
comments in it first, then run it.

## The steps

1. [`01-first-rows`](01-first-rows.roc): a database type, a table, and a first insert and read.
2. [`02-lambdas-become-sql`](02-lambdas-become-sql.roc): `filter`, `order_by` and `select`, the SQL they become, and the same lambdas on another dialect.
3. [`03-values-from-outside`](03-values-from-outside.roc): captured values are bound parameters, so hostile text is harmless; `ready_one` and `NotFound`.
4. [`04-what-a-lambda-can-say`](04-what-a-lambda-can-say.roc): what a lambda may contain, and what the build refuses.
5. [`05-writes`](05-writes.roc): `update`, `delete`, and `returning_one` for a new id.
6. [`06-keys-and-joins`](06-keys-and-joins.roc): keys that know their table, `references`, and a `join`.
7. [`07-transactions-and-errors`](07-transactions-and-errors.roc): `transaction!`, rollback, and a database error as a value.

## Where next

- A real app creates its tables with migrations, not with `Sql.create` at start-up: [migrations](../guide/migrations.md).
- Connecting to PostgreSQL: [PostgreSQL](../guide/postgres.md).
- The pages for each topic: [queries](../guide/queries.md), [writes](../guide/writes.md), [types](../guide/types.md), [keys](../guide/keys.md), [transactions](../guide/transactions.md), [errors](../guide/errors.md).
- Other databases: [dialects and drivers](../guide/dialects.md).
