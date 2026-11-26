# Phase 12.0 findings: engine probes and relays

Date: 2026-11-25. Engines: MySQL 8.4.13 with MySQL Shell 8.4.10 (image `mysql:8.4`), SQL Server 2022 16.0.4325.4 (RTM-CU28), Developer edition (image `mcr.microsoft.com/mssql/server:2022-latest`, local tests only), DuckDB v2.0.1 (CLI `.tmp/duckdb/v2.0.1/duckdb`).

This file records what Phase 12.0 (05 §15 row 12.0, 19 §8 row 12.0) built and found: the probes P1 to P15 of 19 §9.1 and the three relays of 03 R109 (19 §5). 03, 05 and 19 were not changed. A probe that changes a decision of 19 or 03 is a question Q-12.0.x in §5, with a provisional default; the design agent decides before 12.1 (03 R125). No Roc compiler and no test suite ran in this phase (another agent had the one heavy job).

## 1. What was built

| Item | Where |
| --- | --- |
| MySQL server: container `reify-mysql-local`, `--memory=1g --memory-swap=1g`, a free port on 127.0.0.1, a ready wait of at most 180 s, a random root password in `.tmp/mysql-local/` | `scripts/mysql_local.sh start \| stop \| status \| sql` |
| SQL Server: container `reify-mssql-local`, `--memory=2g --memory-swap=2g`, `MSSQL_MEMORY_LIMIT_MB=1536`, a free port on 127.0.0.1, a ready wait of at most 240 s, a random sa password in `.tmp/mssql-local/` | `scripts/mssql_local.sh start \| stop \| status \| sql` |
| Shared relay parts: the pipe loop, the connection map, the busy guard, the bounds | `tests/relay_common.py` |
| MySQL relay (`mysqlsh --py` in the container) | `tests/relay_mysql.py`, `tests/relay/mysqlsh_side.py` |
| SQL Server relay (`sqlcmd` in the container) | `tests/relay_mssql.py` |
| DuckDB relay (the pinned CLI) | `tests/relay_duckdb.py` |
| Smoke test per relay (16 steps) | `tests/relay_smoke.py`, `scripts/relay_smoke.sh mysql \| mssql \| duckdb` |

DuckDB needs no start script: the relay starts one CLI process per connection. The DuckDB pin (for `scripts/env.sh` in a later phase; this phase does not change tracked files):

| File | sha256 |
| --- | --- |
| `.tmp/duckdb/v2.0.1/duckdb-cli-linux-amd64.tar.gz` | `b676268be4d39e4e41a904442c9796c9914e645cc085c7505f048f2c992b5eca` |
| `.tmp/duckdb/v2.0.1/duckdb` | `47d96c334a04beb3b6b9d6571eb49b97af9f6ab2d4f96d4d8eb9a3f406962117` |

Measured on the engines: MySQL was ready after 7 s and used 202 MiB; SQL Server was ready after 5 s and used 898 MiB of its 2 GiB.

## 2. Probe table

"Branch" is the branch of 19 §9.1 that the result selects. "Changes" names a question of §5 when the result changes a decision of 19 or 03.

| Probe | Question (19 §9.1) | Result | Branch | Changes |
| --- | --- | --- | --- | --- |
| P1 | `mysqlsh --py` reads stdin, keeps one classic session, server-side `PREPARE`, error numbers | Yes, with three conditions (F-12.0.2): the connection is given on the command line (`--uri root@localhost --socket=..`) with `--passwords-from-stdin`; the first stdin line is the password; requests go only after the side prints its ready marker | `mysqlsh` relay (R109). Not the `mysql --xml` or protocol fallback | None |
| P2 | `sqlcmd` keeps a session over stdin batches; `FOR JSON PATH, INCLUDE_NULL_VALUES` after a CTE, a set operation, `ORDER BY .. OFFSET .. FETCH` | Yes for all three, and with `INTERSECT .. ORDER BY` and `OPTION (MAXRECURSION 0)` (`FOR JSON` goes before `OPTION`). Two `sqlcmd` faults need a work-around (F-12.0.4, F-12.0.5) | `sqlcmd` relay (R109). Not the TDS fallback | None |
| P3 | DuckDB `-json`: blobs, `NULL`, nested types; `PREPARE` and `EXECUTE` in the CLI | Yes. `NULL` is `null`; a BLOB is text with `\xHH` escapes; nested types are JSON. `NaN` and `Infinity` are bare tokens. The JSON has no types, so the relay asks `DESCRIBE` (F-12.0.10) | `-json` relay. Not the `.mode line` fallback | None |
| P4 | DuckDB `CAST(CAST($1 AS JSON) AS BIGINT[])`, and `VARCHAR[]` items as text | Yes: `[1, 2, -9223372036854775808]`; text items with `'`, `"`, `\`, `,`, spaces, `é` and U+1F600 come back exact; `[]` gives an empty list; `IN (SELECT UNNEST(..))` and `list_contains` work | JSON cast form | None |
| P5 | MySQL `JSON_TABLE` column against a `utf8mb4_0900_bin` column: no "illegal mix of collations" | No error. In a database with default `utf8mb4_0900_bin` the `JSON_TABLE` column is `utf8mb4_0900_bin`; in a database with default `utf8mb4_0900_ai_ci` it is `utf8mb4_0900_ai_ci`, and the comparison with the binary column is still binary (`'A'` does not match `'a'`). `COLLATE utf8mb4_0900_bin` on the `JSON_TABLE` column also works | No `COLLATE` needed (adding it is safe) | None |
| P6 | SQL Server parameter limit of `sp_executesql` | 2,098 parameters run; 2,099 fail with error 180 "There are too many parameters in this EXECUTE statement. The maximum number is 2100." | `max_params` 2,098, as 19 G35 | None |
| P7 | SQL Server lossless UTF-8 byte count `DATALENGTH(CAST(x COLLATE Latin1_General_100_BIN2_UTF8 AS VARCHAR(MAX)))` | Exact for a parameter and for a column with the database default collation. Not exact for a column with `Latin1_General_100_BIN2`, the column collation of 19 R115 (6 bytes for `a😀é z`, which has 9). `COLLATE Latin1_General_100_CI_AS_SC_UTF8` is exact for every sample (F-12.0.8) | Neither branch as written: a third form | Q-12.0.1 |
| P8 | DuckDB `UUID` text is lower case; `now() AT TIME ZONE 'UTC'` | Yes: an upper-case input reads back lower case. `now() AT TIME ZONE 'UTC'` is a `TIMESTAMP` in UTC | `UUID` type; that UTC form | None |
| P9 | DuckDB `ALTER` on a column with an index; `ALTER TABLE .. ADD CONSTRAINT` | No: an explicit index blocks every `ALTER` of its table except `SET DEFAULT`, also inside the transaction that drops the index (F-12.0.11). `ADD CONSTRAINT .. CHECK` and `.. FOREIGN KEY`, `DROP CONSTRAINT` are not implemented; `ADD UNIQUE` and `ADD PRIMARY KEY` work on a table without an index. A copy of the table in one transaction works | G49 fallback (copy of the table), and `drop_dependents` does not help | Q-12.0.2 |
| P10 | DuckDB identity columns | No: `GENERATED BY DEFAULT AS IDENTITY`, `GENERATED ALWAYS AS IDENTITY` and `IDENTITY` are parser errors. `CREATE SEQUENCE` and `DEFAULT nextval('t_c_seq')` work, an explicit id is allowed | Sequence form (G36) | None |
| P11 | DuckDB `RETURNING` order of a multi-row insert | Input order for 50 and 5,000 shuffled rows, and for `INSERT .. SELECT` of 5,000 rows | `returning_in_order` default (true) | None |
| P12 | DuckDB `ON CONFLICT DO UPDATE` of an indexed column | Works for a `UNIQUE` column and for a column with `CREATE INDEX`: no refusal. New: two input rows with one conflict key in one statement give no error, and only the first row counts (F-12.0.13) | "Has it": no refusal of P12's case | Q-12.0.6 (the new case) |
| P13 | DuckDB `INSERT INTO t AS t1` | Works, also in `DO UPDATE SET`, its `WHERE` and `RETURNING t1.v` | Keep the alias (no lowering) | None |
| P14 | DuckDB error texts of 19 §2.8 | Table in F-12.0.12. Unique, foreign key, check, not null and the second writer process match the rules of §2.8 when read without case. A write-write conflict cannot happen through the CLI (one connection per process), so its text is not known | Classifier per F-12.0.12; `Serialization` not tested | Q-12.0.7, Q-12.0.8 |
| P15 | DuckDB `BEGIN TRANSACTION READ ONLY` | Yes (also `START TRANSACTION READ ONLY`). A write fails: `TransactionContext Error: Cannot write to database "g0" - transaction is launched in read-only mode` | `BEGIN TRANSACTION READ ONLY` (G43). Not the run-time refusal | None |

## 3. Findings

### F-12.0.1 Engine scripts

| Rule (user's machine rules) | How the scripts follow it |
| --- | --- |
| Memory | `docker run --memory=1g --memory-swap=1g` (MySQL, with `--innodb-buffer-pool-size=64M --performance-schema=OFF`); `--memory=2g --memory-swap=2g` and `MSSQL_MEMORY_LIMIT_MB=1536` (SQL Server). 19 §5.1 says 3 GB for SQL Server; 2 GB ran every probe |
| Ports | `-p 127.0.0.1:<free port>:<engine port>`; the port is in `.tmp/<engine>-local/port` |
| Secrets | `python3 secrets` writes the password to `.tmp/<engine>-local/password` (mode 600). It goes to `docker run` through `--env-file`, to `sqlcmd` through `SQLCMDPASSWORD`, to `mysqlsh` on its stdin; never on a command line |
| Time limits | The ready wait has 180 (MySQL) or 240 (SQL Server) steps of 1 s; each client call has `timeout 60` |
| Clean-up | `stop` is `docker rm -f -v`: the container and its anonymous volume |
| Names | `reify-mysql-local`, `reify-mssql-local` (or `MYSQL_CONTAINER`, `MSSQL_CONTAINER`) |

### F-12.0.2 P1: MySQL Shell in the container

| Observation | Effect on the relay |
| --- | --- |
| The image has `/root/.mylogin.cnf` and a `[client]` socket in `/etc/my.cnf`. `mysqlsh --py --file ..` connects at start as `root` with no password and stops at error 1045 before the script runs | The relay gives `--uri root@localhost --socket=/var/run/mysqld/mysqld.sock --passwords-from-stdin`; the script uses the shell's global `session` |
| The shell reads the password line with a buffer: lines sent at the same time are lost to the script | The relay waits for the side's ready line (U+001F `READY`) before the first request |
| `HOME` must be writable for the shell's log | `HOME` and `MYSQLSH_USER_CONFIG_HOME` are `/var/lib/mysql-files/relay` in the container |
| The shell prints a password prompt on stdout | The side writes each answer after U+001F `J`; other lines are skipped |
| MySQL 8.4 has no `@@in_transaction` (error 1193, "Unknown system variable") | The busy guard counts: `START TRANSACTION` or `BEGIN` opens; `COMMIT`, `ROLLBACK` (not `ROLLBACK TO`), DDL and deadlock 1213 close. 19 §5.1 "MySQL from `@@in_transaction`" is not possible |
| A deadlock (1213, "Deadlock found when trying to get lock; try restarting transaction") rolls back the whole transaction | As 19 G45 and G46. Checked with two relay connections in two threads |
| Binding | `SET @reify_q = _utf8mb4 X'..'`, `PREPARE reify_s FROM @reify_q`, `SET @reify_p1 = <literal>, ..`, `EXECUTE reify_s USING ..`, `DEALLOCATE PREPARE`. Text is `_utf8mb4 X'<hex>' COLLATE utf8mb4_0900_bin`, bytes `X'<hex>'`, a float `<repr>e0` (a plain `0.1` is `DECIMAL` in MySQL). 19 §5.1 says `SET @p1 = ?` with the shell's own substitution; hex literals do not depend on `sql_mode`. A statement without parameters runs as it is (`START TRANSACTION` is not preparable) |
| Wrong number of parameters | Error 1210 "Incorrect arguments to EXECUTE" |
| Cells | Integers `Int`; `DOUBLE` `Real`; `DECIMAL` text (`1.500000000000000000`); blobs `Bytes`; `DATETIME(6)` `2020-01-02 03:04:05.123456`; `TIME(6)` `03:04:05.500000`; `TINYINT` boolean `Int`. `JSON` reads back with sorted keys and one space after `:` and `,` (`{"a": [1], "b": 1}`); 19 §2.5 says "spaces removed" |
| The session sets `SET NAMES utf8mb4 COLLATE utf8mb4_0900_bin`. Without it a text value is `utf8mb4_0900_ai_ci` | As R115 |

### F-12.0.3 Statement shapes that the relays answer

| Request | MySQL | SQL Server | DuckDB |
| --- | --- | --- | --- |
| No parameters, no rows | As it is | As it is, in the batch (`SET`, `BEGIN TRANSACTION`, `SAVE TRANSACTION` stay in the session; inside `sp_executesql` they end with its scope) | As it is |
| Parameters or rows | Server-side `PREPARE` | `sp_executesql` with the G21 declarations | `PREPARE reify_s AS ..` and `EXECUTE reify_s(<literals>)` |
| Wrong number of parameters | Server: 1210 | The relay: `relay-params` (it reads the `@pN` outside quotes, 19 G21) | Server: `Invalid Input Error` "Values were not provided for the following parameters: 2" |
| `affected` | `get_affected_items_count()` | `@@ROWCOUNT` (F-12.0.5) | Change of `total_changes` from `.changes on` (`-json` prints nothing for `INSERT` or `UPDATE`) |

### F-12.0.4 P2: `sqlcmd` breaks long input lines

`sqlcmd` 18.7 adds a line break after each 4,096 bytes of an input line: `LEN(N'xxx..')` of 4,095 `x` gives 4,096, of 20,000 gives 20,004. A statement of 2,000 parameters fails with "Incorrect syntax near '206'".

The relay never sends a long line: the statement, the declaration list and each text or bytes value go as hex on lines of 1,000 characters into a `VARBINARY(MAX)` variable, then `CAST(.. AS NVARCHAR(MAX))` (UTF-16LE); each `@pN = @reify_aN` argument of `EXEC` is on a line of its own. It also gives `-x` (no `$(var)` substitution). A statement without parameters goes as it is only when no line is longer than 3,000 bytes, none is `GO` and none starts with `:` or `!!`.

### F-12.0.5 P2: an error ends the `sqlcmd` session for later statements of its batch

After an error, any later statement of the same batch (even `DECLARE` or `EXEC sp_set_session_context`) makes `sqlcmd` print "SqlState 24000, Invalid cursor state" for the rest of the session, and it shows no more results. A statement in a later batch is safe.

| Rule | Relay |
| --- | --- |
| The user's statement is the last statement of its batch | Yes |
| `@@ROWCOUNT` survives the end of a batch; `PRINT` sets it to 0 | The next batch is `SELECT CONCAT(NCHAR(31), N'RC ', @@ROWCOUNT, N' ', @@TRANCOUNT); PRINT NCHAR(31) + N'END';` |
| `-r1` sends errors and `PRINT` to stderr | The relay reads stdout to the `RC` line and stderr to the `END` line |
| Busy guard | `@@TRANCOUNT` from the `RC` line, exact |
| Deadlock victim (1205) | `@@TRANCOUNT` is 0 after it; the runner's `ROLLBACK` then gets 3903, as 19 G45 says. Checked with two relay connections in two threads |

### F-12.0.6 `sqlcmd` output

| Option or form | Result |
| --- | --- |
| `-h -1` with `-y 0` | Refused: "The -h and the -y 0 options are mutually exclusive" |
| `-y 0` | No header lines and no padding; with `-h -1 -y 8000` each line is padded to 8,000 characters |
| `FOR JSON` | One output line per 2,033 UTF-16 units; a space at the end of a part is kept. The relay joins the lines |
| `FOR JSON` values | Numbers as JSON numbers (`FLOAT` as `1.000000000000000e-001`, `DECIMAL` exact: the relay reads both as text and converts by type); `BIT` as `true`; `VARBINARY` as base64 text; `DATETIME2` as `2020-01-02T03:04:05.123456` (with `T`, unlike PostgreSQL's space) |
| Text grid (`OUTPUT`) with `-s` U+001F | One row per line; `NULL` is the text `NULL`; bytes `0x00FF`; `FLOAT` with 17 digits. The fixture rule of 19 §5.1 holds |
| Column types | `sys.dm_exec_describe_first_result_set(@sql, @params, 0)` in the same batch before the statement gives each column's type, also for an `OUTPUT` write. Without the types, base64 bytes and text, and grid numbers and text, cannot be told apart |

### F-12.0.7 P6: the parameter limit

`EXEC sp_executesql @q, @d, @p1 = .., ..` with 2,098 parameters runs; with 2,099 it fails with error 180. The relay calls `sp_executesql` from a batch, not as an RPC; the limit is the same 2,100 arguments, two of which are the statement and the declarations. `max_params` 2,098 holds.

### F-12.0.8 P7: a UTF-8 byte count on SQL Server

The text `a😀é z` has 9 UTF-8 bytes. `x` is a `NVARCHAR(MAX) COLLATE Latin1_General_100_BIN2` column, `c` a column with the database default collation `SQL_Latin1_General_CP1_CI_AS`.

| Form | Column `x` (BIN2) | Column `c` | Parameter |
| --- | ---: | ---: | ---: |
| `DATALENGTH(CAST(x COLLATE Latin1_General_100_BIN2_UTF8 AS VARCHAR(MAX)))` (19 G16) | 6 | 9 | 9 |
| The same with `CONVERT`, with `VARCHAR(8000)`, or on `NVARCHAR(450)` | 6 | | |
| `DATALENGTH(CAST(x COLLATE Latin1_General_100_CI_AS_SC_UTF8 AS VARCHAR(MAX)))` | 9 | 9 | 9 |

With `_CI_AS_SC_UTF8`, nine samples (empty, `a`, `é`, `€`, U+1F600, a text with U+0000, two spaces, U+FFFD with U+E000, and 9,000 `x` with U+1F600) give the exact byte count on a `BIN2` column, on a `BIN2` `NVARCHAR(450)` column, on the sum of the two, and on a parameter. The collation of a `CAST` target changes only the code page here, so a non-binary UTF-8 collation is safe. See Q-12.0.1.

### F-12.0.9 A `NULL` parameter and a `VARBINARY` column on SQL Server

19 G21 declares a `Null` parameter `NVARCHAR(1)`. `INSERT .. VALUES (@p1)` into a `VARBINARY(MAX)` column with that parameter fails: error 257 "Implicit conversion from data type nvarchar to varbinary(max) is not allowed". No one type converts into every column type:

| Declared type of the `NULL` | Columns that refuse it (error) |
| --- | --- |
| `NVARCHAR(1)`, `VARCHAR(1)` | `VARBINARY` (257) |
| `INT`, `BIT` | `DATE`, `DATETIME2`, `TIME`, `DATETIMEOFFSET` (206) |
| `VARBINARY(1)`, `BINARY(1)` | `FLOAT` (206), `DATE`, `DATETIME2`, `TIME`, `DATETIMEOFFSET` (257) |
| `SQL_VARIANT` | Every column (257) |

`CAST(@p1 AS VARBINARY(MAX))` with an `NVARCHAR(1)` `NULL` works. The smoke test writes the bytes slot that way. See Q-12.0.3.

### F-12.0.10 P3: DuckDB CLI output

| Item | Result |
| --- | --- |
| `NULL` | `null` |
| `BLOB` | Text: printable ASCII as it is, every other byte (and `\`) as `\xHH`. A `VARCHAR` is not escaped, so `'\x00'` text and the byte 0 look the same |
| Nested types | `LIST`, `STRUCT`, `MAP` and `JSON` as JSON values |
| `NaN`, `Infinity`, `-Infinity` | Bare tokens (not JSON). Python reads them; the relay passes them on as `Real`, which the app's JSON reader may refuse |
| `INSERT`, `UPDATE`, `DELETE` in `-json` mode | No output, so no count. `.changes on` prints `changes: n total_changes: m` after each statement |
| `PREPARE`, `EXECUTE`, `DEALLOCATE` | Work. DDL and transaction statements are not preparable ("CREATE_STATEMENT is not a preparable statement") |
| `duckdb_prepared_statements().result_types` | NULL for a statement that reads a table, also with an explicit column list; set for `SELECT 1, ..` and for `INSERT .. RETURNING` |
| `DESCRIBE <query>` | Gives each column's type without running the query. Not for `INSERT .. RETURNING` (parser error) |
| Time zone | The CLI uses the machine's zone (`Europe/Bucharest` here): a `TIMESTAMPTZ` reads back with `+02`. The relay sets `SET TimeZone = 'UTC'` (19 R123) |
| `AI_AGENT` | Removed from the environment, `-no-agent` and `DUCKDB_AGENT_MODE=0` given |

The relay reads the types with `DESCRIBE` (each `$N` written as its literal) for a `SELECT` or `WITH`, else from `result_types`; with no types it uses the JSON value's own kind.

### F-12.0.11 P9: `ALTER` in DuckDB 2.0.1

| Statement | Table with `PRIMARY KEY` only | Table with `PRIMARY KEY` and `CREATE INDEX` on `x` |
| --- | --- | --- |
| `ALTER COLUMN y TYPE BIGINT` (no key, no index on `y`) | Works | Dependency Error "Cannot alter entry "a" because there are entries that depend on it." |
| `ALTER COLUMN x TYPE BIGINT` (the indexed column) | | Catalog Error "Cannot change the type of this column: an index depends on it!" |
| `ALTER COLUMN id TYPE BIGINT` (the key) | Binder Error "Cannot change the type of a column that has a UNIQUE or PRIMARY KEY constraint specified" | Same |
| `ALTER COLUMN .. SET NOT NULL`, `DROP NOT NULL`, `RENAME COLUMN` | Works | Dependency Error |
| `ALTER COLUMN .. SET DEFAULT` | Works | Works |
| `ADD CONSTRAINT .. UNIQUE` | Works | Dependency Error |
| `ADD PRIMARY KEY` | Works (table without a key) | |
| `ADD CONSTRAINT .. CHECK`, `.. FOREIGN KEY`; `ADD COLUMN .. CHECK` | Not implemented | Not implemented |
| `DROP CONSTRAINT` | Not implemented | Not implemented |
| A column with a `FOREIGN KEY`: `TYPE` | Binder Error | |
| `RENAME TO` of a table that a foreign key references | Dependency Error | |
| `BEGIN; DROP INDEX a_x; ALTER COLUMN x TYPE BIGINT` | | Catalog Error (the index still counts in the transaction that drops it) |
| `DROP INDEX` committed, then `ALTER COLUMN x TYPE` | | Works |
| `BEGIN; CREATE TABLE a__new ..; INSERT INTO a__new SELECT ..; DROP TABLE a; ALTER TABLE a__new RENAME TO a; CREATE INDEX ..; COMMIT` | Works | Works |
| The same when another table has a foreign key to `a` | Catalog Error "Could not drop the table because this table is main key table of the table "c"" | |

DDL is transactional (`CREATE TABLE` then `ROLLBACK` leaves no table). See Q-12.0.2.

### F-12.0.12 P14: DuckDB error texts

The relay puts the text before the first `: ` into `code`, the rest into `message`.

| Case | `code` | `message` |
| --- | --- | --- |
| Primary key, one row | `Constraint Error` | `Duplicate key "id: 1" violates primary key constraint.` |
| `UNIQUE` column, one row | `Constraint Error` | `Duplicate key "k: 1" violates unique constraint.` |
| Key repeated inside one `INSERT`, or a key that a transaction wrote before | `Constraint Error` | `PRIMARY KEY or UNIQUE constraint violation: duplicate key "1, a"` |
| Named constraint `e3_named UNIQUE` | `Constraint Error` | `PRIMARY KEY or UNIQUE constraint violation: duplicate key "1"` (no name) |
| `NOT NULL` | `Constraint Error` | `NOT NULL constraint failed: e.n` |
| `CHECK` | `Constraint Error` | `CHECK constraint failed on table "e" with expression CHECK((c > 0))` |
| Foreign key, insert | `Constraint Error` | `Violates foreign key constraint because key "id: 99" does not exist in the referenced table` |
| Foreign key, delete of a referenced row | `Constraint Error` | `Violates foreign key constraint because key "r: 1" is still referenced by a foreign key in a different table. If this is ..` |
| A statement after an error in a transaction | `TransactionContext Error` | `Current transaction is aborted (please ROLLBACK)` |
| Write in a read-only transaction | `TransactionContext Error` | `Cannot write to database "g0" - transaction is launched in read-only mode` |
| A second process on one file | `IO Error` | `Could not set lock on file "<path>": Conflicting lock is held in <binary> (PID n) by user <name>. See also ..` |
| Write-write conflict | Not known: needs two connections of one process (Q-12.0.8) | |
| `SAVEPOINT s1` | `Parser Error` | `syntax error at or near "s1"` (G44 holds) |

19 §2.8 says `Unique` is `Duplicate key`: with case ignored, `duplicate key` matches all three unique forms. No form names the constraint (Q-12.0.7). The `IO Error` message holds a path, a PID and a user name, so a test must not compare it whole.

### F-12.0.13 DuckDB: the `COMMIT` of an aborted transaction, and a repeated upsert key

| Case | DuckDB 2.0.1 | PostgreSQL |
| --- | --- | --- |
| `BEGIN; INSERT (ok); INSERT (fails); COMMIT` | `COMMIT` succeeds, with no error and no rows kept | `COMMIT` answers with the tag `ROLLBACK` |
| `INSERT .. VALUES (1, ..v=3), (1, ..v=4) ON CONFLICT (id) DO UPDATE SET v = excluded.v` on an existing row 1 | No error, 1 row affected, `v` is 3: only the first input row counts | Error 21000 "ON CONFLICT DO UPDATE command cannot affect row a second time" |

The relay answers such a `COMMIT` with the tag `ROLLBACK` (it notes each failed statement inside a transaction), so the runner's existing rule (03 R43) applies. See Q-12.0.4 and Q-12.0.6.

### F-12.0.14 DuckDB: one process per database file

The CLI holds one connection, and a second process cannot open a file that a first process holds (F-12.0.12, `IO Error`). The relay gives each connection group its own file (connection 0 `g0.duckdb`, connections 1 and 2 `g1.duckdb`, ..). The second connection of a group is answered with the `IO Error` of the second process. So through the CLI:

| Test of 19 | Possible through the relay? |
| --- | --- |
| A second writer process fails at connect (§5.2, G48) | Yes: connection 2 after connection 1 |
| Two connections of one process: write-write conflict, retry (G46, G48, P14) | No |
| The busy guard | Yes, on one connection |

No `libduckdb` shared library is on the machine (no Python module either), and no network pull is allowed. See Q-12.0.8.

### F-12.0.15 Deadlocks through pipe mode

The pipe protocol is one request, then its answer. An app that waits for the answer of a blocked statement on connection 1 cannot send the statement on connection 2 that would close the cycle. So no deadlock and no write-write conflict can happen between two connections of one app through any relay. The deadlock codes were checked here with two relay connections in two Python threads (MySQL 1213 on the second statement to block; SQL Server 1205 on the first, then 3903 for its `ROLLBACK`). See Q-12.0.5.

## 4. The relay protocol

The relays speak the pipe protocol of `tests/e2e.py` (`examples/e2e/cli.roc`, `pipe_connection`). `tests/relay_common.py` has the shared parts.

| Item | Rule |
| --- | --- |
| Command line | `relay_X.py BINARY [ARGS..]` runs `BINARY ARGS..` (default `BINARY pipe`, as `tests/e2e.py`) and exits with its code. `relay_X.py --lines FILE` answers each line of `FILE` and prints the answers (used by the probes) |
| Line in | A request `{"sql", "params", "columns", "returns_rows"}` (connection 0, no busy guard), or `{"conn", "pinned", "request"}` |
| `Param` | `"Null"`, `{"Bool": b}`, `{"Int": n}`, `{"Real": x}`, `{"Text": s}`, `{"Bytes": [..]}`, `{"Typed": {"type_name", "text"}}` (bound as text) |
| Line out | `{"Reply": {"rows": [[{"name", "cell"}, ..], ..], "affected": n, "tag": t}}`, `{"Server": {"code", "message"}}`, or `"InTransaction"` |
| `Cell` | `"Null"`, `Int`, `Real`, `Text`, `Bytes`, `Bool` (SQL Server `BIT`, DuckDB `BOOLEAN`; MySQL gives `Int`), `Typed` (DuckDB nested types, as JSON text) |
| `affected` | 0 for a request with `returns_rows`, as `tests/e2e.py` |
| `tag` | The text before the first space of the statement; DuckDB's `COMMIT` of an aborted transaction is `ROLLBACK` (F-12.0.13) |
| `code` | MySQL and SQL Server: the error number. DuckDB: the error type (`Constraint Error`). The relay's own: `relay-timeout`, `relay-eof`, `relay-connect`, `relay-params`, `relay-bind`, `relay-rows`, `relay-protocol` |
| Connections | Group `(n + 1) // 2`: connection 0 alone, 1 and 2 together, 3 and 4 together. MySQL and SQL Server: database `reify_g<group>`, dropped and made again by the first connection of the group in each relay run. DuckDB: file `.tmp/relay-duckdb/<pid>/g<group>.duckdb`, removed at the end |
| Busy guard | An unpinned request on a connection inside a transaction is `"InTransaction"`. MySQL: the relay's count (F-12.0.2); SQL Server: `@@TRANCOUNT`; DuckDB: the relay's count |
| Bounds | 10,000 requests, 10,000 rows per answer, 64 MiB of output per request, 20 s per request. A request over its time limit kills the engine process (in the container too, by its PID file) and is answered `relay-timeout`; the next request opens a new connection. Checked: `SELECT SLEEP(10)` and `WAITFOR DELAY '00:00:10'` with a 3 s limit |
| Files | DuckDB files and `TMPDIR` under `.tmp/relay-duckdb/`; nothing under `/tmp` of the host. The containers mount only `tests/relay/` (MySQL, read only) |
| Engine side | MySQL: `tests/relay/mysqlsh_side.py` in `mysqlsh --py`. SQL Server: `sqlcmd -S localhost -U sa -C -I -x -r1 -y 0 -s <U+001F>`. DuckDB: `duckdb -no-agent -json -no-init -batch <file>` |

