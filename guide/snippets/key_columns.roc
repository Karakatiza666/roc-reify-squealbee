# The column type of a key, on each dialect (guide/keys.md). The expects check
# the table of the guide. Run: roc test guide/snippets/key_columns.roc
app [] {
	roc: "nightly-reify-2026-12-08-2ceefc5",
	sql: "../../src/main.roc",
}

import sql.Sql
import sql.Postgres
import sql.Sqlite
import sql.Duckdb
import sql.Mysql
import sql.Mssql

Pg : Postgres.Db({})

Lite : Sqlite.Db({})

Duck : Duckdb.Db({})

My : Mysql.Db({})

Ms : Mssql.Db({})

# The key columns of one row: each storage type that a key is usually given.
Thing := { code : Sql.KeyOf(Thing, Str), small : Sql.KeyOf(Thing, I32), tiny : Sql.KeyOf(Thing, I16), uuid : Sql.KeyOf(Thing, Sql.Uuid), id : Sql.Key(Thing) }.{
	parser_for : _
}

# The `CREATE TABLE` of a table.
create_of : Sql.Defined(db) -> Str
create_of = |d| d.statements().first() ?? ""

pg_things : Sql.Table(Pg, Thing)
pg_things = Sql.table("things")

pg_thing : Sql.Defined(Pg)
pg_thing = pg_things.define().primary_key(|t| t.code).unique(|t| t.small).unique(|t| t.tiny).unique(|t| t.uuid).unique(|t| t.id).done()

lite_things : Sql.Table(Lite, Thing)
lite_things = Sql.table("things")

lite_thing : Sql.Defined(Lite)
lite_thing = lite_things.define().primary_key(|t| t.code).unique(|t| t.small).unique(|t| t.tiny).unique(|t| t.uuid).unique(|t| t.id).done()

duck_things : Sql.Table(Duck, Thing)
duck_things = Sql.table("things")

duck_thing : Sql.Defined(Duck)
duck_thing = duck_things.define().primary_key(|t| t.code).unique(|t| t.small).unique(|t| t.tiny).unique(|t| t.uuid).unique(|t| t.id).done()

my_things : Sql.Table(My, Thing)
my_things = Sql.table("things")

my_thing : Sql.Defined(My)
my_thing = my_things.define().primary_key(|t| t.code).unique(|t| t.small).unique(|t| t.tiny).unique(|t| t.uuid).unique(|t| t.id).done()

ms_things : Sql.Table(Ms, Thing)
ms_things = Sql.table("things")

ms_thing : Sql.Defined(Ms)
ms_thing = ms_things.define().primary_key(|t| t.code).unique(|t| t.small).unique(|t| t.tiny).unique(|t| t.uuid).unique(|t| t.id).done()

expect create_of(pg_thing).contains("\"code\" TEXT NOT NULL")
expect create_of(pg_thing).contains("\"small\" INTEGER NOT NULL")
expect create_of(pg_thing).contains("\"tiny\" SMALLINT NOT NULL")
expect create_of(pg_thing).contains("\"uuid\" UUID NOT NULL")
expect create_of(pg_thing).contains("\"id\" BIGINT NOT NULL")

expect create_of(lite_thing).contains("\"code\" TEXT NOT NULL")
expect create_of(lite_thing).contains("\"small\" INTEGER NOT NULL CHECK (\"small\" BETWEEN -2147483648 AND 2147483647)")
expect create_of(lite_thing).contains("\"tiny\" INTEGER NOT NULL CHECK (\"tiny\" BETWEEN -32768 AND 32767)")
expect create_of(lite_thing).contains("\"uuid\" TEXT NOT NULL")
expect create_of(lite_thing).contains("\"id\" INTEGER NOT NULL")

expect create_of(duck_thing).contains("\"code\" VARCHAR NOT NULL")
expect create_of(duck_thing).contains("\"small\" INTEGER NOT NULL")
expect create_of(duck_thing).contains("\"tiny\" SMALLINT NOT NULL")
expect create_of(duck_thing).contains("\"uuid\" UUID NOT NULL")
expect create_of(duck_thing).contains("\"id\" BIGINT NOT NULL")

expect create_of(my_thing).contains("`code` VARCHAR(255) COLLATE utf8mb4_0900_bin NOT NULL")
expect create_of(my_thing).contains("`small` INT NOT NULL")
expect create_of(my_thing).contains("`tiny` SMALLINT NOT NULL")
expect create_of(my_thing).contains("`uuid` CHAR(36) COLLATE ascii_bin NOT NULL")
expect create_of(my_thing).contains("`id` BIGINT NOT NULL")

expect create_of(ms_thing).contains("[code] NVARCHAR(450) COLLATE Latin1_General_100_BIN2 NOT NULL")
expect create_of(ms_thing).contains("[small] INT NOT NULL")
expect create_of(ms_thing).contains("[tiny] SMALLINT NOT NULL")
expect create_of(ms_thing).contains("[uuid] CHAR(36) COLLATE Latin1_General_100_BIN2 NOT NULL")
expect create_of(ms_thing).contains("[id] BIGINT NOT NULL")

main! = |_args| Ok({})
