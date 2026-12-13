# The guide

The user guide of roc-reify-squealbee, page by page, with each section. The API reference (each function and type, from the doc comments) is a separate site: `scripts/api_docs.sh` builds it, and the workflow `.github/workflows/docs.yml` puts the reference of `main` on the project's GitHub Pages site ([README](../README.md#the-guide)).

## Start

New to squealbee? Read the [tutorial](../tutorial/README.md) first: seven short apps that teach the basics this guide builds on.

| Page | Sections |
| --- | --- |
| [Setup](setup.md) | [What you need](setup.md#what-you-need); [The packages](setup.md#the-packages); [Database types](setup.md#database-types); [Connect and run](setup.md#connect-and-run); [Notes on this compiler](setup.md#notes-on-this-compiler) |

## Write the app

| Page | Sections |
| --- | --- |
| [Queries](queries.md) | [One row, one value: `ready_one`, `ready_single`, `ready_value`](queries.md#one-row-one-value-ready_one-ready_single-ready_value); [One row for each key: `distinct_on`](queries.md#one-row-for-each-key-distinct_on); [The database clock](queries.md#the-database-clock); [Text search](queries.md#text-search); [Reusable pieces](queries.md#reusable-pieces); [Functions in lambdas](queries.md#functions-in-lambdas); [Related rows as a list](queries.md#related-rows-as-a-list); [Run-time values](queries.md#run-time-values); [Shared bases](queries.md#shared-bases); [Dynamic statements](queries.md#dynamic-statements); [Sequences and round trips](queries.md#sequences-and-round-trips); [Raw SQL: `Sql.Unchecked`](queries.md#raw-sql-sqlunchecked), with [Rows of any shape](queries.md#rows-of-any-shape) and [Scripts](queries.md#scripts) |
| [Writes](writes.md) | Insert, upsert, update, delete, `returning`; [One row in, one value out: `returning_one`](writes.md#one-row-in-one-value-out-returning_one); [Keys and columns that the database makes](writes.md#keys-and-columns-that-the-database-makes) |
| [Types](types.md) | The column type of each Roc type; [Keys](types.md#keys), a pointer; [What differs between dialects](types.md#what-differs-between-dialects); [`Postgres.Timestamptz`](types.md#postgrestimestamptz); [Exact decimals of any size](types.md#exact-decimals-of-any-size) (`Sql.Numeric`); [Exact decimals on the other dialects](types.md#exact-decimals-on-the-other-dialects); [Native enum and domain columns](types.md#native-enum-and-domain-columns); [Lists on PostgreSQL](types.md#lists-on-postgresql); [The text of dates and times](types.md#the-text-of-dates-and-times); [Dates and times on SQLite](types.md#dates-and-times-on-sqlite) |
| [Keys and foreign keys](keys.md) | [The idea](keys.md#the-idea); [Primary keys](keys.md#primary-keys), with [A generated key: `identity`](keys.md#a-generated-key-identity) and [A given key: `primary_key`](keys.md#a-given-key-primary_key); [The type of the key column](keys.md#the-type-of-the-key-column), with [A column type of your own](keys.md#a-column-type-of-your-own); [Foreign keys](keys.md#foreign-keys), with [A foreign key that may be absent](keys.md#a-foreign-key-that-may-be-absent), [A key to a unique column, a table of another schema](keys.md#a-key-to-a-unique-column-a-table-of-another-schema) and [Order, and cycles](keys.md#order-and-cycles); [Composite keys](keys.md#composite-keys), with [Many to many](keys.md#many-to-many); [Keys in Roc code](keys.md#keys-in-roc-code); [What the types do not catch](keys.md#what-the-types-do-not-catch); [When an alias row is fine](keys.md#when-an-alias-row-is-fine); [Moving an existing schema](keys.md#moving-an-existing-schema) |
| [Transactions](transactions.md) | `transaction!`; [Do not use the outer `Conn` in the body](transactions.md#do-not-use-the-outer-conn-in-the-body); [A body that goes on after a failed statement](transactions.md#a-body-that-goes-on-after-a-failed-statement); [Retries run the body again](transactions.md#retries-run-the-body-again) |
| [Migrations](migrations.md) | [The migration tool](migrations.md#the-migration-tool); [Start from an existing database](migrations.md#start-from-an-existing-database) (`import`, `adopt`); [The CI snapshot check](migrations.md#the-ci-snapshot-check), with [At start](migrations.md#at-start); [What `verify!` compares](migrations.md#what-verify-compares); [SQLite on basic-webserver](migrations.md#sqlite-on-basic-webserver); [Indexes without a long lock (PostgreSQL)](migrations.md#indexes-without-a-long-lock-postgresql); [Plugin setup statements](migrations.md#plugin-setup-statements); [What a plan writes](migrations.md#what-a-plan-writes), with [Tables of schemas](migrations.md#tables-of-schemas) |
| [Plugins](plugins.md) | [The database type and its config](plugins.md#the-database-type-and-its-config); [Keep the schema list in one module](plugins.md#keep-the-schema-list-in-one-module); [List a shape of every table](plugins.md#list-a-shape-of-every-table); [Setup statements](plugins.md#setup-statements); [Check a config from a test](plugins.md#check-a-config-from-a-test); [Rules](plugins.md#rules) |
| [Errors](errors.md) | [Type errors](errors.md#type-errors); [Refused translations](errors.md#refused-translations); [Schema and config checks](errors.md#schema-and-config-checks); [Run-time errors](errors.md#run-time-errors), with [What the server said](errors.md#what-the-server-said) and [Which key a unique error is about](errors.md#which-key-a-unique-error-is-about) |

## Drivers and platforms

| Page | Sections |
| --- | --- |
| [PostgreSQL driver](postgres.md) | [The config](postgres.md#the-config); [No TLS](postgres.md#no-tls); [Login methods](postgres.md#login-methods); [Session settings](postgres.md#session-settings); [Schemas and `search_path`](postgres.md#schemas-and-search_path); [From a URL](postgres.md#from-a-url); [Behind PgBouncer](postgres.md#behind-pgbouncer); [Named statements](postgres.md#named-statements); [SCRAM passwords](postgres.md#scram-passwords); [After a `Connection` error, let the `Conn` go](postgres.md#after-a-connection-error-let-the-conn-go); [Server errors](postgres.md#server-errors); [Statement timeouts and cancel requests](postgres.md#statement-timeouts-and-cancel-requests); [Text order follows the database's collation](postgres.md#text-order-follows-the-databases-collation); [The busy guard costs one round trip](postgres.md#the-busy-guard-costs-one-round-trip); [`ping!`](postgres.md#ping); [A driver of your own](postgres.md#a-driver-of-your-own) |
| [basic-webserver](basic-webserver.md) | [One `Conn` for each request](basic-webserver.md#one-conn-for-each-request); [A health check](basic-webserver.md#a-health-check); [At most 64 streams](basic-webserver.md#at-most-64-streams); [`max_handlers`](basic-webserver.md#max_handlers); [A crash ends the whole server](basic-webserver.md#a-crash-ends-the-whole-server); [The SCRAM nonce](basic-webserver.md#the-scram-nonce); [SQLite](basic-webserver.md#sqlite) |
| [Dialects and drivers](dialects.md) | [Drivers for DuckDB, MySQL and SQL Server](dialects.md#drivers-for-duckdb-mysql-and-sql-server); [The gaps on each dialect](dialects.md#the-gaps-on-each-dialect); [A dialect of your own](dialects.md#a-dialect-of-your-own): [`Spec`](dialects.md#spec), [`Adapter`](dialects.md#adapter), [`Migrations`](dialects.md#migrations), [A compiler of your own](dialects.md#a-compiler-of-your-own), [Changes before 0.0.1](dialects.md#changes-before-001) |

## The other dialects

| Page | Sections |
| --- | --- |
| [SQLite](sqlite.md) | [What is different](sqlite.md#what-is-different); [Server errors](sqlite.md#server-errors); [Scripts](sqlite.md#scripts); [Exact decimals](sqlite.md#exact-decimals); [What a driver may add](sqlite.md#what-a-driver-may-add); [Migrations](sqlite.md#migrations); [Case mappings nest only once before 3.46](sqlite.md#case-mappings-nest-only-once-before-346) |
| [DuckDB](duckdb.md) | [What is different](duckdb.md#what-is-different); [Migrations](duckdb.md#migrations); [Server errors](duckdb.md#server-errors); [Schemas](duckdb.md#schemas); [Exact decimals](duckdb.md#exact-decimals); [Lists](duckdb.md#lists); [Native enum types](duckdb.md#native-enum-types); [Scripts](duckdb.md#scripts); [What a driver gives and may add](duckdb.md#what-a-driver-gives-and-may-add) |
| [MySQL](mysql.md) | [What is different](mysql.md#what-is-different); [Server errors](mysql.md#server-errors), with [What a driver gives in `ServerFailure`](mysql.md#what-a-driver-gives-in-serverfailure); [Schemas](mysql.md#schemas); [Exact decimals](mysql.md#exact-decimals); [Native enum columns](mysql.md#native-enum-columns); [Scripts](mysql.md#scripts); [What a driver of this engine may add](mysql.md#what-a-driver-of-this-engine-may-add); [Migrations](mysql.md#migrations), with [After a failed section](mysql.md#after-a-failed-section) |
| [SQL Server](mssql.md) | [What is different](mssql.md#what-is-different); [Migrations](mssql.md#migrations); [Server errors](mssql.md#server-errors); [Schemas](mssql.md#schemas); [Exact decimals](mssql.md#exact-decimals); [Scripts](mssql.md#scripts); [What a driver of this engine may add](mssql.md#what-a-driver-of-this-engine-may-add) |

## Find a feature by name

Where a feature of the 0.0.2 work (PostgreSQL first, then the other dialects) is explained. [The gaps on each dialect](dialects.md#the-gaps-on-each-dialect) has the whole matrix.

| Topic | Section |
| --- | --- |
| The server's error fields (`detail`, `hint`, `constraint`, ..), `s.info()`, `Sql.error_text(e)` | [What the server said](errors.md#what-the-server-said); Server errors on [PostgreSQL](postgres.md#server-errors), [SQLite](sqlite.md#server-errors), [DuckDB](duckdb.md#server-errors), [MySQL](mysql.md#server-errors), [SQL Server](mssql.md#server-errors) |
| Several statements in one round trip (flights, `run_all!`) | [Sequences and round trips](queries.md#sequences-and-round-trips) |
| A text of several statements (`Sql.Unchecked.script`) | [Scripts](queries.md#scripts) (the rules of the five engines); [SQLite](sqlite.md#scripts), [DuckDB](duckdb.md#scripts), [MySQL](mysql.md#scripts), [SQL Server](mssql.md#scripts) |
| The health check `conn.ping!()` | [`ping!`](postgres.md#ping); [A health check](basic-webserver.md#a-health-check) |
| PgBouncer in transaction mode | [Behind PgBouncer](postgres.md#behind-pgbouncer) |
| A config from a connection URL (`from_url`) | [From a URL](postgres.md#from-a-url) |
| `application_name`, `settings`, `require_password` | [Session settings](postgres.md#session-settings); [Login methods](postgres.md#login-methods) |
| Tables of schemas (`Sql.table_in`) | [Schemas and `search_path`](postgres.md#schemas-and-search_path) (PostgreSQL); [DuckDB](duckdb.md#schemas); [MySQL](mysql.md#schemas) (a schema is a database); [SQL Server](mssql.md#schemas); [Tables of schemas](migrations.md#tables-of-schemas) (plans) |
| `Sql.Numeric` | [Exact decimals of any size](types.md#exact-decimals-of-any-size); [Exact decimals on the other dialects](types.md#exact-decimals-on-the-other-dialects) |
| `ready_single()` | [One row, one value](queries.md#one-row-one-value-ready_one-ready_single-ready_value) |
| Rows of a shape known at run time (`Sql.Unchecked.rows`) | [Rows of any shape](queries.md#rows-of-any-shape) |
| Arrays read back as a `List` | [Lists on PostgreSQL](types.md#lists-on-postgresql); [Lists](duckdb.md#lists) (DuckDB) |
| Named prepared statements (`conn.prepare!`) | [Named statements](postgres.md#named-statements) |
| Native enum and domain columns (`Postgres.native_type`, `Mysql.enum_type`) | [Native enum and domain columns](types.md#native-enum-and-domain-columns); [DuckDB](duckdb.md#native-enum-types); [MySQL](mysql.md#native-enum-columns) |
| A schema from an existing database (`MigrateCli import`, `adopt`) | [Start from an existing database](migrations.md#start-from-an-existing-database) |
| The optional fields a driver of SQLite, DuckDB, MySQL or SQL Server may give (`script!`, `Reply.columns`, `run_all!`, ..) | [SQLite](sqlite.md#what-a-driver-may-add); [DuckDB](duckdb.md#what-a-driver-gives-and-may-add); [MySQL](mysql.md#what-a-driver-of-this-engine-may-add); [SQL Server](mssql.md#what-a-driver-of-this-engine-may-add) |