## 5. Questions (decided provisionally)

| # | Question | Provisional default | Why |
| --- | --- | --- | --- |
| Q-12.0.1 | P7: 19 G16 names `COLLATE Latin1_General_100_BIN2_UTF8` for `count_utf8_bytes` on SQL Server, which undercounts on a `BIN2` column. Refuse (the P7 branch) or another form? | Lower with `DATALENGTH(CAST(x COLLATE Latin1_General_100_CI_AS_SC_UTF8 AS VARCHAR(MAX)))`; the differential cases of G16 decide in 12.4 | Exact for every sample on `BIN2` columns, other columns and parameters (F-12.0.8). Only the code page of the cast target matters |
| Q-12.0.2 | P9: 19 G49 for DuckDB says in place with `drop_dependents: true`. DuckDB keeps the index in the transaction that drops it, so drop, alter and make again in one section fails | `alter` on DuckDB writes the copy of the table (create, insert, drop, rename, indexes again) in one transactional section for: any column change of a table with an index, a type change of a key or foreign key column, any `CHECK` or foreign key change, any dropped constraint. In place only for the rest (F-12.0.11). A table that a foreign key references needs the referencing tables copied too, as SQLite's rebuild | The copy works in one transaction; a no-transaction section only to drop an index would leave the schema in doubt on failure |
| Q-12.0.3 | F-12.0.9: a `Null` parameter declared `NVARCHAR(1)` does not go into a `VARBINARY` column | The T-SQL compiler casts every slot of SQL type bytes: `CAST(@pN AS VARBINARY(MAX))` (19 G22 already casts slots whose type is not the natural type of the `Param`) | No declared type of a `NULL` fits every column; the request has no slot types for the driver |
| Q-12.0.4 | F-12.0.13: DuckDB answers the `COMMIT` of an aborted transaction with success and keeps nothing (03 R43 wants `Db(RolledBack)`) | The DuckDB driver notes a failed statement inside a transaction and answers its `COMMIT` with the tag `ROLLBACK`, as PostgreSQL; the relay does this now | The runner already maps the tag `ROLLBACK` of a `COMMIT` to `Db(RolledBack)`; no runner change |
| Q-12.0.5 | F-12.0.15: the real deadlock and conflict tests of 19 G46 cannot run through pipe mode | The relay gets a test hook in 12.3 and 12.4: a request flag makes the relay run a scripted second session in a thread (the other lock order), so the app's connection meets a real deadlock and the runner retries. The pipe protocol does not change | The retry path of the runner is the thing under test; a protocol with two requests in flight changes `pipe_driver` |
| Q-12.0.6 | F-12.0.13: DuckDB applies only the first of two input rows with one conflict key in one upsert; PostgreSQL fails with 21000 | Document in DOC33, with a differential case listed as an expected difference on DuckDB | The builder cannot see repeated keys at compile time; a check before each upsert costs a query |
| Q-12.0.7 | F-12.0.12: DuckDB unique errors name no constraint; `Unique({ constraint })` needs one | `Unique({ constraint: "" })` on DuckDB, documented in DOC33 | The text has the key columns at best (`"k: 1"`), never the constraint name |
| Q-12.0.8 | F-12.0.14: the write-write conflict (19 G46, P14) needs two connections of one DuckDB process; the CLI has one | 12.2 tests `Serialization` only if a two-connection transport exists: `libduckdb.so` v2.0.1 through `ctypes`, as `tests/e2e.py` reads `libsqlite3` (needs the release file; no pull in 12.0). Else the classifier keeps the 19 §2.8 rule untested and DOC33 says so | No other offline way was found; `-serve`/`-connect` (`quack`) needs an extension that is not on the machine |

Decisions of 19 that the probes confirm, with no question: P1 and P2 (relays as R109), P5 (no `COLLATE`), P6 (2,098), P8, P10 (sequence form), P11 (`returning_in_order` true), P12 (no refusal of the upsert of an indexed column; the "upsert limit of P12" in DOC33 is only Q-12.0.6), P13 (alias kept), P15 (`READ ONLY` on DuckDB).

## 6. Smoke tests

`scripts/relay_smoke.sh <engine>` runs `tests/relay_smoke.py` under `scripts/capped.sh 2G 300`; for MySQL and SQL Server it starts the container when it is not running and removes it at the end. All 16 steps go to connection 1.

