# Plugins

A plugin adds functions, column types, statement transforms, run-time values, setup statements or session statements to a dialect, with no change to the package. `external/` has five example plugins (`Pgvector`, `Fts5`, `SoftDelete`, `Tenancy`, `CamelCase`), a helper (`Pushdown`) and a third dialect (`Toy`), written against the public API only.

| Plugin field | What it does | When it runs |
| --- | --- | --- |
| `functions` | A function with no body in the plugin's module (`Pgvector.cosine_distance`), lowered to an AST node | The translator, at compile time |
| `types` | An opaque column type; a value binds through its own `encoder_for` | The translator; binding at run time |
| `nodes` | How the plugin's `Ext` nodes are written, for each dialect | `ready()` |
| `transforms` | `Ast.Stmt -> Ast.Stmt`, with the table shapes of the config | `ready()` |
| `extras` | Run-time values by name (`conn.with_extra`) | Binding |
| `ddl` | Setup statements, rendered by `Sql.setup({})` | A constant, at compile time |
| `on_connect`, `transform_row` | Session statements; a change of each row before decoding | `connect!`, `run!` |

## The database type and its config

An app with plugins names its own dialect type: a nominal type whose `sql_config` gives the config. The capabilities of the plugins go in the database type, so a plugin's function on a database without it is a type error.

## Keep the schema list in one module

Put the database type, the config and the schema list in one module. Import it in the program that runs the queries, and in the CI snapshot test ([migrations](migrations.md#the-ci-snapshot-check)). The checks of `define()` (below) run where the schema list is evaluated, so then they run for each database type that you use, also when the app itself has no schema list. A program that has queries and no schema list is not checked.

<!-- snippet: docs/guide/snippets/AppDb.roc#module -->
```roc
## The database type, its config and its schema list, in one module. The app
## that runs the queries imports it, and so does the CI snapshot test
## (snapshot_check.roc). Each one evaluates `schema`, so the checks of
## `define()` run for this database type in both programs.
AppDb :: [].{

	## The app's dialect type: PostgreSQL with two plugins.
	Pg : Sql.Db(AppDialect, Postgres.Caps({ pgvector : {}, soft_delete : {} }))

	## Every table of `schema` has its shape here: soft delete has a
	## transform, and a transform sees only the tables listed here.
	config : Sql.Config
	config = Postgres.config_with([Pgvector.plugin, SoftDelete.plugin("deleted_at")], [Sql.shape(users), Sql.shape(posts)])

	users : Sql.Table(AppDb.Pg, User, NewUser)
	users = Sql.table("users")

	posts : Sql.Table(AppDb.Pg, Post, NewPost)
	posts = Sql.table("posts")

	schema : List(Sql.Defined(AppDb.Pg))
	schema = [
		users.define().identity(|u| u.id).done(),
		posts.define().identity(|p| p.id).references(|p| p.author, users, |u| u.id, Cascade).index(|p| p.author).done(),
	]
}

AppDialect :: {}.{
	sql_config : {} -> Sql.Config
	sql_config = |{}| AppDb.config
}

User : { id : I64, name : Str, deleted_at : Try(Sql.Timestamp, [Null]) }

NewUser : { name : Str, deleted_at : Try(Sql.Timestamp, [Null]) }

Post : { id : I64, author : I64, title : Str, deleted_at : Try(Sql.Timestamp, [Null]) }

NewPost : { author : I64, title : Str, deleted_at : Try(Sql.Timestamp, [Null]) }
```

## List a shape of every table

When a plugin of the config has transforms, list `Sql.shape(..)` of every table of the schema list in `config_with` (`Postgres.config_with`, `Sqlite.config_with`). A transform sees only the tables that the config lists. Soft delete or tenancy that does not see a table reads it with no filter: deleted rows, or another tenant's rows. So `define()` stops the build when a table has no shape (the message is in [errors](errors.md#schema-and-config-checks)). This applies to every plugin with transforms, also one that reads no shape (camelCase).

The queries of the app then get the plugins' changes:

<!-- snippet: docs/guide/snippets/plugins.roc#queries -->
```roc
## Soft delete adds `"deleted_at" IS NULL` to the read of `users`.
names : {} -> Sql.Prepared(AppDb.Pg, List(Str))
names = |{}| Sql.from(AppDb.users).select(|u| u.name).ready()

```

## Setup statements

`Sql.setup({})` gives the plugins' setup statements, such as `CREATE EXTENSION IF NOT EXISTS vector`. They are not in the snapshot or the migration plan: write the same statements at the top of the first migration file, or of the file that adds the plugin ([migrations](migrations.md#plugin-setup-statements)).

<!-- snippet: docs/guide/snippets/plugins.roc#setup -->
```roc
## `CREATE EXTENSION IF NOT EXISTS vector`: a constant, so it renders while
## the compiler runs. The snapshot and the migration plan do not have it.
setup : Sql.Prepared(AppDb.Pg, {})
setup = Sql.setup({})
```

## Check a config from a test

`Sql.config_problems(config, table, capabilities)` gives the same sentences as the check in `define()`: a capability of the type with no plugin in the config, and a table with no shape while a plugin has transforms. `Sql.conflicts(spec, plugins)` gives the conflicts between plugins. `[]` means no problem. Use them in a test or a tool, with no schema list:

<!-- snippet: docs/guide/snippets/plugins.roc#check -->
```roc
## The same checks as `define()`, from a test: no problem for this config.
expect Sql.config_problems(AppDb.config, "users", ["pgvector", "soft_delete"]) == []

## A capability with no plugin in the config is a problem (a "capability lie").
expect Sql.config_problems(AppDb.config, "users", ["tenancy"]) != []

## The plugins can be used together: no conflict.
expect Sql.conflicts(Postgres.spec, [Pgvector.plugin, SoftDelete.plugin("deleted_at")]) == []
```

## Rules

- Transforms never conflict: they run in the order of the plugin list, each on the output of the one before. Order the list when two transforms touch the same part of a statement.
- A conflict between plugins (one capability, extra, type or function twice; a function that the package translates; one node twice on a dialect) stops the build at the config constant.
- `on_connect` statements run when `connect!` acquires a connection. On basic-webserver, `SqliteServer` uses the platform's pool, so they reach only the one pooled connection that `connect!` acquired: do not rely on them there. `PgServer` and the basic-cli drivers open one session for each `Conn`, so there they reach every session.