| Step | MySQL | SQL Server | DuckDB |
| --- | --- | --- | --- |
| Create a table | Pass | Pass | Pass |
| Insert with every `Param` kind (Unicode with `'`, `"`, `\`, newline, tab, U+1F600; empty text; bytes 0 to 255; 0.1; true; -2^63) | Pass | Pass | Pass |
| Insert NULLs | Pass | Pass (bytes slot cast, Q-12.0.3) | Pass |
| Select rows with NULL: every cell exact | Pass | Pass | Pass |
| Column names | Pass | Pass | Pass |
| Select with a parameter; no rows | Pass | Pass | Pass |
| Unique violation and its code | Pass (1062) | Pass (2627) | Pass (`Constraint Error`) |
| Wrong number of parameters | Pass (1210) | Pass (`relay-params`) | Pass (`Invalid Input Error`) |
| Update count | Pass (2) | Pass (2) | Pass (2) |
| Begin, delete, busy guard, pinned read, rollback, rows kept | Pass | Pass | Pass |

Revert checks (the organisation's rule), each with one part of a relay changed:

| Mutant | Engine | Smoke test |
| --- | --- | --- |
| Busy guard always false | DuckDB, MySQL, SQL Server | Fails: "busy guard" |
| BLOB `\xHH` escapes not decoded | DuckDB | Fails: "select rows with NULL" |
| `BIT` read as `Int` | SQL Server | Fails: "select rows with NULL" |

Each relay also ran a fake app (a Python script that writes two requests and reads two answers) in pipe mode, and passed its exit code back.

## 7. New work found

| Item | For |
| --- | --- |
| The DuckDB hash of §1 goes into `scripts/env.sh` | 12.2 |
| Values `NaN` and `Infinity` through the relays: the relay writes them as bare JSON tokens; the app's JSON reader decides | 12.2 to 12.4 |
| SQL Server `DATETIME2` reads back with `T` between date and time (`FOR JSON`); the decoder or the relay must accept it | 12.4 |
| MySQL `JSON` reads back with spaces (F-12.0.2); 19 §2.5's note is to fix in the docs | 12.3 |
| The relay hook of Q-12.0.5 | 12.3, 12.4 |

## libduckdb for R138 (downloaded by the coordinator, 2026-11-25)

The v2.0.1 release has no `libduckdb-linux-amd64.zip`; the shared library is in `duckdb-shared-libs-linux-amd64.tar.gz`.

| File | sha256 |
|---|---|
| `.tmp/duckdb/v2.0.1/duckdb-shared-libs-linux-amd64.tar.gz` | `e25502612fed533a243b61f23a2a574daad030e7e88906222a5f0ab30d06769e` |
| `.tmp/duckdb/v2.0.1/libduckdb.so` | `8c21ed8e6016bda56658332f00cc3c36c9fe37950a18ce5fd25d963d848e2b8b` |
| `.tmp/duckdb/v2.0.1/duckdb-cli-linux-amd64.tar.gz` | `b676268be4d39e4e41a904442c9796c9914e645cc085c7505f048f2c992b5eca` |

---

# Phase 12.1 findings: the shared interface

Date: 2026-11-25. Compiler `roc_nightly-reify-linux_x86_64-2026-11-15-ee91030`. Scope: 05 §15 row 12.1, 19 §3 and §8, 03 R110 to R113, R124, R126, R132, R134. No dialect module was added (12.2 to 12.4). 03, 05 and 19 were not changed. Commits `52cda56` (the interface) and `c7a1157` (new tests, guide rows).

## 8. What changed

| Area | Change | Where |
| --- | --- | --- |
| `Dialect.Adapter` | Keeps `begin_atomic`, `begin`, `list_param`, `default_in_values`, `max_params`. `begin : TxMode -> Try(TxStart, Str)`. Optional `savepoints ?: [Standard, SaveTransaction, NoSavepoints]`, `returning_in_order ?: Bool`, `error_aborts ?: Bool` | `src/Dialect.roc` |
| `Dialect.Migrations` (new, `Spec.migrations`) | `transactional_ddl`, `alter : [InPlace, Rebuild, Copy]`, `rebuild_outside`, `drop_dependents`, `identity : [Inline, Sequence]`, `lock : MigrationLock`, `catalog : Catalog` | `src/Dialect.roc` |
| `MigrationLock`, `LockPoll`, `Catalog` | `MigrationLock : { poll : Try(LockPoll, [None]), in_tx : List(Str) }`. `LockPoll` and `Catalog` are nominal (F9), built with `Dialect.LockPoll.from` and `Dialect.Catalog.from` | `src/Dialect.roc` |
| `Dialect.LiveTable`, `LiveKey` | Public. Keys are records; the core writes their text | `src/Dialect.roc` |
| Catalog readers | Moved out of `Migrate.roc`: `Postgres.catalog`, `Sqlite.catalog`; the PostgreSQL lock is `Postgres.migration_lock`. Helpers for readers: `Dialect.cell_text`, `cell_int`, `cell_bool` | `src/Postgres.roc`, `src/Sqlite.roc` |
| `Spec.positional_placeholders ?: Bool` | `Pieces.finish_positional`: one plan entry per placeholder use | `src/Dialect.roc`, `src/Render.roc` |
| Plan through the compiler (R112) | 11 new `Ast.Ddl` tags; `Migrate` writes nodes and `Dialect.standard.ddl` spells them; the plan holds the dialect's renderer (`Migrate.Plan.spell`) | `src/Ast.roc`, `src/Dialect.roc`, `src/Migrate.roc` |
| `Ast.ColumnDef.keyed` | Set by `define()` for a column of the primary key, a unique key, a foreign key or an index | `src/Ast.roc`, `src/Schema.roc` |
| Capabilities (R113) | `on_conflict` gates `on_conflict` and `on_conflict_ignore`; `savepoints` gates `tx.savepoint!`. Both in `Postgres.Caps`, `Sqlite.Caps`, `Toy.Caps` and in each `Spec.capabilities` | `src/Sql.roc`, the three dialects |
| Runner | `transaction!` returns `Err(Db(Unsupported(why)))` before `BEGIN` when `begin` refuses; savepoint statements by `Adapter.savepoints`; `error_aborts` check before `COMMIT` (F-12.1.4); the lock through `LockPoll`; `verify!` through `Catalog`; rebuild statements from `rebuild_outside` | `src/Sql.roc` |
| `returning_in_order: false` | A multi-row insert with `RETURNING` renders one row per step (all steps in one transaction, as any split write) | `src/Render.roc` |
| Names that differ only in case (R126) | Refused in `define()` (columns) and in the schema list check (tables) | `src/Schema.roc` |
| Toy dialect | The changes of 19 §3.6, and a fifth (F-12.1.7) | `external/src/Toy.roc` |
| Tests | `tests/runner/adapters.roc` and its golden `tests/expected/runner_adapters.txt` (in `all_tests.sh`); must-not-compile `no_on_conflict`, `no_savepoints`, `case_collision`, `case_collision_column` with controls; lock and `keyed` expects in `tests/migrate/main.roc` | `tests/` |
| Guide | `errors.md` (three rows), `writes.md`, `transactions.md` name the capabilities and the case rule. No page or snippet showed `Adapter` or `Spec` fields | `docs/guide/` |

The 11 new `Ast.Ddl` tags and their PostgreSQL text (`Dialect.standard`):

| Tag | Text |
| --- | --- |
| `CreateSnapTable(SnapTable)` | `CREATE TABLE "t" (<column texts>, <constraint texts>)[ STRICT]` |
| `CreateSnapIndex(SnapIndex)` | The index's snapshot text |
| `AddSnapColumn({ table, column })` | `ALTER TABLE "t" ADD COLUMN <column text>` |
| `AlterColumn({ table, from, to, change })` | `ALTER TABLE "t" ALTER COLUMN "c"` and one of `DROP DEFAULT`, `SET DEFAULT (..)`, `DROP IDENTITY`, `ADD GENERATED BY DEFAULT AS IDENTITY`, `TYPE T`, `TYPE T USING "c"::T`, `DROP NOT NULL`, `SET NOT NULL` |
| `AddConstraint({ table, constraint })` | `ALTER TABLE "t" ADD <constraint text>` |
| `DropConstraint({ table, name })` | `ALTER TABLE "t" DROP CONSTRAINT "n"` |
| `RenameTable({ from, to })` | `ALTER TABLE "a" RENAME TO "b"` |
| `RenameConstraint({ table, from, to })` | `ALTER TABLE "t" RENAME CONSTRAINT "a" TO "b"` |
| `RenameIndex({ table, from, to })` | `ALTER INDEX "a" RENAME TO "b"` |
| `CreateSequence({ name })`, `DropSequence({ name })` | `CREATE SEQUENCE "s"`, `DROP SEQUENCE "s"` (no plan writes them yet) |

## 9. Findings

### F-12.1.1 Golden files

| File | Result |
| --- | --- |
| `tests/expected/differential.jsonl`, `schema.jsonl`, `writes.jsonl`, `runner.txt` | Unchanged byte for byte |
| `tests/expected/migrate_plans.txt` (every file and snapshot of 10 schema versions, PostgreSQL and SQLite) | Unchanged byte for byte |
| Snapshots (`scripts/snapshot_check.sh`, `examples/db/`, `docs/guide/snippets/db/`) | Unchanged; the check passes |
| `external/tests/expected/plugins.jsonl`, `runner.txt` (the toy and the plugins) | Unchanged byte for byte |
| `tests/expected/database_types.txt` | Changed by design: it prints each config's capabilities, and R113 adds `on_conflict` and `savepoints` to PostgreSQL and SQLite. The capabilities of a database type must be in its config (`Sql.config_problems`, 03 R67), so the list cannot stay as it was |

### F-12.1.2 The plan reads snapshots as text, so its nodes carry snapshot text

19 §3.4 gives `AlterColumn({ table, from : ColumnDef, to : ColumnDef })`. A `ColumnDef` holds its default and its checks as `Ast.Expr`. The plan has only the snapshot's text (05 §9.1), and an SQL expression cannot be read back into an `Ast.Expr`. So the plan's nodes carry the parsed snapshot: `Ast.SnapColumn` (the column's whole text, its type text, `not_null`, the `DEFAULT (..)` text, the `CHECK` text, `identity`), `Ast.SnapConstraint`, `Ast.SnapTable`, `Ast.SnapIndex`. `Migrate.Column`, `Constraint`, `Table` and `Index` are now aliases of these. The parts are in the canonical spelling (double-quoted identifiers), so a MySQL or SQL Server compiler must spell a default or a check text again. Q-12.1.1.

19 §3.4 also lists no node for three statements whose text comes whole from the snapshot: a new table, a new or changed index, and an added column. Without a node, the plan would write PostgreSQL's text on every dialect. They are `CreateSnapTable`, `CreateSnapIndex` and `AddSnapColumn`.

### F-12.1.3 One `AlterColumn` per change

PostgreSQL writes one statement per change of a column (`DROP DEFAULT`, then `TYPE`, then `SET DEFAULT`, ..., in a fixed order, each with its own `-- reify: edit` where it needs one). So `AlterColumn` has a `change` field (`Ast.ColumnChange`) and holds the whole column before and after. MySQL's `MODIFY COLUMN` restates the whole column, so a MySQL compiler that spells each change as one `MODIFY COLUMN` writes the same statement more than once for a column with several changes. Q-12.1.2.

### F-12.1.4 `error_aborts`: the runner asks the engine, it cannot note the replies

R134 says that the runner notes each `Server` reply of the transaction. The body receives the `Tx` by value and returns only its result; Roc has no mutable state that the statements of the body can write and the runner can read after the body. A body that catches an error and goes on returns `Ok`, and nothing of that error is left for the runner. So, with `error_aborts: true`, the runner sends `SELECT 1 AS "alive"` on the pinned connection before `COMMIT`: a `Server` error means that the engine aborted the transaction, and the runner sends `ROLLBACK` and returns `Err(Db(RolledBack))`. It costs one round trip per transaction, only on a dialect with `error_aborts` (DuckDB). PostgreSQL and SQLite do not send it (`runner.txt` unchanged). Q-12.1.3.

### F-12.1.5 A catalog needs more than its requests and a reader

`verify!` compares a snapshot's column type with the catalog's text, and that text is the dialect's (`format_type` on PostgreSQL: `timestamp without time zone`). PostgreSQL's catalog shows identity columns and SQLite's shows `STRICT`, not the other way round. So `Catalog` has two more fields than 19 §3.2: `column_type : Str -> Str` (a snapshot type as the catalog writes it; `pg_type` moved to `Postgres.roc`) and `reports : { identity : Bool, strict : Bool }`. A reader gives `LiveKey` records, not key text, so every dialect's keys compare in one form. The drift messages are unchanged.

### F-12.1.6 Nominal holders need a constructor and readers

A dialect outside `Dialect.roc` cannot build an opaque value, so `LockPoll` and `Catalog` have `from` and one reader per field, as `Dialect.RowTransform` has. The function fields (`granted`, `read`, `column_type`) gave no inference problem in `Spec`, `Facts` or the toy (F9 did not appear).

### F-12.1.7 The toy needs a fifth change

19 §3.6 lists four changes. With `on_conflict` and `savepoints` in `Toy.Caps`, the toy's `Spec.capabilities` must name them too: else `define()` crashes with "the database type names the capability `on_conflict`, but its config has no plugin `on_conflict`" (03 R67). DOC30 must list it. The toy's other changes are as 19 §3.6; its SQL, its plan files and its external tests are unchanged.

### F-12.1.8 Identifiers in the plan go through the dialect's `quote_ident`

`Migrate` wrote `"name"` with its own `quote`. The nodes are spelled with the dialect's `quote_ident`, so PostgreSQL now refuses, in a plan, a name longer than 63 bytes (before, the plan wrote it and the engine truncated it, so a later `RENAME CONSTRAINT` or `DROP CONSTRAINT` named a constraint that does not exist). A node that the dialect cannot spell becomes a `-- reify: edit` line that asks for the statement, so the file is refused until a person writes it. No golden case has such a name.

### F-12.1.9 `Copy` is `InPlace` until 12.2

`Migrations.alter` has the tag `Copy` (R132). Until 12.2 writes the copy, a `Copy` plan is the `InPlace` plan (the changes, the renames of constraints and indexes), and the runner treats `Copy` as `InPlace` (no rebuild sections). `transactional_ddl`, `drop_dependents` and `identity` are read by nothing yet (`transactional_ddl` was not read before either); 12.2 to 12.4 read them.

### F-12.1.10 `returning_in_order` covers rendered statements, not `Batch`

A statement that `Render.finished` renders (static and `Dynamic`) gets one row per step. An insert whose rows arrive at run time (`insert_many`, `Batch.Template`) is cut at run time and is not split. SQL Server (12.4) is the only dialect with `false`. New work for 12.4.

### F-12.1.11 `begin` of the existing dialects

`Postgres.begin` and `Sqlite.begin` still return `TxStart`, so their expects did not change; their specs wrap them (`begin: |m| Ok(Postgres.begin(m))`). The toy's `begin` returns `Try`, as 19 §3.6 says.

### F-12.1.12 The canonical snapshot

`Migrate.read` already reads the column type as text, and the PostgreSQL and SQLite snapshots do not change (F-12.1.1). Nothing writes a canonical snapshot for a new dialect yet: `Sql.schema_text` renders with the dialect's own compiler, which on MySQL would write backticks. 12.2 to 12.4 need a second rendering with the canonical identifiers. Q-12.1.4.

### F-12.1.13 Revert checks

Each new test was run against a mutant that undoes its change (`.tmp/p121/mutants.py`, each run capped with a 600 s limit). All 11 mutants fail their test.

| Mutant | Test that fails |
| --- | --- |
| No `error_aborts` check before `COMMIT` | `runner_adapters.txt` (no `SELECT 1`, `COMMIT` sent) |
| `SaveTransaction` written as `SAVEPOINT` | `runner_adapters.txt` |
| `NoSavepoints` opens a savepoint | `runner_adapters.txt` |
| A refused `begin` ignored | `runner_adapters.txt` (`begin refuses` fails) |
| `returning_in_order` ignored | `runner_adapters.txt` |
| `positional_placeholders` ignored | `runner_adapters.txt` |
| `on_conflict_ignore` without the capability | `no_on_conflict.roc` compiles |
| `savepoint!` without the capability | `no_savepoints.roc` compiles |
| No case check for tables | `case_collision.roc` compiles |
| No case check for columns | `case_collision_column.roc` compiles |
| `keyed` always false | the `keyed` expect of `tests/migrate/main.roc` |

## 10. Build cost

### 10.1 R124: `roc check` of a PostgreSQL-only program

Program: `docs/guide/snippets/queries.roc` (PostgreSQL reads). Each run: a new empty `ROC_CACHE_DIR`, `scripts/capped.sh 16G 600 roc check`, the three trees in turn, six rounds (`.tmp/p121/r124.py`, 2026-11-25). A: before 12.1 (`791c89c`, a git worktree). B: after 12.1. C: B with three dialect modules of 419 lines each (copies of the new `Sqlite.roc`, renamed, exposed by `src/main.roc`), in a copy of the tree; not committed.

| Tree | Runs | Lowest (s) | Median (s) | Highest (s) | Load (1 min) |
| --- | ---: | ---: | ---: | ---: | --- |
| A, before | 6 | 1.66 | 1.77 | 2.00 | 5.8 to 7.7 |
| B, after | 6 | 2.00 | 2.05 | 2.22 | 5.8 to 7.7 |
| C, after with three modules | 6 | 2.03 | 2.09 | 2.29 | 5.8 to 7.7 |

| Growth | Median (s) |
| --- | ---: |
| B against A (the 12.1 interface) | +0.28 |
| C against B (three dialect modules) | +0.04 |
| C against A | +0.32 |

`roc check` of an app does not type-check a module of the package that the app does not import: a type error put in the stub `Mysql.roc` of tree C did not fail the check of `queries.roc`. So a dialect module that a program does not import costs it almost nothing, and the 0.32 s is the larger `Dialect`, `Migrate` and `Sql` modules. It is below 0.5 s. R124: the three dialects stay modules of the package; the §14.3 rows of §10.2 pass too.

### 10.2 `scripts/build_budget.sh`

Run on 2026-11-25, 11:49 to 11:52 UTC, after commit `c7a1157`, one build at a time (each build capped by the script). "Before" is the run of 10:48 to 10:50 UTC the same day, on the tree before 12.1 (no change to `src/` between the two besides 12.1).

| Build | Time (s) | Peak memory (GB) | Limit | Load (1 min) | Binary (bytes) | Before: time (s), load, binary (bytes) |
| --- | ---: | ---: | --- | ---: | ---: | --- |
| `static_speed` | 17.8 | 1.26 | 30 s, 4 GB | 6.58 | 1,410,696 | 21.5, 9.33, 1,410,696 |
| `dynamic_speed` | 98.3 | 2.08 | 150 s, 4 GB | 5.93 | 3,945,872 | 96.5, 9.56, 3,866,736 |
| `dynamic_dev` | 13.4 | 1.89 | 15 s, 8 GB | 4.67 | 4,746,440 | 12.6, 6.16, 4,664,344 |
| `runtime_one` | 10.3 | 0.62 | 30 s, 4 GB | 4.41 | 1,092,840 | 9.6, 5.83, 1,017,560 |

Every row is within its limit; the renderer markers are as before (0 of 4 in the static binary). The static binary has the same size: no 12.1 code reaches a static program. The run-time binaries grew by about 75 KB to 82 KB: `std_ddl` with the 11 plan nodes (a dynamic statement reaches it, 19 §6), `Render.row_each` and `Pieces.finish_positional`. `dynamic_dev` (13.4 s of 15 s) has the least margin, as before 12.1 (12.6 s and 13.6 s on the same day).

## 11. Engines

`scripts/ci_local.sh` once, 2026-11-25 from 11:52 UTC (load 3.4 at the start), after commit `c7a1157`:

| Job | Result |
| --- | --- |
| `test` (`scripts/all_tests.sh`) | Pass |
| `engines: postgres-15` (smoke, differential, schema, writes, e2e with transactions, migrations and two runners, the PostgreSQL driver, `postgres-wire`, the bundle test, the external plugins and the toy) | Pass |
| `engines: pgvector` | Pass |
| `engines: sqlite-3.37.2` | Pass |
| `engines: sqlite-system` | Pass |
| `budget` | Not in this run (§10.2 ran it alone) |

The private PostgreSQL server and the pgvector container stopped at the end; no server or container of this run is left. The new dialect relays of 12.0 are not in `ci_local.sh` yet (12.5).

## 12. Questions (decided provisionally)

| # | Question | Provisional default | Why |
| --- | --- | --- | --- |
| Q-12.1.1 | F-12.1.2: the plan's nodes carry snapshot text (`Ast.SnapColumn`), not `ColumnDef` as 19 §3.4 says | Keep the snapshot records. MySQL and SQL Server spell a default or check text again from the canonical spelling (only identifiers in double quotes differ) | The snapshot is text; reading SQL expressions back into `Ast.Expr` is a parser of every expression the renderer writes |
| Q-12.1.2 | F-12.1.3: one `AlterColumn` per change; MySQL restates the whole column each time | Keep one node per change. In 12.3, `Mysql.compiler` writes `MODIFY COLUMN` with `to` for the first change of a column and nothing for the others; the plan passes the changes of one column next to each other already | PostgreSQL's text needs one statement per change, each with its own edit line |
| Q-12.1.3 | F-12.1.4: `error_aborts` asks the engine with `SELECT 1` before `COMMIT`, it does not note the replies (R134's text) | Keep the probe. 12.2 checks it on DuckDB (`relay_duckdb.py` stops rewriting the tag, R134) | No state survives the body; the probe gives the same answer with one round trip, on DuckDB only |
| Q-12.1.4 | F-12.1.12: how a new dialect writes its canonical snapshot | `Sql.schema_text` renders with the dialect's spec and `quote_ident: Dialect.sql_ident` (the canonical identifiers), with the dialect's own types; 12.2 builds it for DuckDB, which already quotes with `"` | R112 asks for one snapshot grammar; only the identifiers differ from the dialect's DDL |
| Q-12.1.5 | F-12.1.7: the toy needs `Spec.capabilities` to name the new capabilities | DOC30 lists five changes, not four | A capability in `Caps` with no name in the config is refused (03 R67) |
| Q-12.1.6 | F-12.1.10: `returning_in_order: false` for `insert_many` | 12.4 splits a `Batch` insert with `RETURNING` into one row per step when the flag is false | Only SQL Server needs it |

## 13. New work found

| Item | For |
| --- | --- |
| `Mysql.compiler`, `Mssql.compiler` and `Duckdb.compiler` spell the 11 plan nodes; MySQL and SQL Server spell defaults and checks from the canonical text (Q-12.1.1, Q-12.1.2) | 12.2 to 12.4 |
| The `Copy` plan of R132 in `Migrate` (F-12.1.9) | 12.2 |
| The canonical snapshot of a new dialect (Q-12.1.4) | 12.2 |
| Read `transactional_ddl`, `drop_dependents`, `identity` in the plan and the runner | 12.2 to 12.4 |
| `Batch` inserts and `returning_in_order` (Q-12.1.6) | 12.4 |
| DOC30: the five changes of a third-party dialect, `Dialect.Catalog.from`, `Dialect.LockPoll.from`, the `cell_*` helpers | 12.5 |

---

# Phase 12.2 findings: DuckDB

Date: 2026-11-25. Compiler `roc_nightly-reify-linux_x86_64-2026-11-15-ee91030`. DuckDB 2.0.1: the CLI and `libduckdb.so` in `.tmp/duckdb/v2.0.1/` (sha256 checked, nothing downloaded). Scope: 05 §15 row 12.2, 19 §2 (the DuckDB column), 03 R132 to R138, R140 to R146. 03, 05 and 19 were not changed.

## 14. What was built

| Part | Where |
| --- | --- |
| The dialect: spec, compiler, types, capabilities (`duckdb`, `returning`, `distinct_on`, `right_join`, `on_conflict`; no `savepoints`, no `row_locks`), `error_aborts: true`, `classify`, the catalog | `src/Duckdb.roc` |
| Typed slots `$1::T` written by the compiler (`typed_placeholder: false`); the list parameter as JSON (`IN (SELECT unnest(CAST(CAST($1 AS JSON) AS T[])))`); `strlen`; `CURRENT_DATE` and the others in UTC; `BLOB` literals with `\x` escapes | `src/Duckdb.roc` |
| The repeated-key guard of R136 for a multi-row `VALUES` and an `insert_from` | `Duckdb.insert` |
| Identity as a sequence (G36): `define()` writes `CREATE SEQUENCE "<t>_<c>_seq"` before the table and the default `nextval(..)`; the canonical snapshot keeps `GENERATED BY DEFAULT AS IDENTITY` (R143) | `src/Schema.roc`, `Duckdb.sequence_column` |
| The plan reads `identity` (`CreateSequence`, `DropSequence`), `drop_dependents` and `alter: Copy` (R132); the runner reads `transactional_ddl` | `src/Migrate.roc`, `src/Sql.roc` |
| R142 rule 2: a probe error that is not a server error ends in `ROLLBACK` and is returned as `Failed`, never `COMMIT` | `src/Sql.roc` (`tx_probe!`) |
| `relay_duckdb.py --lib` (R138) with the sha256 check, `--contend` (R135); data chunks for UUID and TIMESTAMPTZ results | `tests/relay_duckdb.py`, `tests/relay/duckdb_contend.sql` |
| The pin: `scripts/env.sh`, `scripts/duckdb_201.sh` (extracts or, in CI, downloads the release archives and checks every hash) | `scripts/` |
| The `duckdb` target of the differential, write and DDL suites; the e2e `cli.roc duck` (`examples/e2e/DuckTx.roc`, `Migrations.run_duck!`) | `tests/`, `examples/e2e/` |
| Wiring: `scripts/e2e.sh duckdb`, `scripts/ci_local.sh` (engine `duckdb-2.0.1`), `.github/workflows/tests.yaml` (matrix entry and an e2e step), `tests/polarity_mutant.sh duckdb` | `scripts/`, `.github/` |
| DOC33 | `docs/guide/duckdb.md`, README, `docs/guide/setup.md` |

## 15. Exit test (05 §15 row 12.2)

| Item | Result |
| --- | --- |
| Golden | `tests/expected/differential.jsonl` (+202 lines), `writes.jsonl` (+33), `schema.jsonl` (+25), `migrate_plans.txt` (+138, the DuckDB plans of the ten versions), `runner_adapters.txt` (+1 case). The PostgreSQL and SQLite lines of every golden file are unchanged |
| Must-not-compile | `duckdb_savepoint.roc`, `duckdb_row_lock.roc`, `duckdb_fk_cascade.roc`, each with a control. Mutants: `savepoints` and `row_locks` added to `Duckdb.Caps` make the savepoint case compile and the row-lock case fail at render instead; `Cascade` lowered to `NO ACTION` makes the cascade case compile. `partial_index.roc`: not possible (F-12.2.12) |
| Differential on DuckDB 2.0.1 | 202 checks, 0 failed. The g6 mutant (`=` for the null-safe forms) fails 41 of 52 polarity checks: caught |
| Writes | 33 checks, 0 failed (the upsert's `RETURNING` compared in any order on DuckDB, F-12.2.6) |
| DDL cases | 25 checks, 0 failed (`NO ACTION` in place of `CASCADE` and `SET NULL`; a delete of a referenced row is refused) |
| Transactions | `cli.roc duck` through `--lib --contend`: commit with the probe; a body that catches a unique violation gets `Err(Db(RolledBack))` and nothing is kept; a body that catches an error answered before the statement runs (a parameter too many) commits; `atomic()` inline; `read_only` refuses a write; a real write-write conflict (`Conflict on update!`) is `Serialization`, retried once, and commits with the other session's change; `Postgres.Timestamptz`. Revert check: `error_aborts: false` fails 2 checks |
| R142 rule 4 | Scripted driver (`tests/runner/adapters.roc`): a probe that answers a connection error gets `ROLLBACK` and no `COMMIT`. Revert check: the error sent on to `COMMIT` fails the case |
| Migrations e2e | Eight DuckDB versions, each applied, checked with `verify!`, `kept_drift` and `Sql.check`, with data checks after each: nullable columns on a referenced and a plain table, `DROP COLUMN` and `RENAME COLUMN`, a type change of a `CHECK` column (a copy, F-12.2.2), a NOT NULL column with an edited default, a copy of an indexed table with a new default, a new index, a copy that keeps the ids and the sequence. The plan of a NOT NULL column on the referenced table asks for the section by hand and the file is refused. Revert check: without the `CHECK` rule the type change fails on the engine |
| Second writer process refused | `relay_smoke.py duckdb` (CLI mode): the second process gets `IO Error` with "lock". In `--lib` mode the second connection of one process works |
| R124 | §17 |

## 16. Findings

| # | Finding | Effect |
| --- | --- | --- |
| F-12.2.1 | On a table with an explicit index, or one that another table's foreign key references, DuckDB 2.0.1 takes only `ADD COLUMN` of a nullable column and `SET`/`DROP DEFAULT`; every other `ALTER` fails with `Dependency Error: Cannot alter entry`. A plain table takes every form. A child table that only references others can be renamed | `Migrate.needs_copy`: a copy for those tables |
| F-12.2.2 | DuckDB cannot change the type of a column that a `CHECK` reads (`Binder Error: Cannot change the type of a column that has a CHECK constraint specified`), on any table. 19 and R132 do not list it | `needs_copy` copies the table when the column has a `CHECK` or a table `CHECK` names it |
| F-12.2.3 | A table that another table references cannot be dropped, so it cannot be copied. The plan writes the copy with an edit line that names the referencing tables, and `Sql.migration` refuses the file until a person writes it (Q-12.2.3) | The e2e versions keep the referenced `users` in place |
| F-12.2.4 | The C API's value functions give empty text for UUID, TIMESTAMPTZ, LIST, STRUCT, MAP and ARRAY columns, and they cannot be mixed with the data-chunk functions on one result | The `--lib` relay reads a result with a UUID or TIMESTAMPTZ column by data chunks (scalars, text, blobs, UUID, TIMESTAMPTZ). Nested types are still empty text (new work) |
| F-12.2.5 | Conflict texts: `TransactionContext Error: Conflict on update!` (row), `Catalog write-write conflict on create ..` (DDL), and for two transactions that insert one key, the second `COMMIT` fails with `TransactionContext Error: Failed to commit: PRIMARY KEY or UNIQUE constraint violation: duplicate key ".."` | `classify`: `Conflict` is `Serialization`; the `COMMIT` duplicate is `Unique({ constraint: "" })` (Q-12.2.2) |
| F-12.2.6 | An upsert of several captured rows returns the updated rows before the inserted rows | `tests/writes/main.roc` compares the `upsert` case's `RETURNING` in any order on DuckDB; DOC33 says so (Q-12.2.4) |
| F-12.2.7 | The guard of R136 reaches a multi-row `VALUES` and an `insert_from`, but not an insert of captured rows: those rows arrive when the program runs, as a `Batch` template, whose `head (cols) VALUES .. tail` layout has no place for the CTE. DuckDB applies the first of two captured rows with one key, with no error | A gap of R136 (Q-12.2.1). DOC33 says so, which R136's fallback says needs your acceptance |
| F-12.2.8 | `Sql.schema_text` on DuckDB is the canonical snapshot (R143), with `GENERATED BY DEFAULT AS IDENTITY`, which DuckDB cannot run. The executed DDL is that of `Sql.create` | The write and DDL suites set up DuckDB with `Sql.create`; DOC33 says so (Q-12.2.5). A hand-built `CreateTable` with an identity renders the same text and fails on the engine; the compiler cannot refuse it, because the snapshot is rendered through it |
| F-12.2.9 | `typed_placeholder: false`: the compiler writes `::T` after each slot itself, so a slot in any position has its type, as on PostgreSQL | None |
| F-12.2.10 | `RESTRICT` is written `NO ACTION`; `duckdb_constraints()` has no action column, so `verify!` reads every foreign key as `NO ACTION` | The snapshot and the catalog agree |
| F-12.2.11 | Binder, parser, catalog and conversion errors and "Values were not provided" abort the transaction. A bind failure of the C API (a parameter too many) does not: the statement never runs | The e2e has both cases; the probe gives each its right result |
| F-12.2.12 | A partial index cannot be written through `define()`. The other ways (a plugin's `ddl` through `Sql.setup`, `Sql.from_ast`) keep the render error as `Unsupported` at run time, so no must-not-compile case can exist for G39 on DuckDB | The refusal is an expect in `src/Duckdb.roc` (Q-12.2.6) |
| F-12.2.13 | `at` is a keyword of DuckDB's parser: an unquoted column `at` fails. The package quotes every identifier | The differential fixture quotes `at` for DuckDB |
| F-12.2.14 | A multi-row upsert with a `?:` field left out (a `DEFAULT` cell) has no form in the guarded statement: `DEFAULT` has no meaning in a CTE, and the compiler does not know the column's default | `NoForm`, with an expect. A captured insert is not guarded (F-12.2.7), so it is not refused |
| F-12.2.15 | A second process that opens the database file for writes gets `IO Error: Could not set lock on file` | `relay_smoke.py duckdb` checks it; DOC33 |

## 17. Build cost

### 17.1 R124: a PostgreSQL-only program

`roc check docs/guide/snippets/queries.roc`, a new empty cache each run, the two trees in turn, six rounds (`.tmp/p122/r124.py`, 13:09 to 13:10 UTC). A: before 12.2 (`47c3a1f`, a git worktree). B: after 12.2.

| Tree | Runs | Lowest (s) | Median (s) | Highest (s) | Load (1 min) |
| --- | ---: | ---: | ---: | ---: | --- |
| A, before | 6 | 1.80 | 1.84 | 2.13 | 2.5 to 2.6 |
| B, after | 6 | 1.84 | 1.86 | 1.89 | 2.5 to 2.6 |

B against A: +0.02 s. The binaries of the PostgreSQL programs of `build_budget.sh` (§17.2) have the bytes of 12.1, but `dynamic_dev` (+40 bytes). Programs that do not use DuckDB do not grow (R124).

### 17.2 `scripts/build_budget.sh`

13:10 to 13:12 UTC, one build at a time, after commit `acc0d09`. "12.1" is §10.2.

| Build | Time (s) | Peak memory (GB) | Limit | Load (1 min) | Binary (bytes) | 12.1: time (s), binary (bytes) |
| --- | ---: | ---: | --- | ---: | ---: | --- |
| `static_speed` | 12.9 | 1.26 | 30 s, 4 GB | 2.32 | 1,410,696 | 17.8, 1,410,696 |
| `dynamic_speed` | 79.5 | 2.06 | 150 s, 4 GB | 2.61 | 3,945,872 | 98.3, 3,945,872 |
| `dynamic_dev` | 11.6 | 1.89 | 15 s, 8 GB | 2.94 | 4,746,480 | 13.4, 4,746,440 |
| `runtime_one` | 8.8 | 0.62 | 30 s, 4 GB | 5.47 | 1,092,840 | 10.3, 1,092,840 |

Every row is within its limit; the renderer markers are as before (0 of 4 in the static binary). The load was lower than in §10.2, so the times are lower.

### 17.3 Engines

`scripts/all_tests.sh` (capped, 13:12 to 13:24 UTC, load 5.0 at the start): pass. `scripts/ci_local.sh` once, 13:24 to 13:58 UTC (load 4.1 at the start), after commit `9e7dff8`:

| Job | Result |
| --- | --- |
| `test` | Pass |
| `engines: postgres-15` | Pass |
| `engines: pgvector` | Pass |
| `engines: sqlite-3.37.2` | Pass |
| `engines: sqlite-system` | Pass |
| `engines: duckdb-2.0.1` (relay smoke in both modes, differential, DDL, writes, e2e) | Pass |

No server or container of these runs is left.

## 18. Questions (decided provisionally)

| # | Question | Provisional default | Why |
| --- | --- | --- | --- |
| Q-12.2.1 | F-12.2.7: the repeated-key guard for captured rows | Not built in 12.2; DOC33 states the difference. Proposal: an optional `Adapter` field that asks `Batch.expand` to refuse two rows with one conflict key (non-null) before it writes the statement, with the error text of the guard | The rows are known only when the program runs; the check costs no round trip there. It changes `Batch` and the `Adapter`, which 12.1 fixed, so it needs a decision. R136 says a documented difference needs your acceptance |
| Q-12.2.2 | F-12.2.5: the `COMMIT` that fails on a duplicate key | `Unique({ constraint: "" })` | PostgreSQL gives the second insert a unique violation (23505) under read committed; a retry repeats the same insert |
| Q-12.2.3 | F-12.2.3: a copy of a referenced table | The edit line; a person writes the section | A plan that also copies every referencing table is larger and drops their data in one section; DuckDB cannot turn foreign keys off |
| Q-12.2.4 | F-12.2.6: the `RETURNING` order of a DuckDB upsert | Document; the write case compares in any order on DuckDB | `returning_in_order: false` does not reach captured inserts (`Batch`, Q-12.1.6, 12.4); with it, one row per step would also lose the guard of a multi-row upsert |
| Q-12.2.5 | F-12.2.8: `Sql.schema_text` cannot run on DuckDB | Keep it the snapshot; DOC33 says to use `Sql.create` | One snapshot grammar (R112, R143) |
| Q-12.2.6 | F-12.2.12: no must-not-compile case for a DuckDB partial index | The expect in `src/Duckdb.roc`; the 19 row stays "Refuse (define)" with nothing to refuse | `define()` has no partial index |
| Q-12.2.7 | F-12.2.2: a type change of a column that a `CHECK` reads | A copy of the table | The only form DuckDB takes |

## 19. New work found

| Item | For |
| --- | --- |
| The guard of captured upsert rows (Q-12.2.1) | Decision, then 12.2 follow-up |
| `Batch` and `returning_in_order` (Q-12.1.6), which also covers the DuckDB upsert order (Q-12.2.4) | 12.4 |
| The `--lib` relay: LIST, STRUCT, MAP and ARRAY cells by data chunks (F-12.2.4) | When a suite reads them |
| An "engine error expected" kind in `tests/differential.py`, for the R136 cases with a repeated key (an error on both engines) | 12.5 |
| Error catalogue rows (`docs/guide/errors.md`) for the three DuckDB must-not-compile cases | 12.5 |
| A DuckDB driver for basic-cli or basic-webserver; today an app brings its own `Dialect.Driver` | Later |

---

# Phase 12.3 findings: MySQL

Date: 2026-11-25. Compiler `roc_nightly-reify-linux_x86_64-2026-11-15-ee91030`. MySQL 8.4.13 in the container `reify-mysql-local` (`scripts/mysql_local.sh`, the local image `mysql:8.4`, 1 GB). Scope: 05 §15 row 12.3, 19 (every MySQL row), 03 R108 to R146 and R151 to R153. 03, 05 and 19 were not changed.

## 20. What was built

| Part | Where |
| --- | --- |
| The dialect: spec with positional `?`, the compiler (every lowering of 19: `FILTER` as `CASE`, the casts of `SUM`, `AVG` and `COUNT`, `NULLS` keys, the `WITH RECURSIVE` depth hint, `LIMIT` inside `IN`, `<=>`, backtick identifiers with the 64-character refusal, binary `NO PAD` text, `AUTO_INCREMENT`), the plan nodes, `GET_LOCK` (polled), the catalog, `classify` | `src/Mysql.roc` |
| Capabilities: `mysql`, `row_locks`, `savepoints`, `on_duplicate_key`; no `returning`, `on_conflict`, `right_join`, `distinct_on` | `Mysql.Caps` |
| `.on_duplicate_key(patch)`: `INSERT .. AS new ON DUPLICATE KEY UPDATE ..` | `src/Sql.roc` |
| `classify`: 1062 `Unique` (with the key name), 1451 and 1452 `ForeignKey`, 3819 `Check`, 1048 and 1364 `NotNull`, 1213 `Deadlock` (retried), 1205 and 3572 `LockNotAvailable` (not retried) | `Mysql.classify` |
| R117, R130, R141: one DDL statement per section on the no-transaction path; a failed section says that it may be applied in part; one `MODIFY COLUMN` per column (`alter_column: WholeColumn`) | `src/Migrate.roc`, `src/Sql.roc` |
| R140: the snapshot is read back with backtick identifiers (`Mysql.respell`) | `src/Mysql.roc` |
| `Dialect.Migrations`: the optional fields `alter_column` and `history_table`; the history requests use the dialect's quotes | `src/Dialect.roc`, `src/Migrate.roc` |
| `--contend FILE` for MySQL (R135): a script on a second session; after the app's request the script goes on in a thread, so a statement of it can wait for the app's lock (a real 1213). `RELAY_MYSQL_KEEP=1` shares a database between two relays | `tests/relay_mysql.py`, `tests/relay/mysql_contend.sql` |
| The `mysql` target of the differential, write and DDL suites (set up with `Sql.create`, R151) | `tests/` |
| e2e: `cli.roc my` (`examples/e2e/MyTx.roc`, `Migrations.run_my!`); `race.roc my`, `scripts/race.sh mysql` | `examples/e2e/`, `scripts/` |
| Wiring: `scripts/e2e.sh mysql`, `scripts/ci_local.sh` (engine `mysql-8.4`), `.github/workflows/tests.yaml` (matrix entry `mysql-8.4`, an e2e step), `tests/polarity_mutant.sh mysql` | `scripts/`, `.github/`, `tests/` |
| DOC31 and the error catalogue rows (seven build rows, one new run-time row and one changed) | `docs/guide/mysql.md`, `docs/guide/errors.md`, README, `docs/guide/setup.md` |

Shared code that 12.3 changed (the coordinator asked for this list):

| Part | Change |
| --- | --- |
| `Render.split_at_values` (the path of `Render.template`) | It also cuts at ` () VALUES ()`, the MySQL form of an insert with no columns |
| `Dialect.Migrations` | The optional fields `alter_column` and `history_table` |
| `Ast` | `DropIndex` has the table (MySQL writes `DROP INDEX .. ON ..`); `ColumnChange` has `Whole` |
| `Schema` | The snapshot's index texts use canonical quotes (`snap_index_texts`) |
| `Dialect.Adapter`, `Batch` | Not changed |

## 21. Exit test (05 §15 row 12.3)

| Item | Result |
| --- | --- |
| Golden | `tests/expected/differential.jsonl` (+218 lines: 201 MySQL, 17 of the new rules on the other engines), `writes.jsonl` (+28), `schema.jsonl` (+28), `migrate_plans.txt` (+132, the MySQL plans of the ten versions). No line of PostgreSQL, SQLite or DuckDB changed or went away |
| Must-not-compile | `mysql_returning`, `mysql_on_conflict`, `mysql_full_join`, `mysql_groups_frame`, `mysql_fk_set_default`, `mysql_timestamptz`, `mysql_long_name`, each with a control in `tests/must-compile/`. `DISTINCT ON` (no builder) and the partial index (R152) are expects in `src/Mysql.roc` |
| Differential on MySQL 8.4.13 | 201 checks, 0 failed. The g6 mutant (`tests/polarity_mutant.sh mysql`) fails 41 of 52 polarity checks: caught |
| Writes | 28 checks, 0 failed, with `on_duplicate_key` (a clash on `name`, and a clash on the primary key with a free `name`) and an upsert of a captured date |
| DDL cases | 28 checks, 0 failed: identity, defaults, `CASCADE`, `SET NULL`, every refusal, and a 300-character key text refused with 1406 (G41) |
| Transactions | `cli.roc my` through `relay_mysql.py --contend`: commit; a body that catches a 1062 goes on and commits; `atomic()` is a savepoint; `read_only` refuses a write (1792); a real deadlock: the second session locks `b` and waits for `a`, the app then waits for `b`, InnoDB rolls back the app (1213), `transaction!` retries, attempt 2 commits and sees the other session's changes; a long key text is 1406 |
| Migrations e2e | v1 to v8 of the generic versions, each statement a section on the no-transaction path, each applied, checked with `verify!`, `kept_drift` and `Sql.check`, with the data checks of each version. R153: v4 changes the type of `posts.score`, which a `CHECK` reads; the `CHECK` refuses a negative score after. v5 asks for a check of the converted values (`LONGTEXT` to `VARCHAR(255)`). The v9 file asks for the constraint renames by hand and is refused. A file whose second section fails: the error says that it may be applied in part (R130), the history has 1 of 2 sections done, and a rerun skips the first section and fails at the second again |
| Race | `scripts/race.sh mysql`: two runners through two relays on one database; each section ran once, the history has both files complete, the index of the last section is there |
| R124 | §23 |

Revert checks, each with a time limit:

| Mutant | Result |
| --- | --- |
| The e2e without `--contend` | 2 checks fail (attempt 1, the counters without the other session's change) |
| `GET_LOCK` always granted | The race fails: the second runner gets 1050 (`race_log` exists) |
| The upsert reads the row there in place of `new` | `on_duplicate_key` and `on_duplicate_key_any_unique` fail |
| The bound timestamp without `TRIM(TRAILING 'Z' ..)` (the state before F-12.3.2) | The four write cases of `stamps` fail with 1292 |

## 22. Findings

| # | Finding | Effect |
| --- | --- | --- |
| F-12.3.1 | A prepared `CAST(? AS TIME(6))` of a text gives `00:00:00` on 8.4.13 | The slot is `CAST(CAST(? AS CHAR) AS TIME(6))` |
| F-12.3.2 | A bound timestamp text ends in `Z`. In a `SELECT`, `CAST(? AS DATETIME(6))` only warns; in a strict `INSERT` it is error 1292. The differential suite did not see it; the write suite did | The slot is `CAST(TRIM(TRAILING 'Z' FROM ?) AS DATETIME(6))` (Q-12.3.3) |
| F-12.3.3 | A foreign key needs an index. When an explicit index can serve it, MySQL drops the index it made for the key, and later refuses to drop the explicit one (1553). The plan does not know which index a foreign key uses | The MySQL e2e versions keep the index on `posts.author`; DOC31 says to keep one (Q-12.3.2) |
| F-12.3.4 | MySQL cannot rename a constraint | `RenameConstraint` has no form: an edit line asks for the section by hand. A rename of `<t>_pkey` to `<t>_pkey` (the primary key of a renamed table) is `DO 0` (Q-12.3.4) |
| F-12.3.5 | The history table of the runner needs MySQL types (`VARCHAR(255)` for the key, `DATETIME(6)`) and backticks | The optional field `Dialect.Migrations.history_table`; the history requests take the dialect's quotes (Q-12.3.1) |
| F-12.3.6 | `DROP INDEX` needs the table on MySQL | `Ast.DropIndex` has the table (Q-12.3.6) |
| F-12.3.7 | An insert with no columns is ` () VALUES ()` on MySQL, and `Render.template` cut a bare insert only at ` DEFAULT VALUES` | `Render.split_at_values` takes both (Q-12.3.7) |
| F-12.3.8 | A failed statement does not end a MySQL transaction. A body that catches the error and goes on commits its other writes | No `error_aborts`; DOC31 says so |
| F-12.3.9 | InnoDB rolls back the smaller transaction of a deadlock | The contend script updates 50 rows of a ballast table first, so the app is the victim |
| F-12.3.10 | `on_duplicate_key` fires on a clash with any unique key, the primary key too | The write case `on_duplicate_key_any_unique`; DOC31 |
| F-12.3.11 | `OFFSET` alone needs a `LIMIT` | `LIMIT 9223372036854775807` (2^63 - 1), which a signed `BIGINT` holds (Q-12.3.5) |
| F-12.3.12 | A text literal with `\` changes meaning with `NO_BACKSLASH_ESCAPES` | Such a literal is hex: `_utf8mb4 X'..' COLLATE utf8mb4_0900_bin` |
| F-12.3.13 | The session's collation decides how literals compare | `on_connect` has `SET NAMES utf8mb4 COLLATE utf8mb4_0900_bin`, so text compares as in Roc |
| F-12.3.14 | The snapshot's index texts had backticks: `Migrate.read` refused them | `Schema.snap_index_texts`, rendered with canonical quotes |
| F-12.3.15 | `INT` to `BIGINT` was flagged as a change that may not convert | `widens` compares the normalised type names |
| F-12.3.16 | The translated cases of `GROUPS` frames, `RIGHT JOIN`, `FULL JOIN` and `TIMESTAMPTZ` have no MySQL form | Not run on MySQL; the must-not-compile cases cover them |

## 23. Build cost

### 23.1 R124: a PostgreSQL-only program

`roc check docs/guide/snippets/queries.roc`, a new empty cache each run, the two trees in turn, six rounds (`.tmp/p123/r124.py`, 15:00 UTC). A: before 12.3 (`8814d1d`, a git worktree). B: after 12.3 (`552991a`).

| Tree | Runs | Lowest (s) | Median (s) | Highest (s) | Load (1 min) |
| --- | ---: | ---: | ---: | ---: | --- |
| A, before | 6 | 1.84 | 1.96 | 2.01 | 4.9 to 5.8 |
| B, after | 6 | 1.91 | 1.98 | 2.02 | 4.9 to 5.8 |

B against A: +0.02 s, within the noise at this load. The check time of a program that does not use MySQL does not grow.

### 23.2 `scripts/build_budget.sh`

15:00 to 15:02 UTC, one build at a time, after commit `552991a`. "12.2" is §17.2.

| Build | Time (s) | Peak memory (GB) | Limit | Load (1 min) | Binary (bytes) | 12.2: time (s), binary (bytes) |
| --- | ---: | ---: | --- | ---: | ---: | --- |
| `static_speed` | 13.4 | 1.25 | 30 s, 4 GB | 4.37 | 1,410,696 | 12.9, 1,410,696 |
| `dynamic_speed` | 85.8 | 2.04 | 150 s, 4 GB | 4.00 | 3,946,032 | 79.5, 3,945,872 |
| `dynamic_dev` | 12.5 | 1.91 | 15 s, 8 GB | 2.86 | 4,747,200 | 11.6, 4,746,480 |
| `runtime_one` | 9.3 | 0.62 | 30 s, 4 GB | 3.15 | 1,097,096 | 8.8, 1,092,840 |

Every row is within its limit. The static binary has the bytes of 12.2. The dynamic binaries grow by 160, 720 and 4,256 bytes: the shared runner and renderer code that 12.3 changed (`Facts.history_table` and `Facts.quote`, the `*_in` history requests, the second text of `split_at_values`, the R130 error), not `Mysql.roc`. The load was higher than in §17.2, so the times are higher.

### 23.3 Engines

`scripts/all_tests.sh` (capped, 14:47 to 14:59 UTC, load 5.1 at the start): pass. `scripts/ci_local.sh` once, 15:02 to 15:46 UTC (load 4.1 at the start), after commit `552991a`:

| Job | Result |
| --- | --- |
| `test` | Pass |
| `engines: postgres-15` | Pass |
| `engines: pgvector` | Pass |
| `engines: sqlite-3.37.2` | Pass |
| `engines: sqlite-system` | Pass |
| `engines: duckdb-2.0.1` | Pass |
| `engines: mysql-8.4` (relay smoke, differential, DDL, writes, e2e with the deadlock, the race) | Pass |

The container `reify-mysql-local` was stopped and removed at the end.

## 24. Questions (decided provisionally)

| # | Question | Provisional default | Why |
| --- | --- | --- | --- |
| Q-12.3.1 | F-12.3.5: where the MySQL history table comes from | An optional `Dialect.Migrations.history_table` (the `CREATE TABLE IF NOT EXISTS` text); the default is the text of 12.1 | The other dialects do not change; a dialect of your own can give its own |
| Q-12.3.2 | F-12.3.3: a dropped index that a foreign key uses | Document (DOC31); the plan writes `DROP INDEX`, and the R130 error reports 1553. Proposal: MySQL `CREATE TABLE` writes `INDEX <constraint name> (..)` for each foreign key, which the catalog already ignores (it skips an index with a constraint's name) | The plan has no model of the index a key uses |
| Q-12.3.3 | F-12.3.2: the `Z` of a bound timestamp | Trim it in the MySQL slot | The text format of `Bind` is shared by every dialect |
| Q-12.3.4 | F-12.3.4: a renamed constraint | An edit line | Drop and add is a rebuild of the key or `CHECK`, which can fail on the data; a person decides |
| Q-12.3.5 | F-12.3.11: the `LIMIT` of an `OFFSET` alone | 2^63 - 1 | The MySQL manual uses 2^64 - 1, which is not an `I64` |
| Q-12.3.6 | F-12.3.6: the table in `Ast.DropIndex` | Added | Every dialect can ignore it |
| Q-12.3.7 | F-12.3.7: `Render.split_at_values` | Both texts | The only change to the template path. 12.2b can move it into the `Adapter` |
| Q-12.3.8 | CI: the MySQL container | `scripts/mysql_local.sh start` after the checkout, not a `services:` entry | The relay's side runs in the container's shell from a mount of `tests/relay/`; a service starts before the checkout |
| Q-12.3.9 | The race: two relays on one database | `RELAY_MYSQL_KEEP=1` | A relay makes its databases again at start |

## 25. New work found

| Item | For |
| --- | --- |
| An index for each foreign key in MySQL DDL (Q-12.3.2) | Decision, then 12.3 follow-up |
| A race that interleaves sections on MySQL (a driver that waits after `RELEASE_LOCK`, as `postgres-interleave`) | 12.5 |
| A MySQL driver for basic-cli or basic-webserver (R128: not in 12.3) | Later |
| The translated `GROUPS` and `RIGHT JOIN` cases written with `ROWS` and `LEFT JOIN` for MySQL | 12.5 |

---

# Phase 12.2b findings: the DuckDB follow-up

Date: 2026-11-25. Compiler `roc_nightly-reify-linux_x86_64-2026-11-15-ee91030`. DuckDB 2.0.1 (`.tmp/duckdb/v2.0.1/`, the CLI and `libduckdb.so`). Scope: 05 §15 row 12.2 follow-up, 19 §8 row 12.2b, 03 R147 and R150 (with the `Batch` part of R145), R161 and R164 for the budget report. 03, 05 and 19 were not changed.

## 26. What was built

| Part | Where |
| --- | --- |
| `Adapter.repeated_upsert_key ?: [Refused, KeepsFirst]` (default `Refused`) and `Adapter.upsert_returning_in_order ?: Bool` (default true). DuckDB sets `KeepsFirst` and false | `src/Dialect.roc`, `src/Duckdb.roc` |
| `Batch.Template.repeat_check : [Off, Keys(List(U64)), AnyTwo]`, written by `Render.template` (`repeat_check`, `one_bound_form`) | `src/Render.roc` |
| `Batch.expand` checks all rows before the split (`repeats`, `row_key`, `bound`): one key text per row (each cell's bound form with its kind and byte count in front), a merge sort of the texts written as loops (`sorted_keys`, `bytes_order`), a repeat is two neighbours. A `NULL` cell skips the row; a cell the row leaves out refuses two or more rows. The error is `Unsupported("reify: ON CONFLICT DO UPDATE would change one row twice")`, before any statement | `src/Batch.roc` |
| `Batch.Template.one_row_steps : Bool`: true for a captured insert with `returning` when `returning_in_order` is false (R145), or when it has a conflict clause and `upsert_returning_in_order` is false (R150). `expand` then writes one row per statement; the runner sends them in one transaction, as any split write | `src/Render.roc`, `src/Batch.roc` |
| A rendered multi-row `VALUES` upsert (`DO UPDATE`) with `returning` on DuckDB: `NoForm` ("an upsert of several rows with RETURNING; give the rows as a list") | `Duckdb.insert` |
| A rendered multi-row `DO NOTHING` with `returning` on a dialect with `upsert_returning_in_order: false`: one row per step (`Render.ignore_each`), as `returning_in_order: false` does for every insert (Q-12.2b.1) | `Render.shapes` |
| `KEEP_BIN_DIR` for `scripts/build_budget.sh`: keeps a copy of each binary | `scripts/build_budget.sh` |
| DOC33 rows "Upsert with a repeated key" and "Upsert `RETURNING`" rewritten (no documented difference is left); the `Unsupported` row of the error catalogue | `docs/guide/duckdb.md`, `docs/guide/errors.md` |

`Render.split_at_values` stays where it is (R161).

Bound forms of the column types (R147 (5)): a type is in `Keys` only when two equal SQL values always bind in one form.

| SQL type (Roc type) | Bound form | One form |
| --- | --- | --- |
| `BOOLEAN` (`Bool`) | `Bool` | Yes |
| `SMALLINT`, `INTEGER`, `BIGINT` (the integers) | `Int(I64)` | Yes |
| `TEXT`, `VARCHAR(n)` (`Str`, a tag union without payloads) | `Text`, the exact bytes | Yes |
| `BYTEA`/`BLOB` (`List(U8)`) | `Bytes` | Yes |
| `DATE` (`Sql.Date`) | `YYYY-MM-DD` | Yes |
| `TIME` (`Sql.Time`) | `HH:MM:SS.ffffff`, fixed width | Yes |
| `TIMESTAMP` (`Sql.Timestamp`) | `YYYY-MM-DDTHH:MM:SS.ffffffZ`, fixed width | Yes |
| `UUID` (`Sql.Uuid`) | lowercase canonical text (only that form parses) | Yes |
| `REAL`, `DOUBLE` (`F32`, `F64`) | `Real` | No: `AnyTwo` |
| `NUMERIC(p, s)` (`Dec`) | `Dec` text | No: two values can round to one at the column's scale |
| `TIMESTAMPTZ` (`Postgres.Timestamptz`) | local text with its offset | No: one instant at two offsets |
| `JSON`, `JSONB` (`Sql.JsonOf`) | JSON text | No: key order and spaces |
| A list parameter, a plugin's type (`Named`) | text | No |

## 27. Exit test (19 §8 row 12.2b)

| Item | Result |
| --- | --- |
| Expects | `src/Duckdb.roc`: `repeat_check` for DuckDB `Keys` (one and two key columns), PostgreSQL `Off`, `DO NOTHING` `Off`, a float key and a key column not written (`AnyTwo`), a `Fixed` tenant column left out (alone: `AnyTwo`); `Batch.expand` for distinct keys, a repeat, two-column keys (the byte counts keep `1`+`1x` apart from `11`+`x`), `NULL` keys, an absent key field (two rows refused, one not), a float key, and one row per step with `returning` after the check of all rows; the rendered upsert with `returning` refused and `DO NOTHING` split. `src/Postgres.roc`: 21000 is `Other`. `tests/writes/main.roc`: the step counts on DuckDB and PostgreSQL |
| Writes on DuckDB 2.0.1 (`--lib`, through `tests/writes.py`) | 39 checks, 0 failed. New cases on a nullable unique key (`codes`): `upsert_repeated_key` and `upsert_repeated_key_returning` (DuckDB `Unsupported`, nothing sent, the table as before), `upsert_null_keys`, `upsert_distinct_keys`, `upsert_returning_order` (50 shuffled rows, 25 conflicts, `RETURNING` in input order), `upsert_ignore_returning_order` (the same with `on_conflict_ignore`). The "any order" exception of the `upsert` case is gone |
| Writes on PostgreSQL 15.18 | 39 checks, 0 failed. The repeated key fails with 21000 (`ON CONFLICT DO UPDATE command cannot affect row a second time`) and keeps nothing; the other cases give the same rows as DuckDB |
| `tests/writes.py` | A case with `fails`: its last write must fail with the repeated-key error, on the engine or before it (a `RENDER ERROR` line), and the check read after the writes before it must equal the expected rows |
| Golden | `writes.jsonl`: 12 new lines (`codes`, PostgreSQL and DuckDB); the DuckDB `upsert` and `upsert_ignore` lines changed (one row per step, `ordered: true`). `runner_adapters.txt`: 10 new lines (R145: captured rows with `RETURNING` one row per step in one transaction, without `RETURNING` one statement). No PostgreSQL, SQLite or MySQL line changed; `differential.jsonl`, `schema.jsonl`, `migrate_plans.txt`, `runner.txt` unchanged |

Revert checks, each with a time limit:

| Mutant | Result |
| --- | --- |
| DuckDB `repeated_upsert_key: Refused` (R147) | `upsert_repeated_key` and `upsert_repeated_key_returning` fail: DuckDB keeps a row and gives no error |
| DuckDB `upsert_returning_in_order: true` (R150, the field ignored) | `upsert`, `upsert_returning_order` and `upsert_ignore_returning_order` fail on the engine (rows out of order) |
| `one_row_steps` without `returning_in_order` (R145) | `tests/runner/adapters.roc` "captured, one row per step" fails |
| No compare of neighbours in `repeats` | 3 expects fail |
| A `NULL` key cell counted as a key | 1 expect fails |
| The check on the first row only (as after a split) | 5 expects fail |
| An absent key field not refused | 1 expect fails |
| No kind or byte count in front of a key cell | 1 expect fails |
| No sort of the key texts | 2 expects fail |

## 28. Findings

| # | Finding | Effect |
| --- | --- | --- |
| F-12.2b.1 | The order check of R150 (3) and (4), on DuckDB 2.0.1 with 50 shuffled rows, 25 of them conflicts (`.tmp/p122b/order.py`, the CLI; the `--lib` suites agree): the guarded multi-row upsert (`WITH reify_src ..`) and the plain multi-row `DO UPDATE` return the same order, not the input order; `DO NOTHING` returns its 25 inserted rows not in input order either. With `SET threads = 1` the upsert returns the updated rows first (each group in input order) and `DO NOTHING` is in input order: the order comes from the parallel conflict check. A plain multi-row insert with no conflict clause returns in input order for 50 and 5,000 rows (P11 again) | `Duckdb.insert` refuses a rendered multi-row upsert with `returning` (`NoForm`). R150 (2) applies to `DO NOTHING` too: a captured insert with any conflict clause and `returning` is one row per step. A rendered multi-row `DO NOTHING` with `returning` is one row per step (Q-12.2b.1) |
| F-12.2b.2 | SQLite 3.46.1 applies the rows of one multi-row `DO UPDATE` in turn: two rows with one key give one row, updated by the second, and no error. PostgreSQL fails with 21000. SQLite keeps `repeated_upsert_key: Refused` (the default), which does not describe it, and the rendered statement has no guard either. This has been so since Phase 5 | Q-12.2b.2 |
| F-12.2b.3 | An `insert_from` upsert with `returning` on DuckDB is not refused: its rows have no input order (the write suite compares `insert_from` in any order) | Q-12.2b.3 |
| F-12.2b.4 | R147's `AnyTwo` for a key column that the insert does not write: such a column is `DEFAULT` in every row (a target column not in the record) | `repeat_check` gives `AnyTwo`, as for a `Default` cell |
| F-12.2b.5 | Build cost of the check (static_speed binary, which has captured inserts). The first form (`List.sort_with`, `Bind.param` for the bound form, keys as `List(U8)` with `List.concat`) added 257,344 bytes. `List.sort_with` with a comparator was about 196 KB; `Bind.param` about 61 KB (the static program does not use it otherwise); `List.concat` of bytes brought the builtin wrapper `roc_builtins_list_concat` (21,608 bytes), which the program had not used. The built form (texts with `Str.concat`, a merge sort written as loops, `bound` in place of `Bind.param`) adds 26,568 bytes. Making `bound` not recursive made it larger (+4 KB) | §29.2; Q-12.2b.4. A rule for 08 §7: in run-time code, no `List.sort_with`, and no builtin the program may not have yet |

## 29. Build cost

### 29.1 R124: a PostgreSQL-only program

`roc check docs/guide/snippets/queries.roc`, a new empty cache each run, the two trees in turn, six rounds (`.tmp/p122b/r124.py`). A: before 12.2b (`ca8ac01`, a git worktree; `93fa1a2` after it changed only design docs). B: after 12.2b.

| Run | Tree | Runs | Lowest (s) | Median (s) | Highest (s) | Load (1 min) |
| --- | --- | ---: | ---: | ---: | ---: | --- |
| 16:12 UTC, after `ccc466b` | A, before | 6 | 2.05 | 2.18 | 2.22 | 3.9 to 4.1 |
| | B, after | 6 | 2.12 | 2.20 | 2.28 | 3.9 to 4.1 |
| 16:31 UTC, after `b66998d` | A, before | 6 | 2.16 | 2.19 | 2.33 | 6.0 to 7.7 |
| | B, after | 6 | 2.07 | 2.14 | 2.25 | 6.0 to 7.7 |

B against A: +0.02 s and -0.05 s, within the noise. No new module.

### 29.2 `scripts/build_budget.sh`

One build at a time; another project's compiler jobs ran on the machine, so the load was 2.6 to 6.7. "After" is `b66998d` (16:27 to 16:29 UTC), "before" is `ca8ac01` in the worktree (16:29 to 16:31 UTC). Each binary was kept (`KEEP_BIN_DIR`, `.tmp/p122b/bin-before/`, `.tmp/p122b/bin-after/`).

| Build | Time after (s) | Load | Time before (s) | Load | Peak memory after (GB) | Limit | Binary before (bytes) | Binary after (bytes) | Growth (bytes) |
| --- | ---: | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: |
| `static_speed` | 13.3 | 2.56 | 15.7 | 3.86 | 1.18 | 30 s, 4 GB | 1,410,696 | 1,437,264 | +26,568 |
| `dynamic_speed` | 88.7 | 2.63 | 107.3 | 4.57 | 2.03 | 150 s, 4 GB | 3,946,032 | 3,984,744 | +38,712 |
| `dynamic_dev` | 13.8 | 3.52 | 14.6 | 5.54 | 1.85 | 15 s, 8 GB | 4,747,176 | 4,800,640 | +53,464 |
| `runtime_one` | 9.8 | 4.12 | 11.0 | 6.68 | 0.56 | 30 s, 4 GB | 1,097,096 | 1,127,776 | +30,680 |

Every row is within its time and memory limit; the renderer markers are as before (0 of 4 in the static binary). R164: every row grows more than 16 KB, and `static_speed` grows (Q-12.2b.4). `dynamic_dev` took 13.8 s at load 3.5 (no run at load 3 or less was possible; the earlier run at 16:15 UTC, load 7.2, took 16.3 s with the first form of the check).

Where the bytes are (`nm -S`, function sizes of before and after compared):

| Build | Cause | Bytes |
| --- | --- | ---: |
| All | The new run-time functions of `Batch`: `repeats`, `row_key`, `bound`, `byte_items`, `with_cell`, `sorted_keys`, `bytes_order` (with `opt=speed`, about 22 KB of code); the rest is data and alignment | about 22,000 to 26,000 |
| All | `one_row_steps` (one more field and one test in `expand`) | 8 (static, measured alone) |
| `static_speed` | The 8 specialisations of `Sql.expanded` (generic over the result type) grow by 160 bytes each: the call of `repeats` and the field reads | 1,280 |
| `dynamic_speed`, `runtime_one`, `dynamic_dev` | The same, with fewer or more copies; `dynamic_dev` has no optimisation, so its code is larger | |

Static binary, step by step (each a build of `static_speed` alone, `.tmp/p122b/bin-*`):

| Form | Binary (bytes) | Against before |
| --- | ---: | ---: |
| Before 12.2b | 1,410,696 | 0 |
| 12.2b, `repeats` not called (`one_row_steps` only) | 1,410,704 | +8 |
| First form: `List.sort_with`, `Bind.param`, `List(U8)` keys | 1,668,040 | +257,344 |
| The same without the sort | 1,472,096 | +61,400 |
| Merge sort as loops | 1,472,200 | +61,504 |
| Own `bound` in place of `Bind.param` (`List(U8)` keys) | 1,450,048 | +39,352 |
| Texts (`Str`) in place of byte lists: built | 1,437,264 | +26,568 |
| `row_key` not called (the loop and the sort only) | 1,416,264 | +5,568 |

### 29.3 Engines

`scripts/all_tests.sh` (capped, about 15:50 to 16:10 UTC, load 3.7 to 5.9): pass, after `ccc466b`; the `Batch` change of `b66998d` then passed `roc test` of the package, the write expects, the golden `writes.jsonl` and the DuckDB writes again. `scripts/ci_local.sh` once, 16:32 to 17:37 UTC (load 7.4 at the start, other jobs on the machine), after `b66998d`:

| Job | Result |
| --- | --- |
| `test` | Pass |
| `engines: postgres-15` (writes: 39 checks, 0 failed) | Pass |
| `engines: pgvector` | Pass |
| `engines: sqlite-3.37.2` | Pass |
| `engines: sqlite-system` | Pass |
| `engines: duckdb-2.0.1` (differential 208, DDL 25, writes 39 checks, 0 failed) | Pass |
| `engines: mysql-8.4` | Pass |

No server or container of these runs is left.

## 30. Questions (decided provisionally)

| # | Question | Provisional default | Why |
| --- | --- | --- | --- |
| Q-12.2b.1 | F-12.2b.1: a rendered multi-row `on_conflict_ignore` with `returning` on DuckDB returns its rows in no fixed order | One row per step, in one transaction (`Render.shapes` with `upsert_returning_in_order: false`), as `returning_in_order: false` does for every insert | `DO NOTHING` has no guard to lose: PostgreSQL and DuckDB skip a repeated key in one statement, and one row per step skips it too. A refusal would also be a correct choice |
| Q-12.2b.2 | F-12.2b.2: SQLite applies two rows of one `DO UPDATE` with one key in turn, with no error; PostgreSQL fails with 21000. SQLite keeps `repeated_upsert_key: Refused` | Not changed in 12.2b. Proposal: a third value `EachInTurn` for SQLite (and MySQL's `on_duplicate_key` is already "each row in turn" by R147), with the `Batch` check and a guard for the rendered statement, as on DuckDB; or a documented difference, which needs the user (R136) | A different result from PostgreSQL on a built dialect since Phase 5; out of the scope of 12.2b |
| Q-12.2b.3 | F-12.2b.3: an `insert_from` upsert with `returning` on DuckDB | Not refused | Its rows have no input order, so R20 does not apply; the write suite compares `insert_from` in any order |
| Q-12.2b.4 | F-12.2b.5, R164: the check adds 26,568 bytes to `static_speed` (and 30 to 53 KB to the other rows), in every program with a captured insert, on every dialect | Keep the built form; within every time and memory limit. Alternative: the dialect gives the check as a function (a new optional `Spec` field, as `classify`), so that a program whose dialect is `Refused` does not hold its code; the template stays data. This changes R147 (2) and (3), so it needs a decision | R147's cost table expected some hundred bytes and the sort code. The measured cost is in the key texts and the loops at `opt=speed`, not in a copy per call site |

## 31. New work found

| Item | For |
| --- | --- |
| A decision on the size of the check (Q-12.2b.4) | Design agent |
| SQLite's repeated upsert key (Q-12.2b.2) | Decision, then 12.5 |
| 08 §7: no `List.sort_with` and no builtin new to the program in run-time code (F-12.2b.5) | 08, design agent |
| The order check of 50 rows for a captured upsert on SQL Server (`returning_in_order: false` now reaches `Batch`, R145) | 12.4 |

---

# Phase 12.2b2 findings: the size and reach of the repeated-key check

Date: 2026-11-25. Compiler `roc_nightly-reify-linux_x86_64-2026-11-15-ee91030`. Engines: PostgreSQL 15.18 (`scripts/pg15_local.sh`), SQLite 3.37.2 (`.tmp/sqlite-3.37.2/`) and 3.46.1 (system), DuckDB 2.0.1 (`--lib`). Scope: 19 §8 row 12.2b2, 05 §15, 03 R166 to R172 (with the table "R166: verification"), 08 §7 item 5. 03, 05, 08 and 19 were not changed. Commits: part A `2e9d3e6`, part B `8f48bbe`.

## 32. What was built

| Part | Where |
| --- | --- |
| `Batch.KeyCheck :: { run : List(Batch.Column), List(List(Code.Value)) -> Try({}, Str) }` with the method `run`, and the one value `Batch.key_check` (wraps `repeats`, `row_key`, `bound`, `byte_items`, `with_cell`, `sorted_keys`, `bytes_order`). No other code names these functions | `src/Batch.roc` |
| `Batch.When : [Always, Split]`; `Batch.Template.repeat_check : [Off, AnyTwo(When), Keys({ when : When, check : KeyCheck })]` | `src/Batch.roc` |
| The key cells: `Batch.Column.cell` `Field` gains `key : Bool`, which `Render.template` sets for the cells that `Keys` compares. This replaces `places : List(U64)` of R166 (1) and (2) (F-12.2b2.1, Q-12.2b2.1) | `src/Batch.roc`, `src/Render.roc` |
| `Render.repeat_check`: `Off` for a single captured record and for an insert without a `DO UPDATE` target; `when` is `Split` for `Refused`, else `Always` | `src/Render.roc` |
| `Batch.expand` checks after it has written the statements and before it returns (`checked`, `applies`): `Always` on all rows, `Split` only when there are two or more statements (R167). `checked` has `return`, so it is not copied into `expand` (F-12.2b2.2) | `src/Batch.roc` |
| `Adapter.repeated_upsert_key ?: [Refused, KeepsFirst, EachInTurn]`; SQLite and the toy dialect set `EachInTurn` | `src/Dialect.roc`, `src/Sqlite.roc`, `external/src/Toy.roc` |
| The SQLite guard of a rendered `DO UPDATE` with more than one source row (multi-row `VALUES`, `insert_from`): the CTE `reify_src`, `INSERT .. SELECT .. FROM reify_src WHERE <guard>`; the guard is `(SELECT CASE WHEN NOT EXISTS (SELECT 1 FROM reify_src WHERE <key> IS NOT NULL GROUP BY <key> HAVING count(*) > 1) THEN 1 ELSE abs(-9223372036854775807 - 1 - count(*) * 0) END FROM reify_src)` | `Sqlite.insert`, `Sqlite.guarded` |
| R169: a rendered multi-row `DO NOTHING` with `returning` on DuckDB is one row per step: already so since 12.2b (`Render.ignore_each`, its expect in `src/Duckdb.roc`); nothing changed | |
| Guide: the `Unsupported` row of the error catalogue names SQLite and the split case; the `on_conflict` row of the writes page says that two rows with one key fail on every dialect. The SQLite page itself is 12.5 (R168 (5)) | `docs/guide/errors.md`, `docs/guide/writes.md` |

## 33. R166: verification

Binary sizes in bytes. "Before" is `.tmp/p122b/bin-before/` (before 12.2b, `ca8ac01`), "12.2b" is `.tmp/p122b/bin-after/`, "A" is `.tmp/p122b2/bin/` (after part A, 18:19 to 18:22 UTC), "B" is `.tmp/p122b2/bin-b/` (after part B, 18:43 to 18:45 UTC).

| Build | Before | 12.2b | A | B | A against before | Limit | Result |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| `static_speed` | 1,410,696 | 1,437,264 | 1,409,224 | 1,409,224 | -1,472 (`.text` +1,016) | +1,024 | Pass |
| `dynamic_speed` | 3,946,032 | 3,984,744 | 3,963,256 | 3,963,256 | +17,224 (`.text` +9,800) | +4,096 | Fail (F-12.2b2.4) |
| `dynamic_dev` | 4,747,176 | 4,800,640 | 4,761,880 | 4,761,952 | +14,704 (`.text` +9,344) | +4,096 | Fail (F-12.2b2.4) |
| `runtime_one` | 1,097,096 | 1,127,776 | 1,098,904 | 1,098,904 | +1,808 | +4,096 | Pass |

| Check | How | Result |
| --- | --- | --- |
| The functions of 12.2b are gone | `symdiff.py` of 12.2b against A: net -21,871 (`dynamic_speed`), -32,479 (`dynamic_dev`), -22,389 (`runtime_one`); in `static_speed` the function sizes of 12.2b (the `repeats` group, about 22 KB) are not in A. The refusal text stays (the `AnyTwo` path of `checked`) | Pass |
| Positive control | `.tmp/p122b2/pc/one.roc` (`Sql.insert(posts, row).on_conflict(..)`) and `many.roc` (`Sql.insert_many(posts, [row, row]).on_conflict(..)`), static PostgreSQL, `--opt=speed`, capped, a new cache each (`.tmp/p122b2/pc.sh`) | 288,296 and 319,096: +30,800 (at least 15,000): pass |
| Mutant | `Render.repeat_check` writes `Keys` for a single record too (`if many or Bool.True`); `static_speed` alone (`.tmp/p122b2/sb.sh`, 120 s limit) | 1,441,520: +32,296 against A (at least 15,000): pass |
| Behaviour | `roc test src/main.roc` (250 expects with part B), `tests/writes/main.roc` (300 expects); writes on PostgreSQL 15.18 (41 checks), DuckDB 2.0.1 (41), SQLite 3.37.2 and 3.46.1 (30) after part A, 0 failed | Pass |
| R167 case and its revert check | `upsert_split_repeated_key` and `upsert_split_distinct_keys` on `tiny_pg` (and `tiny_duck`; `tiny_lite` from part B). Mutant `Split => Bool.False`: 2 package expects and 3 write expects fail; on PostgreSQL `upsert_split_repeated_key` fails (the later statement updates the row, no error) | Pass |
| R124 | `roc check docs/guide/snippets/queries.roc`, six rounds, a new cache each, A = `ca8ac01` (worktree `.tmp/wt-122b2-a`), B = part A (`.tmp/p122b2/r124.py`), load 10.9 (another project's `rustc` jobs) | A median 2.60 s (2.14 to 2.69), B 2.66 s (2.16 to 2.77): +0.06 s, within 0.5 s: pass |
| `dynamic_dev` time | the budget runs, and `dynamic_dev` alone (§35) | 14.54 s at load 2.94 (one sample; 13.0 s at 3.66): above 14 s at load 3 or less, so it goes to the design agent (Q-12.2b2.4) |

Static binary, step by step (`.tmp/p122b2/bin-*.bin`, each `static_speed` alone):

| Form | Binary | `.text` | Against before |
| --- | ---: | ---: | ---: |
| Before 12.2b | 1,410,696 | 858,191 | 0 |
| 12.2b, `repeats` not called (`one_row_steps` only) | 1,410,704 | 859,247 | +8 |
| R166 as written: `places : List(U64)`, `checked` copied into `expand` | 1,413,216 | 863,143 | +2,520 |
| The same, `checked` never called | 1,414,976 | 860,943 | +4,280 |
| The same, `check.run` not called | 1,415,128 | 861,335 | +4,432 |
| `KeyCheck` with no function (a `U64`) | 1,415,008 | 861,463 | +4,312 |
| `Keys(Box({ places, when, check }))` | 1,413,312 | 861,911 | +2,616 |
| `checked` with `return` (not copied) | 1,413,320 | 861,095 | +2,624 |
| The same, no `places` | 1,409,224 | 859,271 | -1,472 |
| Built: `checked` with `return`, `Field.key` in place of `places` | 1,409,224 | 859,207 | -1,472 |

## 34. Part B: the probes of R168 (3)

`.tmp/p122b2/probe/r168.py` (ctypes, an in-memory database, the table `codes (id INTEGER PRIMARY KEY, code TEXT UNIQUE, n INTEGER NOT NULL)` with `('a', 0)`):

| Probe | SQLite 3.37.2 | SQLite 3.46.1 |
| --- | --- | --- |
| (a) guard, rows `a, NULL, b, a` | Fails at the first step; nothing kept (`a` = 0) | The same |
| (a) guard, distinct keys `b, c, NULL, a` | Passes; `a` updated, three inserted | The same |
| (a) guard, `NULL` keys only and `z` | Passes; every `NULL` row inserted | The same |
| (a) no guard, `a, b, a` | No error; `a` = 0 + 1 + 4 (each row in turn: F-12.2b.2 again) | The same |
| (b) error text and class | `integer overflow`, code 1 (`SQLITE_ERROR`): `Server`, `Other` by `Dialect.sqlite_classify` | The same |
| (c) `RETURNING` of 50 shuffled rows, 25 conflicts, guarded and plain | 50 rows in input order, both forms | The same |
| (d) `DO NOTHING` with `a, b, a` | No error; the first `a` kept | The same |
| A constant operand (`- 0` in place of `- count(*) * 0`), distinct keys | No error on these versions; the built form keeps `count(*)` as R168 says | The same |

So the guard has a form on both versions, and SQLite keeps `upsert_returning_in_order` at its default (true); no fallback of R168 (3) was needed.

Tests of part B:

| Item | Result |
| --- | --- |
| Expects | `src/Sqlite.roc`: the guarded multi-row upsert with `RETURNING`, one row (no guard), `DO NOTHING` (no guard), rows of two shapes (two statements, no guard: F-12.2b2.6). `src/Duckdb.roc`: `Sqlite.spec` gives `Keys([3], Always)` |
| Write cases (`codes`, now also on SQLite) | New: `upsert_rendered_repeated_key` (fails on every engine: 21000, the DuckDB guard, `integer overflow`), `upsert_rendered_distinct_keys`, `upsert_rendered_null_keys`, `upsert_from_distinct_keys` (`insert_from` of the table into itself), `upsert_rendered_returning` (PostgreSQL and SQLite, input order), `upsert_shapes_repeated_key` (`members`, two shapes, `zed` twice: two statements on SQLite, refused before any statement; 21000 on PostgreSQL). PostgreSQL 47 checks, DuckDB 46, SQLite 3.37.2 44, SQLite 3.46.1 44: 0 failed. `tests/writes.py` accepts `integer overflow` as the repeated-key error |
| Golden | `differential.jsonl`: the SQLite line of `upsert_target` (a multi-row `DO UPDATE`) changed, no other line; `writes.jsonl`: new lines only; `schema.jsonl`, `runner.txt`, `runner_adapters.txt`, `migrate_plans.txt`, the external golden files: unchanged |
| Differential on SQLite | 3.37.2 and 3.46.1: 207 checks, 0 failed |

Revert checks, each with a time limit (600 s a run):

| Mutant | Result |
| --- | --- |
| SQLite `repeated_upsert_key` removed (`Refused`) | `upsert_repeated_key` and `upsert_repeated_key_returning` fail on both SQLite versions (one row, updated, no error). The split and two-shape cases still pass: `Split` refuses them (R167) |
| The SQLite guard removed | `upsert_rendered_repeated_key` fails on both versions |
| `Split` as `Off` (part A) | as §33 |

## 35. Build cost

`scripts/build_budget.sh` (one build at a time; another project's `rustc` jobs ran on the machine):

| Build | Time A (s) | Load | Time B (s) | Load | Peak memory B (GB) | Limit | Binary B |
| --- | ---: | ---: | ---: | ---: | ---: | --- | ---: |
| `static_speed` | 15.5 | 5.38 | 16.9 | 3.93 | 1.20 | 30 s, 4 GB | 1,409,224 |
| `dynamic_speed` | 124.0 | 5.53 | 113.0 | 4.89 | 1.97 | 150 s, 4 GB | 3,963,256 |
| `dynamic_dev` | 15.02 (over) | 8.97 | 14.96 | 6.86 | 1.84 | 15 s, 8 GB | 4,761,952 |
| `runtime_one` | 11.6 | 7.93 | 12.6 | 6.23 | 0.57 | 30 s, 4 GB | 1,098,904 |

The renderer markers are as before (0 of 4 in the static binary). Run B is within every limit; run A failed only by `dynamic_dev` at 15.02 s at load 9.0.

`dynamic_dev` alone (18:57 to 18:58 UTC), and alternated with the tree before 12.2b (`ca8ac01`, worktree `.tmp/wt-122b2-a`):

| Run | Tree | Time (s) | Load |
| --- | --- | ---: | ---: |
| 1 | 12.2b2 (B) | 14.54 | 2.94 |
| 2 | 12.2b2 (B) | 13.00 | 3.66 |
| 3 | Before 12.2b | 14.02 | 5.72 |
| 4 | 12.2b2 (B) | 12.92 | 5.05 |
| 5 | Before 12.2b | 13.94 | 5.71 |
| 6 | 12.2b2 (B) | 12.94 | 5.88 |

Run 1 is above 14 s at a load of 3 or less, so by R164 (4) and the table of 03 "R166: verification" it goes to the design agent (Q-12.2b2.4); `scripts/ci_local.sh` was not run after it. Alternated with the tree before 12.2b at one load, 12.2b2 is about 1 s faster, so the one slow sample looks like noise, not a regression.

R124 after part B (`.tmp/p122b2/r124.py`, six rounds, 18:58 UTC, load about 4.5): A (before 12.2b) median 2.13 s (2.07 to 2.21), B (part B) 2.16 s (2.08 to 2.29): +0.03 s, pass.

## 36. Findings

| # | Finding | Effect |
| --- | --- | --- |
| F-12.2b2.1 | R166 as written (`places : List(U64)` in `Keys`) kept 2.5 to 4.4 KB in `static_speed`, which has no captured list upsert: not the check (it is not in the binary, §33), but the reference counts and copies of a list in the template, in each of the 8 specialisations of `Sql.expanded` (+144 to +176 bytes each) and in `expand`. A box does not help. With the key cells marked in the columns (`Field.key`, a `Bool` in a list that the template already has), the binary is 1,472 bytes smaller than before 12.2b | Built with `Field.key`; `KeyCheck.run` takes the columns and the rows, not `places` (Q-12.2b2.1) |
| F-12.2b2.2 | `checked` as a plain `match` was copied into `expand` (+3.9 KB); with `return` (08 §7, 13 F-6.11 rule 2) it is one function (+584 bytes in `expand`) | Built with `return` |
| F-12.2b2.3 | The file size moves in steps that do not follow `.text`: 12.2b's `one_row_steps` added 1,056 bytes of `.text` and 8 bytes of file. A limit of 1,024 bytes of file is near that step size | §33 gives `.text` too |
| F-12.2b2.4 | `dynamic_speed` and `dynamic_dev` stay +17,224 and +14,704 bytes over before 12.2b (limit +4,096). These programs render at run time, so they hold the renderer and `Batch`. The check is not the cause: with `Render.repeat_check` not called, `dynamic_dev` is 4,761,912; with 12.2b's other renderer reads (`ignore_each`, `one_row_steps`) also removed, 4,757,360; with the two `Adapter` fields of 12.2b also removed, 4,757,432. The rest (about 10 KB, `--opt=dev`) is in `Batch.expand` and the template of 12.2b (`one_row_steps`, the `repeat_check` field), which every program that renders at run time reaches | Q-12.2b2.2 |
| F-12.2b2.5 | The probes of R168 (3) (§34): the guard works on 3.37.2 and 3.46.1, the error is `integer overflow` (`Other`), the guarded statement returns in input order, `DO NOTHING` keeps the first row | No fallback; `upsert_returning_in_order` stays true on SQLite |
| F-12.2b2.6 | A rendered `DO UPDATE` with rows of two shapes on SQLite (a `?:` field given in one literal row, left out in another) is two statements (`Render.by_shape`, `default_in_values: false`). Each is guarded, but a key repeated across them is applied in turn with no error. PostgreSQL, with `DEFAULT`, writes one statement and fails with 21000. A captured list of two shapes is refused (`upsert_shapes_repeated_key`) | Q-12.2b2.3 |
| F-12.2b2.7 | `Batch.Template` is no longer only data: `KeyCheck` holds a function. The fork compiles it at compile time with no error, and the positive control and the mutant show that the code is reached only through it | R166 (6) fallback not needed |

## 37. Questions (decided provisionally)

| # | Question | Provisional default | Why |
| --- | --- | --- | --- |
| Q-12.2b2.1 | F-12.2b2.1: `Keys` without `places`, and `KeyCheck.run` without the `List(U64)` of R166 (1) | Keep `Field.key`. The key text is built in column order, not target order; a repeat is still two equal texts | Internal types only; it is the change that meets R166's `static_speed` limit |
| Q-12.2b2.2 | F-12.2b2.4: `dynamic_speed` and `dynamic_dev` are over the +4,096 of the verification table | Accept as shared interface code of R147, R150 and R167 (as R166 (6) says for its fallback): the bytes are not the check, and both rows are in their time and memory limits | Removing them needs `one_row_steps` and `repeat_check` out of the template, which R145, R150 and R166 need |
| Q-12.2b2.4 | §35: `dynamic_dev` took 14.54 s at load 2.94 (once), above the 14 s of R164 (4) | No change. Alternated with the tree before 12.2b at load 5 to 6, 12.2b2 takes 12.9 s and the tree before 12.2b 14.0 s | One sample at the edge; the paired runs show no regression |
| Q-12.2b2.3 | F-12.2b2.6: a rendered multi-row `DO UPDATE` of two shapes on SQLite | Not changed in 12.2b2. Options: `NoForm` for a rendered `DO UPDATE` that `by_shape` splits ("give the rows as a list", as R150 (3)); or a check at render time of literal keys only | No row of 03 names it; a refusal removes a form that works with distinct keys |

## 38. New work found

| Item | For |
| --- | --- |
| Q-12.2b2.1 to Q-12.2b2.3 | Design agent |
| The SQLite page (DOC33-like) with the `integer overflow` text and the guard; the error catalogue text per engine (R168 (5)) | 12.5 |
| Q-12.2b2.4 (`dynamic_dev` at 14.54 s, load 2.94) | Design agent, before `scripts/ci_local.sh` and 12.3b |

# Phase 12.3b findings: the shared measure and the MySQL follow-up

Date: 2026-11-25 (UTC of the logs). Engines: MySQL 8.4.13 (image `mysql:8.4`), PostgreSQL 15.18, SQLite 3.37.2 and 3.46.1, DuckDB 2.0.1. Decisions: 03 R173 to R177 and R155 to R165. Commits: part A `29b0103`, part B `5850f5d`. 03, 05, 08 and 19 were not changed.

## 39. What was built

| Part | Item | Where |
| --- | --- | --- |
| A | The paired budget of R173: `pairs` (one warm-up build of each tree, then `PAIRS` rounds of reference then new, the median time and load of each tree, d), `timings` (one `--timings` build of each tree, logs kept), `refbins` (the four rows of the reference, binaries kept in `.tmp/r0/bin/`), `bytes DIR` (the section sum of each binary against the reference). The reference worktree `.tmp/wt-r0` at `8f48bbe` is made when it is missing | `scripts/budget_pair.sh` |
| A | The IR count of R173 (3), from `.tmp/p7/irc.sh` and `.tmp/rc/irq.sh`: the speed build stops when the bitcode is written; pre-LLVM and after `alwaysinline` (clang -O0), module and largest function | `scripts/ir_count.sh [TREE] [N]` |
| A | `PKG_DIR` (the package tree to build: both trees build the same program with the same script), `BUILD_FLAGS`, and the section sum of R175 (`text=`, `rodata=`, `relro=`, `sum=`) on each binary line | `scripts/build_budget.sh` |
| A | R176: `Render.finished` returns `NoForm` ("an upsert whose rows become more than one statement; give the rows as a list") when `Render.shapes` gives more than one statement for an insert with `DO UPDATE` (`Render.is_upsert`), on every dialect. `DO NOTHING` is not refused | `src/Render.roc:26-30`, `:44-50` |
| A | Tests of R176: SQLite expects (two shapes: `NoForm`; `DO NOTHING` of two shapes: two statements; rows of one shape with `DEFAULT`: one guarded statement); write cases `upsert_rendered_shapes_repeated_key` (PostgreSQL 21000, SQLite refused), `upsert_rendered_shapes_distinct_keys` (PostgreSQL, one statement, rows as before), `upsert_rendered_shapes_refused` (SQLite, distinct keys, refused before any statement); `tests/writes.py` accepts the `NoForm` text as the refusal; the must-not-compile case `sqlite_upsert_shapes` and its control; the row of the error catalogue | `src/Sqlite.roc`, `tests/writes/main.roc`, `tests/must-not-compile/`, `tests/must-compile/`, `docs/guide/errors.md` |
| B | R156 (1): `INDEX <fk> (<columns>)` before each `CONSTRAINT <fk> FOREIGN KEY` in `CreateTable` (not in the canonical snapshot text) and `CreateSnapTable` (`fk_index`) | `src/Mysql.roc` |
| B | R156 (2), (3): `AddConstraint` of a foreign key is `ADD INDEX .., ADD CONSTRAINT ..`; `DropConstraint` by `kind`: `DROP PRIMARY KEY`, `DROP FOREIGN KEY fk, DROP INDEX fk`, else `DROP CONSTRAINT` (the name match on `_pkey` is gone) | `src/Mysql.roc` |
| B | `Ast.DropConstraint.kind : [PrimaryKey, Unique, ForeignKey, Check]`, filled by the plan (`Check` for a column check, `PrimaryKey`, else the snapshot constraint's kind) | `src/Ast.roc`, `src/Migrate.roc` |
| B | Tests: expects for (1) to (3) with a two-column key; the DDL case `fk_schema_index_dropped` (MySQL: `DROP INDEX posts_team_score_index`, the schema index on the key columns of `posts_team_fkey`); the MySQL e2e uses the generic v5 to v7 (v5 drops the index on `posts.author`) and a v8 that also drops the foreign key of `posts.reviewer`; `verify!` after each version | `tests/schema/main.roc`, `examples/e2e/Migrations.roc` |
| B | DOC31: the index of each foreign key, the drop form, warning 1831 for an own index on the same columns, error 1061 for an index named as a foreign key; the constraint rename with the index | `docs/guide/mysql.md` |

## 40. Part B: the probes of R156 (5)

`.tmp/p123b/probe.sql`, `.tmp/p123b/probe2.sql` on MySQL 8.4.13:

| Probe | Result |
| --- | --- |
| `CREATE TABLE c (.., INDEX c_author_fkey (author), CONSTRAINT c_author_fkey FOREIGN KEY ..)` | One index `c_author_fkey` |
| (b) `CREATE INDEX c_author_idx ON c (author)` after it | Warning 1831 (duplicate index, deprecated), no error. `DROP INDEX c_author_idx` passes |
| (a) `ALTER TABLE c DROP FOREIGN KEY c_author_fkey, DROP INDEX c_author_fkey` | Passes, one statement; no index left |
| (a) `ALTER TABLE c ADD INDEX c_author_fkey (author), ADD CONSTRAINT c_author_fkey FOREIGN KEY ..` | Passes, one statement |
| (b) the schema index first, then the key with its own index | Warning 1831; the schema index can be dropped |
| Control: the schema index first, then the key with no index of its own | `DROP INDEX` of the schema index: error 1553 |
| `CREATE INDEX c_author_fkey ON c (..)` (the name of a foreign key of the table) | Error 1061 `Duplicate key name` |
| A two-column key: the one-statement drop | Passes; no index left |

So the one-statement forms of R156 (2) and (3) are built, and (b) is a warning, not an error: no stop.

Tests of part B:

| Item | Result |
| --- | --- |
| Expects | `roc test src/main.roc`: 251 passed |
| Golden | `schema.jsonl`: only `mysql` lines (the setup DDL and the new case); `migrate_plans.txt`: 5 lines, all in the `mysql` part (two `CREATE TABLE`, the drop and two adds of v6); the snapshot lines do not change; `differential.jsonl`, `writes.jsonl` and the PostgreSQL, SQLite and DuckDB lines unchanged |
| Schema, writes on MySQL | 29 checks and 28 checks, 0 failed |
| MySQL e2e (`scripts/e2e.sh mysql`) | Every check passes; `verify!` finds no drift after v5, v6 and v8 |
| Revert check: no index in `CreateTable` and `CreateSnapTable` | `fk_schema_index_dropped` fails with 1553; the e2e fails at `0005_indexes` with 1553 and the later versions fail after it |

## 41. Part A: R176 tests

| Item | Result |
| --- | --- |
| Expects | 250 passed; `tests/writes/main.roc` 304 passed |
| Writes | PostgreSQL 15.18 49 checks, SQLite 3.37.2 and 3.46.1 46 each, DuckDB 2.0.1 46: 0 failed |
| Golden | `writes.jsonl`: 4 new lines only; `differential.jsonl` and the external golden files unchanged (no case renders a two-shape `DO UPDATE` on SQLite or the toy) |
| Must not compile | `sqlite_upsert_shapes`: a compile time crash with the `NoForm` text; its control compiles and its expects pass |
| Revert check: the refusal off (`if Bool.False and ..`) | 1 package expect and 2 write expects fail; on both SQLite versions `upsert_rendered_shapes_repeated_key` and `upsert_rendered_shapes_refused` fail (two statements, no error) |
| `static_speed` alone before the commit (08 §7 item 5 (e)) | 1,409,224 bytes, section sum 1,081,950: the same as the reference |

## 42. The reference numbers (R173 (3), (5))

Reference tree `8f48bbe` (`.tmp/wt-r0`); binaries in `.tmp/r0/bin/` (`refbins`, 20:06 to 20:09 UTC, load 5 to 10).

| Row | File | `.text` | `.rodata` | `.data.rel.ro` | Section sum |
| --- | ---: | ---: | ---: | ---: | ---: |
| `static_speed` | 1,409,224 | 682,998 | 32,784 | 366,168 | 1,081,950 |
| `dynamic_speed` | 3,963,256 | 2,310,278 | 26,488 | 1,019,992 | 3,356,758 |
| `dynamic_dev` | 4,761,896 | 3,379,526 | 12,504 | 416,976 | 3,809,006 |
| `runtime_one` | 1,098,904 | 888,486 | 21,080 | 53,080 | 962,646 |

IR count, the 100-query dynamic program (`scripts/ir_count.sh`; the same count twice on the same source, so it is exact):

| Tree | Pre-LLVM module | Largest | After `alwaysinline` | Largest |
| --- | ---: | ---: | ---: | ---: |
| Reference `8f48bbe` | 195,669 | 15,704 | 435,280 | 29,804 |
| Part A `29b0103` | 194,143 (-0.78 %) | 15,704 | 433,366 | 29,804 |
| Part B `5850f5d` | 194,164 (-0.77 %) | 15,704 | 433,387 | 29,804 |

Where the time of `dynamic_dev` goes (one `--timings` build of each tree, 21:34 UTC, load 9 to 10; `.tmp/r0/timings-dynamic_dev-*.log`):

| Phase | Reference (ms) | Part B (ms) |
| --- | ---: | ---: |
| Type checking | 1,051 | 1,030 |
| Shared lowering and compile-time evaluation | 14,471 | 14,603 |
| of which monotype lowering | 10,075 | 10,159 |
| of which the wait for parallel workers | 6,843 | 6,984 |
| of which body sealing and commit | 2,790 | 2,727 |
| Specializing, static data, x64 backend, link | 345 | 325 |
| Build (the budget's measure) | 16.00 s | 16.09 s |

Fixed cost against cost for each query (`QUERIES=8`, three pairs after a warm-up, 21:34 UTC):

| Pair | Reference (s) | Load | Part B (s) | Load |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 4.45 | 8.25 | 4.42 | 8.25 |
| 2 | 4.14 | 8.31 | 4.12 | 8.21 |
| 3 | 4.25 | 9.23 | 4.23 | 9.45 |
| Median | 4.25 | 8.31 | 4.23 | 8.25 |

So at this load the program of 8 queries takes about 4.2 s and each further query about 30 ms ((16.05 - 4.25) / 392). Almost all of the time is the compile-time evaluation of the queries (monotype lowering), not code generation. A remedy of R173 (6) acts on that part.

## 43. Build cost (R173, R175, R164)

Section sums (R175) of `scripts/build_budget.sh` with `KEEP_BIN_DIR`, against the reference binaries (`scripts/budget_pair.sh bytes`). Part A: `PKG_DIR=.tmp/wt-a` (`29b0103`), 21:26 to 21:29 UTC; part B: this tree (`5850f5d`), 21:29 to 21:31 UTC.

| Row | Reference sum | A sum | A against ref | B sum | B against ref | B against A | B file against ref | Limit |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| `static_speed` | 1,081,950 | 1,081,950 | 0 | 1,081,950 | 0 | 0 | 0 | +1,024: pass |
| `dynamic_speed` | 3,356,758 | 3,345,142 | -11,616 | 3,345,078 | -11,680 | -64 | -12,008 | +16 KB: pass |
| `dynamic_dev` | 3,809,006 | 3,812,110 | +3,104 | 3,811,822 | +2,816 | -288 | +352 | +16 KB: pass |
| `runtime_one` | 962,646 | 974,166 | +11,520 | 974,102 | +11,456 | -64 | +12,512 | +16 KB: pass |

The single runs of the same builds (other projects' `z3` and `reify_rules` jobs ran on the machine):

| Row | A time (s) | Load | B time (s) | Load | B peak memory (GB) | Limit |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| `static_speed` | 22.09 | 5.62 | 17.13 | 4.28 | 1.24 | 30 s, 4 GB |
| `dynamic_speed` | 143.05 | 4.73 | 99.65 | 4.54 | 1.99 | 150 s, 4 GB |
| `dynamic_dev` | 19.31 | 4.46 | 16.24 | 4.52 | 1.79 | 15 s, 8 GB: by the pairs below |
| `runtime_one` | 19.40 | 4.28 | 11.68 | 6.38 | 0.59 | 30 s, 4 GB |

The renderer markers are as before (0 of 4 in the static binary). The `dynamic_speed` run of A, 143.05 s, is 95 % of its limit (R173 "Other rows": measure it as `dynamic_dev`); the run of B, 99.65 s, is 66 %, and the reference took 129.47 s at load 6.33. The code of B against A changes no `dynamic_speed` byte that a PostgreSQL program holds (part B is MySQL code, -64 bytes), so the A run is load (F-12.3b.4).

The paired budget of `dynamic_dev` (R173; `.tmp/r0/pairs.md`). Run 1 (21:31 UTC, after the four-row builds):

| Pair | Reference (s) | Load | Part B (s) | Load |
| ---: | ---: | ---: | ---: | ---: |
| Warm-up | 14.54 | 6.46 | 15.22 | 6.25 |
| 1 | 16.52 | 6.62 | 17.04 | 7.93 |
| 2 | 14.98 | 11.57 | 15.46 | 11.13 |
| 3 | 17.34 | 9.87 | 17.86 | 11.80 |
| 4 | 15.57 | 11.17 | 15.86 | 9.95 |
| Median | 16.05 | 10.52 | 16.45 | 10.54 |

d = +0.40 s. The median of the new tree is over 15 s, at a median load of 10.5; the reference is over 15 s at the same load. By R173 "Limit", the protocol ran once more, at a lower load: the script waited for a 1-minute load under 4 (21:43 UTC, load 3.91).

Run 2 (21:43 UTC):

| Pair | Reference (s) | Load | Part B (s) | Load |
| ---: | ---: | ---: | ---: | ---: |
| Warm-up | 13.95 | 3.91 | 14.08 | 4.03 |
| 1 | 14.29 | 4.04 | 13.98 | 4.74 |
| 2 | 14.72 | 4.57 | 14.71 | 4.81 |
| 3 | 14.95 | 4.70 | 14.71 | 5.22 |
| 4 | 14.06 | 5.26 | 14.03 | 5.97 |
| Median | 14.50 | 4.63 | 14.37 | 5.01 |

| R173 rule | Value | Result |
| --- | --- | --- |
| Limit: the median of the new tree at most 15 s | 14.37 s (run 2) | Pass |
| Margin: above 14 s at a median load of 4 or less | 14.37 s at a median load of 5.01 | Does not fire (load above 4); see F-12.3b.3 |
| Growth: d at most +0.5 s | -0.13 s (run 2); +0.40 s (run 1, load 10.5) | Pass |
| Growth: IR count at most +2 % | -0.77 % (194,164 against 195,669) | Pass |
| Bytes (R175) | the table above | Pass |

R124 (a PostgreSQL-only program, `roc check`) was not measured apart in 12.3b: part A adds about 10 lines to `Render`, part B is MySQL code and one `Ast` field; the `--timings` type checking of `dynamic_dev` is 1,030 ms against 1,051 ms.

`scripts/ci_local.sh` on `5850f5d` (after the pairs): `all_tests.sh` and the engine jobs postgres-15, pgvector, sqlite-3.37.2, sqlite-system, duckdb-2.0.1 and mysql-8.4 passed; the budget step skipped (it is the tables above).

## 44. Findings

| # | Finding | Effect |
| --- | --- | --- |
| F-12.3b.1 | R176 changes the bytes of the programs that render at run time in two ways: `runtime_one` +11,456 and `dynamic_speed` -11,680 (section sums), `dynamic_dev` +2,816; `static_speed` 0. The pre-LLVM IR count of the dynamic program falls by 1,526 instructions (-0.78 %). The check itself is a few instructions; the cause was not traced to a function (no `symdiff.py` run in 12.3b), so it is probably a change of inlining around `Render.finished` (the `steps` value and the early `return`). Each row is under 16 KB | No change. R173 (4) counts from the reference tree, so 12.4 starts with these bytes already in its allowance |
| F-12.3b.2 | DuckDB already refuses a rendered multi-row `DO UPDATE` with an absent field ("an upsert (ON CONFLICT DO UPDATE) of several rows with an absent field has no form on duckdb"), as its R136 guard (a CTE of `VALUES`) has no `DEFAULT`. So the R176 cases do not run on DuckDB; the refusal text differs from R176's | Q-12.3b.1 |
| F-12.3b.3 | The reference tree itself takes 14.50 s (median, load 4.6) and 16.05 s (load 10.5) for `dynamic_dev`. So the 15 s limit fails at a load near 10 for the reference too, and the margin rule (above 14 s at load 4 or less) is close to firing on code that has not changed since 12.2b2. The time is compile-time evaluation (monotype lowering, 10 of 16 s), about 4.2 s fixed and 30 ms for each query | Q-12.3b.2 |
| F-12.3b.4 | One run of `dynamic_speed` took 143.05 s (95 % of 150 s) at load 4.73 for part A, and 99.65 s for part B with the same `dynamic_speed` bytes within 64. The single run of the other rows has the same spread as `dynamic_dev` had | Q-12.3b.3 |
| F-12.3b.5 | MySQL: an index of the schema on the columns of a foreign key gives warning 1831 (a duplicate index) in DDL; the runner does not show warnings. An index named as a foreign key of its table is error 1061 | DOC31 rows in `docs/guide/mysql.md` |
| F-12.3b.6 | A MySQL database made before R156 has the index that MySQL made for each foreign key, also named as the key, so the new `DROP FOREIGN KEY fk, DROP INDEX fk` works there too, unless MySQL had dropped its own index for an index of the schema on the same columns (then `DROP INDEX fk` is error 1091). The plan cannot see this case | Q-12.3b.4 |
| F-12.3b.7 | `roc fmt` wants a blank line before a `##` comment inside a tag union (`src/Ast.roc`); the first all-tests run failed on it | Fixed before the commit |

## 45. Questions (decided provisionally)

| # | Question | Provisional default | Why |
| --- | --- | --- | --- |
| Q-12.3b.1 | F-12.3b.2: DuckDB's own refusal of a rendered multi-row `DO UPDATE` with an absent field, with a text other than R176's | Keep both texts; the error catalogue (12.5) lists the DuckDB text beside R176's | Both refuse before any statement; one shared text would need DuckDB's check moved into `Render` |
| Q-12.3b.2 | F-12.3b.3: the reference tree is near the 15 s limit at a moderate load | No code change in 12.3b (d is -0.13 s); 12.4 runs the pairs at load 4 or less. A remedy of R173 (6) for the monotype lowering of compile-time queries is for the design agent with the timings above | The rule measures growth against the reference, and there is none; the limit is the user's |
| Q-12.3b.3 | F-12.3b.4: `dynamic_speed` at 95 % of its limit in one run | Measure `dynamic_speed` with the pairs too when one run is at 90 % or more (R173 "Other rows"); not done in 12.3b, as the second single run was 66 % and the bytes did not change | A paired `dynamic_speed` is about 20 minutes of builds |
| Q-12.3b.4 | F-12.3b.6: a database from before R156 where MySQL dropped its own foreign key index | Document only (DOC31, 12.5): the drop of such a key fails with 1091 and the section is written by hand | Rare: a 12.3 database with an index of the schema on the key columns, a state 12.3 could not drop anyway (1553) |

## 46. New work found

| Item | For |
| --- | --- |
| Q-12.3b.1 to Q-12.3b.4 | Design agent |
| The DuckDB refusal text and R176's text in the error catalogue; F-12.3b.6 in DOC31 | 12.5 |
| A paired `dynamic_speed` mode is in `scripts/budget_pair.sh` already (`BUILD=dynamic_speed`), if a single run reaches 90 % | 12.4 |

# Phase 12.4 findings: the SQL Server dialect

Date: 2026-11-26 (UTC of the logs). Engines: SQL Server 16.0.4325.4 (the local image of `scripts/mssql_local.sh`), PostgreSQL 15, SQLite 3.37.2 and the system SQLite, DuckDB 2.0.1, MySQL 8.4. Decisions: 03 R108 to R178. Commits: `b943562` (part A), `0b87eca` (part B), `c278354` (the layout as text fields). 03, 05, 08 and 19 were not changed.

## 47. What was built

| Item | Where |
| --- | --- |
| The SQL Server dialect: `Caps` (`mssql`, `returning`, `right_join`, `on_conflict`, `savepoints`; no `row_locks`, no `distinct_on`), `spec` (`@pN`, `max_params` 2,098, `SaveTransaction`, `returning_in_order` false, `identity: Sequence`, `drop_dependents`, the history table of G53), `begin` (isolation by `SET TRANSACTION ISOLATION LEVEL`, then `READ COMMITTED` again; `read_only` refused), `classify` (2627, 2601, 547, 515, 1205, 3960, 1222), `sp_getapplock` lock, the `sys` catalog | `src/Mssql.roc:18-165` |
| The compiler: the context pass of R114 (`fixed`, `pred`, `value`, also no `ORDER BY` in a subquery without a limit), slot casts and `COLLATE` (R133), `OPENJSON` list parameter, `CONCAT`, `DATALENGTH` forms (R131), `COUNT_BIG`, `FILTER` as `CASE`, casts of `SUM` and `AVG`, `SYSUTCDATETIME()`, `APPLY` for `LATERAL`, `NULLS` keys, `OFFSET .. FETCH` with `ORDER BY (SELECT NULL)`, window rules (no `GROUPS`, `EXCLUDE`, `RANGE` offset; `ORDER BY (SELECT NULL)` for ranking functions), `WITH` and `OPTION (MAXRECURSION 0)`, set operations over a derived table | `src/Mssql.roc:166-716` |
| Writes: `INSERT .. OUTPUT INSERTED.. VALUES`, `MERGE INTO t WITH (HOLDLOCK) AS t1 USING (VALUES ..) AS reify_src (..)`, `UPDATE t1 .. FROM t AS t1, o`, `DELETE t1 .. FROM t AS t1` | `src/Mssql.roc:717-850` |
| DDL and plan nodes: named defaults and checks (G37), `ISJSON`, bounded key types (G41), `RESTRICT` as `NO ACTION`, `sp_rename`, dynamic drops of a column's constraints, `ALTER COLUMN` with the old default dropped and made again and the CHECKs that read the column kept (R153), sequences | `src/Mssql.roc:851-1147` |
| The captured insert forms (Q-12.4.1): `Batch.Template` fields `names`, `before`, `after`, `empty`; `Render.template` finds the `OUTPUT` text (`output_cut`) or the `MERGE` source (`source_cut`) | `src/Batch.roc:83-104`, `:541-590`; `src/Render.roc:160-215`, `:688-749` |
| The relay: a `MERGE` keeps its `;`; the columns of a batch with no described result come from the request; `--contend FILE`; `RELAY_MSSQL_KEEP=1` | `tests/relay_mssql.py` |
| Tests: the `mssql` target of the differential, writes, DDL and migration-plan suites and goldens; `tests/polarity_mutant.sh mssql`; must-not-compile cases with controls; `examples/e2e/MsTx.roc`, `Migrations.run_ms!`, `race.roc ms`; `tests/mssql_merge_race.py`; `tests/relay/mssql_contend.sql` | `tests/`, `examples/e2e/` |
| Wiring: `scripts/e2e.sh mssql`, `scripts/race.sh mssql`, `scripts/ci_local.sh` (local only, not the GitHub matrix) | `scripts/` |
| DOC32 `docs/guide/mssql.md` (the R129 exception first), rows in `docs/guide/errors.md`, `README.md`, `docs/guide/setup.md` | `docs/guide/` |

## 48. The exit test

| Row | Result |
| --- | --- |
| Goldens: the other dialects byte for byte | Unchanged: the non-`mssql` lines of `differential.jsonl` (828), `writes.jsonl`, `schema.jsonl` and the start of `migrate_plans.txt` are the old files |
| Must-not-compile with controls | `mssql_row_lock`, `mssql_groups_frame`, `mssql_timestamptz` (19 §8), and `mssql_upsert_optional`, `mssql_upsert_rendered_returning`: each refused with its text, each control compiles. `mssql_distinct_on` is not a case (F-12.4.12) |
| Differential on SQL Server | 198 checks, 0 failed |
| g6 mutant | `tests/polarity_mutant.sh mssql`: 37 of 52 polarity checks fail on the mutant: caught |
| G17 differences listed | `text_exact` and `text_order` do not run on SQL Server (R129, trailing spaces; the order of `'a'` and `'a '` is a tie); `text_trailing_space_mssql` shows `'a ' = 'a'`. `identity_column` does not run (identity outside the schema has no form). `upsert_null_keys` and `upsert_rendered_null_keys` are not SQL Server cases (F-12.4.2) |
| Writes | 39 checks, 0 failed: `MERGE` (captured and rendered), repeated keys (R136: 8672 or 2627, nothing kept), 50 shuffled rows with `RETURNING` in input order (R172), the split case (R167), bound date, time, timestamp and UUID (R157), `RETURNING` order of a rendered insert and of `insert_many` (R145) |
| Concurrent `MERGE` | `tests/mssql_merge_race.py`: 200 rounds, two sessions, 0 errors, every key n = 2; the mutant without `HOLDLOCK`: 141 errors 2627: caught |
| R176 expect | `src/Mssql.roc` expect and `mssql_upsert_rendered_returning` |
| Schema | 27 checks, 0 failed |
| Transactions e2e | `cli ms` with `--contend`: commit, serializable, a caught 2627, `SAVE TRANSACTION`, `read_only` refused before `BEGIN`, a real 1205 retried (attempt 2), 2628: all pass |
| Migrations e2e | ten versions, each applied, verified and checked; R153 (the CHECK holds after `INT` to `BIGINT`); a failed section keeps nothing: 82 checks in all pass. Revert check: without the kept CHECKs, 0004 fails with 5074 |
| Race | `scripts/race.sh mssql`: each section once, history complete, the index there (runner A ran `0002_race`, runner B `0001_race`) |
| Paired budget | §49: limit, margin, d, IR count and bytes pass |
| `scripts/ci_local.sh` | On `c278354`: `all_tests.sh` and the engine jobs postgres-15, pgvector, sqlite-3.37.2, sqlite-system, duckdb-2.0.1, mysql-8.4 and mssql-2022 passed (the mssql job: differential 198, DDL 27, writes 39, transactions and migrations, concurrent `MERGE` and its mutant, two runners); the budget step skipped (§49 is its measure) |

## 49. Build cost (R173, R175, R178)

Section sums (R175) of `scripts/build_budget.sh` with `KEEP_BIN_DIR` (2026-11-25 23:58 to 2026-11-26 00:00 UTC, tree `c278354`), against the reference binaries of §42 (`scripts/budget_pair.sh bytes`):

| Row | Reference sum | 12.4 sum | Against ref | 12.3b (§43) against ref | `.text` | File | Limit |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| `static_speed` | 1,081,950 | 1,081,214 | -736 | 0 | -2,384 | -1,800 | +1,024: pass |
| `dynamic_speed` | 3,356,758 | 3,344,342 | -12,416 | -11,680 | -12,576 | -16,000 | +16 KB: pass |
| `dynamic_dev` | 3,809,006 | 3,814,302 | +5,296 | +2,816 | +5,216 | +4,824 | +16 KB: pass |
| `runtime_one` | 962,646 | 974,390 | +11,744 | +11,456 | +11,680 | +12,616 | +16 KB: pass |

The first form of the captured insert layout (part A, `b943562`) measured `static_speed` 1,110,158 (+28,208) and `runtime_one` 991,014 (+28,368); a tree with part A's `Mssql` but the old `Batch` and `Render` measured 1,081,950. So the cost was the layout, which `c278354` replaced (F-12.4.9).

The single runs of the same builds:

| Row | Time (s) | Load | Peak memory (GB) | Limit |
| --- | ---: | ---: | ---: | --- |
| `static_speed` | 21.30 | 7.38 | 1.26 | 30 s, 4 GB |
| `dynamic_speed` | 99.02 | 7.98 | 2.07 | 150 s, 4 GB |
| `dynamic_dev` | 15.66 | 6.08 | 1.92 | 20 s (R178), 8 GB: by the pairs below |
| `runtime_one` | 14.87 | 6.27 | 0.62 | 30 s, 4 GB |

IR count, the 100-query dynamic program (`scripts/ir_count.sh`, load-independent):

| Tree | Pre-LLVM module | Largest | After `alwaysinline` | Largest |
| --- | ---: | ---: | ---: | ---: |
| Reference `8f48bbe` | 195,669 | 15,704 | 435,280 | 29,804 |
| 12.3b `5850f5d` | 194,164 (-0.77 %) | 15,704 | 433,387 | 29,804 |
| 12.4 `c278354` | 194,423 (-0.64 %) | 15,704 | 433,646 | 29,804 |

The paired budget of `dynamic_dev` (R173; `.tmp/r0/pairs.md`). The script waited for a 1-minute load under 4 and started at 00:04:49 UTC (load 3.83); other projects' builds then raised the load to 19 during the run:

| Pair | Reference (s) | Load | 12.4 (s) | Load |
| ---: | ---: | ---: | ---: | ---: |
| Warm-up | 14.57 | 3.83 | 15.14 | 4.55 |
| 1 | 14.68 | 5.15 | 14.63 | 5.88 |
| 2 | 14.35 | 8.04 | 32.15 | 7.87 |
| 3 | 16.20 | 19.29 | 14.17 | 15.39 |
| 4 | 14.29 | 13.48 | 13.97 | 11.53 |
| Median | 14.52 | 10.76 | 14.40 | 9.70 |

| R173 rule (R178 limits) | Value | Result |
| --- | --- | --- |
| Limit: the median of the new tree at most 20 s | 14.40 s | Pass |
| Margin: above 19 s at a median load of 4 or less | 14.40 s | Does not fire |
| Growth: d at most +0.5 s (12.3b to 12.5 together) | -0.12 s | Pass |
| Growth: IR count at most +2 % | -0.64 % | Pass |
| Bytes (R175) | the table above | Pass |

Pair 2 of the new tree (32.15 s) is one run at load 7.9 while other builds started; the median of four removes it, as R173 intends. No limit or trigger fired, so the protocol did not run again.

## 50. Findings

| # | Finding | Effect |
| --- | --- | --- |
| F-12.4.1 | The brief named the module `src/Tsql.roc`; 05 §15 row 12.4 and 19 name `src/Mssql.roc` and the case prefix `mssql_`. The module is `Mssql`, as 05 and 19 say | None |
| F-12.4.2 | A SQL Server unique key allows one `NULL` only (other engines: many). A captured or rendered upsert with two `NULL` keys fails with 2627 (`NULL` never matches in `ON`, so both rows insert) | Q-12.4.2; DOC32 row |
| F-12.4.3 | R129 shows in the differential: `'a '` equals `'a'` (count of distinct texts 4, not 5), and their order is a tie | `text_trailing_space_mssql`; DOC32 first row |
| F-12.4.4 | `MERGE` source rows have no `DEFAULT` (error 156). A captured upsert with a `?:` field, or a transform's default cell, has no form; a rendered upsert drops a column that every row leaves out, and refuses rows that leave out different columns | Q-12.4.1 |
| F-12.4.5 | `OUTPUT` of a multi-row statement has no order, so `returning_in_order` is false: an insert with `returning` is one row per step (R145). A rendered upsert of several rows with `returning` then becomes several statements, which R176 refuses | `mssql_upsert_rendered_returning`; DOC32 row |
| F-12.4.6 | SQL Server refuses a foreign key that makes a second path of actions from one table to another (1785): the DDL suite's `posts`, with two keys to `teams` (`CASCADE` and `SET NULL`), does not make. The package does not see this before the DDL runs | Q-12.4.3; the SQL Server schema of the suite uses `NO ACTION` for the second key |
| F-12.4.7 | A `BIT` column stores any non-zero number as 1 (no error). The package binds a `Bool` as 0 or 1, so only hand-written SQL meets it | `bool_is_0_or_1` is not a SQL Server case |
| F-12.4.8 | `ALTER COLUMN` fails when a CHECK reads the column (5074) or the column has a default. The plan keeps the CHECKs (definitions from `sys.check_constraints` whose text holds `[column]`), drops them and the default, changes the column, and makes them again. A CHECK whose text holds `[column]` in a string literal is also dropped and made again (no harm) | R153 holds; revert check caught 5074 |
| F-12.4.9 | The first form of Q-12.4.1 (a tag `layout` with a part list in `Batch.Template`) cost +28,208 bytes of `static_speed` (limit +1,024), though no budget program has a captured `MERGE`. Four plain fields cost -736 | Fixed before the measures of §49 (`c278354`) |
| F-12.4.10 | `sys.dm_exec_describe_first_result_set` gives no columns for a batch of several statements (the lock request), so the relay names its columns from the request. The lock request returns `CASE WHEN @r >= 0 THEN 1 ELSE 0 END` so that `granted` reads one integer | Relay only |
| F-12.4.11 | The relay removed a last `;`; a `MERGE` without it is error 10713 | Fixed in the relay (`SELECT` and `WITH` only lose it) |
| F-12.4.12 | No builder reaches `DISTINCT ON` on any dialect, so the must-not-compile case `mssql_distinct_on` of 19 §8 cannot be written; an expect in `src/Mssql.roc` covers the `NeedsCapability` text | Q-12.4.4 |
| F-12.4.13 | `FETCH NEXT 0 ROWS` is error 10744: a limit of 0 (a literal or a bound value) fails on SQL Server | Q-12.4.5 |
| F-12.4.14 | `INSERT .. VALUES` takes at most 1,000 rows (10738), but `max_params` 2,098 lets a captured insert of one or two columns have more rows in one statement. Not tested | Q-12.4.6 |
| F-12.4.15 | `on_conflict_ignore` with a repeated key in one statement: PostgreSQL keeps the first row, SQL Server fails with 2627 (both rows are `NOT MATCHED`). The repeat check of R166 covers `DO UPDATE` only | Q-12.4.7 |
| F-12.4.16 | The deadlock test needs `SET DEADLOCK_PRIORITY HIGH` in the second session, so that SQL Server rolls back the app's transaction (it picks the cheaper one otherwise) | `tests/relay/mssql_contend.sql` |
| F-12.4.17 | The plan's statements from the snapshot (`CREATE TABLE`, `ADD CONSTRAINT`) keep its double-quoted names, which SQL Server reads with `QUOTED_IDENTIFIER ON` (every current client; the relay's `sqlcmd -I`) | Documented in DOC32 |
| F-12.4.18 | An explicit value in an identity column does not move its sequence, so a later default can give a value that is there (2627) | DOC32 row |
| F-12.4.19 | `roc fmt tests/` formats the frozen `tests/*/proto/` files, which `scripts/all_tests.sh` leaves out; their line numbers then no longer match their `.expected` files | Restored from git before the commits |

## 51. Questions (decided provisionally)

| # | Question | Provisional default | Why |
| --- | --- | --- | --- |
| Q-12.4.1 | The captured `MERGE` form (R147, R166, R174) | As built: the dialect renders a captured upsert with ` USING DEFAULT VALUES AS [reify_src] (<columns>)` as the cut mark; `Render.template` cuts there (`names` false, `before` ` (VALUES `, `after` `)`), so a statement is `head (VALUES rows) AS [reify_src] (..) ON .. ;`. Key cells are marked `key` as before (R174), so `one_row_steps` and the `Split` check work unchanged. A captured insert with `OUTPUT` puts the `OUTPUT` text in `before`. Refused at build time: a `?:` field or a default cell in a `MERGE` (F-12.4.4); a captured value in `OUTPUT` | The rows stay in one statement and in input order; runtime cost is four text fields (F-12.4.9) |
| Q-12.4.2 | F-12.4.2: one `NULL` in a unique key | Document (DOC32); no lowering. The alternative is a filtered unique index (`CREATE UNIQUE INDEX .. WHERE c IS NOT NULL`) for a nullable unique column, which keeps goal 8 but changes the catalog and the plan | A design choice with catalog effects |
| Q-12.4.3 | F-12.4.6: two paths of actions (1785) | Document; the DDL fails with `Server(Other)` when it runs. A check in `Schema` for SQL Server could refuse it at build time | It needs the whole schema graph |
| Q-12.4.4 | F-12.4.12: `mssql_distinct_on` | No case; the expect stays. Add the case when a builder for `DISTINCT ON` exists | Nothing to refuse at the type level today |
| Q-12.4.5 | F-12.4.13: a limit of 0 | Document only | A bound limit cannot be checked at build time; a run-time check would be new run-time code |
| Q-12.4.6 | F-12.4.14: 1,000 rows in `VALUES` | New work: an optional adapter field `max_rows` (SQL Server 1,000) for `Batch.expand` | Run-time code (R171): measure its bytes first |
| Q-12.4.7 | F-12.4.15: `on_conflict_ignore` with a repeated key | Document; the engine refuses it (2627) and keeps nothing, which is safe | Same answer class as R136 (an error, nothing kept) |

## 52. New work found

| Item | For |
| --- | --- |
| Q-12.4.1 to Q-12.4.7 | Design agent |
| `max_rows` for `Batch.expand` (Q-12.4.6) | 12.5 or later |
| The SQL Server texts in the error catalogue (2627, 8672, 1785, 10744, 2628) | 12.5 |

# Phase 12.5 findings: close

Date: 2026-11-26 (UTC of the logs). Engines: PostgreSQL 15.18 (and 15.20 with pgvector), SQLite 3.37.2 and 3.46.1, DuckDB 2.0.1, MySQL 8.4.13, SQL Server 16.0.4325.4. Decisions: 03 R160 to R185. Commits: `42616b1` (R184), `5a633e5` (R165 tests), `6821580` (docs, catalogue, bundle test), and this section. 03, 05 and 08 were not changed; 19 §8 got the R182 wording.

## 53. What was built

| Item | Where |
| --- | --- |
| R184: `Dialect.Adapter.max_rows ?: U64` (absent: no limit), `Mssql` 1,000; `Render.template` copies it into the plain `U64` field `Batch.Template.max_rows` (the largest `U64` when absent); `Batch.expand` ends a step at `max_rows` rows as well as at `max_params` (one more condition in the loop that fills a step) | `src/Dialect.roc`, `src/Render.roc`, `src/Batch.roc`, `src/Mssql.roc` |
| R184 tests: expects in `src/Batch.roc` on a hand-made template (1,500 pairs: `[1000, 500]` with the limit, `[1049, 451]` without; 2,001 rows `[1000, 1000, 1]`); SQL Server write cases `max_rows_insert_1500` and `max_rows_upsert_split_repeated_key`, and an expect on the parameter counts of the first | `src/Batch.roc`, `tests/writes/main.roc`, `tests/expected/writes.jsonl` (2 new lines) |
| R165: the MySQL race that interleaves sections: `race my-interleave` waits 400 ms after `DO RELEASE_LOCK` when its session (`CONNECTION_ID()`) wrote the newest section; `my-check-interleaved` also needs two sessions; `scripts/race.sh mysql-interleave`, run by `scripts/e2e.sh mysql` | `examples/e2e/race.roc`, `scripts/race.sh`, `scripts/e2e.sh` |
| R165: differential cases `right_as_left` (a `LEFT JOIN` from `teams` gives the rows of `right`) and `frames_rows` (`ROWS BETWEEN CURRENT ROW AND CURRENT ROW` for the `GROUPS .. EXCLUDE TIES` frame gives the rows of `frames`), on all five targets | `tests/differential/Translated.roc`, `tests/expected/differential.jsonl` (10 new lines) |
| DOC34 and DOC30/DOC30a: a new page, with the tested snippet `engines.roc` (`to_sql()` on `Duckdb`, `Mysql`, `Mssql`) and the toy dialect quoted whole from `external/src/Toy.roc` | `docs/guide/dialects.md`, `docs/guide/snippets/engines.roc` |
| The SQLite page (R168 (5), R176): the guard and its `integer overflow`, the two-shape refusal, `DO NOTHING`, capabilities, rebuild migrations | `docs/guide/sqlite.md` |
| DOC32a to f (R179 to R185) | `docs/guide/mssql.md` |
| F-12.3b.6 (1091 on a database from before R156) | `docs/guide/mysql.md` |
| DOC33: the `Sql.create` row; the DuckDB refusal of an absent field (Q-12.3b.1) | `docs/guide/duckdb.md` |
| R170: the rows of `insert_from` with `returning` have no order on any engine; the `on_conflict` engines; the 1,000-row split | `docs/guide/writes.md` |
| DOC35 and ERR5: rows for `duckdb_row_lock`, `duckdb_savepoint`, `duckdb_fk_cascade`, `mssql_upsert_rendered_returning`, and two new cases with controls, `duckdb_upsert_absent_field` and `mssql_returning_capture` (R179 (4)); the repeated-key error of each engine; SQL Server 2627 (three causes), 8672, 1785, 10744, 2628, 10738 | `docs/guide/errors.md`, `tests/must-not-compile/`, `tests/must-compile/` |
| B1/B2: the bundle test builds `engines.roc` against the bundle of the package (`Duckdb`, `Mysql`, `Mssql` imported from it), runs its expects and its output | `scripts/bundle_test.sh` |
| The bundle table in setup (the dialect modules of `sql-<hash>`), the README map, intro, CI engines and layout | `docs/guide/setup.md`, `README.md` |
| R182: 19 §8 row 12.4 reads "`mssql_distinct_on` when a builder reaches `DISTINCT ON`" | `docs/design/19-new-dialects-design.md` |

## 54. The exit test (05 §15 row 12.5)

| Row | Result |
| --- | --- |
| `scripts/ci_local.sh` passes | On `6821580` (05:18 UTC): `all_tests.sh` and the engine jobs postgres-15, pgvector, sqlite-3.37.2, sqlite-system, duckdb-2.0.1, mysql-8.4 and mssql-2022 all `ok`; the budget step skipped (§55 is its measure). Differential: PostgreSQL 214, SQLite 209 each, DuckDB 210, MySQL 203, SQL Server 200 checks, 0 failed. Writes: PostgreSQL 49, SQLite 46 each, DuckDB 46, MySQL 28, SQL Server 41. Both interleave races pass |
| The bundle test passes with the new dialects imported from the bundles | `scripts/bundle_test.sh` inside the postgres-15 job (with `PGHOST`) and alone before it: `bundle test passed`, with `ok docs/guide/snippets/engines.roc with the bundle of the package` |
| Every §14.3 row within its limit, `dynamic_dev` by the paired budget | §55: pass |
| R184: a captured insert of 1,500 two-column rows on SQL Server writes 1,500 rows (revert: 10738) | `max_rows_insert_1500`: two statements, 1,000 and 500 rows; `n` 1,500 and the sums as plain Roc. Revert check (`max_rows` commented out of `Mssql.spec`): the case fails with `10738: The number of row value expressions in the INSERT statement exceeds the maximum allowed number of 1000 row values` |
| R184: a captured upsert of 1,500 rows with a key repeated across the split refused before any statement | `max_rows_upsert_split_repeated_key` (1,499 distinct keys then `k1` again): `Unsupported(reify: ON CONFLICT DO UPDATE would change one row twice)`, the seed row alone kept. It is split with or without R184 (2 parameters a row), so the `Split` check of R167 refuses it in both |
| R184 gate: `static_speed` within +1,024 of the reference, no row more than +2 KB from R184 | `static_speed` +16 against the reference (R184: +752 against 12.4's -736); the other rows +256, +1,040, +272 from R184 (§55). Passed, so committed; no DOC32 fallback row and no Later item |
| The MySQL interleave race (R165) | Both runners report sections; each section once, the history complete, the index there, two sessions in `race_log`. Control: the check after a plain `race mysql` run (one runner applied both files) fails `the sections were written by [[Int(1)]] sessions, not 2` |
| The `GROUPS` and `RIGHT JOIN` rewrites (R165) | `right_as_left` and `frames_rows` pass on MySQL, SQL Server, DuckDB, both SQLite targets and PostgreSQL |
| Golden files | `writes.jsonl` +2 lines, `differential.jsonl` +10 lines, no other line of any golden file changed |

## 55. Build cost (R173, R175, R178, R184)

Section sums (R175) of `scripts/build_budget.sh` with `KEEP_BIN_DIR` (03:18 to 03:20 UTC, load 2.6 to 3.7, tree `6821580`; the `src/` of this tree is `42616b1`), against the reference binaries of §42:

| Row | Reference sum | 12.5 sum | Against ref | 12.4 against ref (§49) | From R184 | Time (s) | Load | Peak (GB) | Limit |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| `static_speed` | 1,081,950 | 1,081,966 | +16 | -736 | +752 | 14.29 | 2.61 | 1.26 | 30 s, 4 GB, +1,024 bytes: pass |
| `dynamic_speed` | 3,356,758 | 3,344,598 | -12,160 | -12,416 | +256 | 90.50 | 2.76 | 2.08 | 150 s, 4 GB, +16 KB: pass |
| `dynamic_dev` | 3,809,006 | 3,815,342 | +6,336 | +5,296 | +1,040 | 13.29 | 3.43 | 1.88 | 20 s, 8 GB, +16 KB: pass (time by the pairs) |
| `runtime_one` | 962,646 | 974,662 | +12,016 | +11,744 | +272 | 9.97 | 3.73 | 0.60 | 30 s, 4 GB, +16 KB: pass |

The renderer markers are as before (0 of 4 in the static binary). The R184 gate ran before its commit on `static_speed` and `runtime_one` alone (01:51 UTC, load 5): the same bytes as above.

IR count, the 100-query dynamic program (`scripts/ir_count.sh`): pre-LLVM 194,437 (-0.63 % against the reference's 195,669; 12.4: 194,423), after `alwaysinline` 433,660; largest function 15,704 and 29,804 as before.

The paired budget of `dynamic_dev` (R173; `.tmp/r0/pairs.md`), two runs:

| Run | Start (UTC) | Warm-up ref / new (s) | Pairs ref (s) | Pairs new (s) | Median ref | Median new | Median load ref / new | d |
| --- | --- | --- | --- | --- | ---: | ---: | --- | ---: |
| 1 | 03:21 (load 3.58) | 13.68 / 13.61 | 13.82, 14.06, 14.13, 14.37 | 14.55, 14.42, 14.41, 15.07 | 14.10 | 14.48 | 6.20 / 7.60 | +0.38 s |
| 2 | 03:23 (load 7.36) | 13.69 / 14.32 | 14.78, 14.78, 14.42, 13.90 | 14.08, 14.25, 14.60, 14.00 | 14.60 | 14.16 | 6.16 / 5.79 | -0.44 s |

| R173 rule (R178 limits) | Value | Result |
| --- | --- | --- |
| Limit: the median of the new tree at most 20 s | 14.48 s and 14.16 s | Pass |
| Margin: above 19 s at a median load of 4 or less | 14.48 s | Does not fire |
| Growth: d at most +0.5 s (12.3b to 12.5 together) | +0.38 s (run 1), -0.44 s (run 2) | Pass |
| Growth: IR count at most +2 % | -0.63 % | Pass |
| Bytes (R175, R184) | the table above | Pass |

The load rose from 3.6 to 8.5 during run 1 (other projects' jobs); the wait for a load under 4 was met at its start only. The two runs differ by 0.8 s in d on code that differs by nothing, so d of one run has about that spread; both are inside the allowance.

## 56. Bundles

`scripts/bundle.sh` with the default URL bases (05:26 UTC, tree `6821580`; `src/`, `adapters/` and `postgres-wire/` are the same in this commit), `.tmp/bundles/urls.txt`:

| Bundle | File | Bytes |
| --- | --- | ---: |
| roc-postgres-wire | `7sXM6K8Mk8xRn2AHegggsixhLa63KnfDigD88bRhheKU.tar.zst` (the published 0.0.1, unchanged) | 10,222 |
| sql | `sql-HwetpSfNjjmncmdaA3J3MPJdKCLcj5enfk6FsTgJisNG.tar.zst` | 193,780 |
| pg-session | `pg-session-GaNQATP4DB5gcaQQuRoFFQhTsVnkW1yHeEKYZxyQF2Mg.tar.zst` | 2,872 |
| basic-cli | `basic-cli-3d1bpbFMFXeqxRPRyYNaZBbzS3vGdsD8N91vQSVgDia5.tar.zst` | 3,943 |
| basic-webserver | `basic-webserver-FyAChEDBYeKQEct36xrpiiKvxpwJu1xYhyTXS9sJcZcf.tar.zst` | 5,148 |

URL bases: `https://github.com/Karakatiza666/roc-postgres-wire/releases/download/0.0.1/` for the first, `https://github.com/Karakatiza666/roc-reify-sql-builder/releases/download/0.0.1/` for the others. A change of `src/` after this commit changes every hash but the first.

## 57. Findings

| # | Finding | Effect |
| --- | --- | --- |
| F-12.5.1 | `Batch.roc` cannot import `Render` (Render imports Batch), so its expects use a hand-made `Template` | The R184 expects are in `src/Batch.roc` as asked, on a template that `Render` does not write |
| F-12.5.2 | A 1,500-row upsert of two columns is split by `max_params` alone (2,098 / 2 = 1,049 rows), so the R184 upsert case is refused by R167's `Split` with or without R184. Its revert check shows nothing; the insert case is the one that needs R184 | Recorded; the upsert case stays as the brief's regression case |
| F-12.5.3 | `Iter.fold(U64.to(..))` in a top-level test constant of 1,500 rows evaluates at compile time in about 9 s for the whole writes program; a plain-Roc expected result with a quadratic `find_first_index` (as `code_upserted`) for 1,500 rows was avoided | No distinct-key 1,500-row upsert case |
| F-12.5.4 | 19 G12 and the 12.3 row name a must-not-compile case `mysql/distinct_on.roc`, which does not exist, for the reason of R182: no builder reaches `DISTINCT ON` | Q-12.5.2 |
| F-12.5.5 | Two refusals had no must-not-compile case: DuckDB's absent field in a rendered multi-row `DO UPDATE` and SQL Server's `RETURNING` of a captured value. A third, SQL Server's rendered multi-row upsert whose rows leave out different fields (`src/Mssql.roc:781`), still has none, so it is not in the catalogue | The first two are cases now; Q-12.5.3 |
| F-12.5.6 | `docs/guide/types.md` lists PostgreSQL and SQLite types only; the types of the three new dialects are on their pages in parts | Q-12.5.4 |
| F-12.5.7 | The MySQL migration table of `mysql.md` had a three-cell row (1061) under a two-column header | Fixed with the F-12.3b.6 row |

## 58. Questions (decided provisionally)

| # | Question | Provisional default | Why |
| --- | --- | --- | --- |
| Q-12.5.1 | How the template says "no row limit" | The largest `U64`, written by `Render.template` when `Adapter.max_rows` is absent; one comparison in `expand` | R179 (5) forbids a tag in `Batch.Template`; 0 as "no limit" would need a second test in the loop |
| Q-12.5.2 | F-12.5.4: `mysql_distinct_on` | The same as R182: no case, the expect on the `NeedsCapability` text stays; 19 G12's wording to change as R182 did for SQL Server | Nothing reaches the node |
| Q-12.5.3 | F-12.5.5: a case for SQL Server's rendered upsert of rows of different shapes | Later, with its catalogue row | Rare form; the build stops with a clear text today |
| Q-12.5.4 | F-12.5.6: a types table for DuckDB, MySQL and SQL Server | After 0.0.1 (docs only) | The dialect pages give the types that differ |
| Q-12.5.5 | 05 §15.1: mark DOC30 to DOC35, DOC30a, DOC32a to f and ERR5 as done | Left to the design agent (05 is its file) | The brief scopes edits to 20 and 19 §8 |

## 59. New work found

| Item | For |
| --- | --- |
| Q-12.5.1 to Q-12.5.5 | Design agent |
| The release (Phase 11 part B): tag, GitHub release with the five files of §56, B3 against the published URLs | Main session, with the user's go-ahead |
