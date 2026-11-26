#!/usr/bin/env bash
# The steps of .github/workflows/tests.yaml, on this machine, one heavy job at a
# time and each capped (scripts/capped.sh).
#
#   test     scripts/all_tests.sh (check, expects, examples, the differential
#            cases against their golden file, the migration plans against
#            theirs, the must-not-compile harness, the snapshot check)
#   engines  the matrix: PostgreSQL 15 (a private server, scripts/pg15_local.sh,
#            stopped at the end), SQLite 3.37.2 without JSON1 (built from the
#            pinned amalgamation, scripts/sqlite_3372.sh) and this machine's
#            SQLite; on each, the smoke queries and the differential suite
#            (tests/differential.py over tests/expected/differential.jsonl), the
#            DDL cases (tests/schema.py), the write cases (tests/writes.py) and
#            the end-to-end reads, writes, transactions and migrations (Phase 8:
#            plan, file, apply, verify across eight schema versions) through
#            basic-cli's app in pipe mode (scripts/e2e.sh LIBRARY); on
#            PostgreSQL, the transaction checks of Phase 7 and the migration
#            checks of Phase 8 through the PostgreSQL driver of Phase 10, the
#            HTTP checks of a running basic-webserver app (Phase 11) and
#            two runners at once (scripts/e2e.sh postgres), the checks of
#            postgres-wire/ on its own (postgres-wire/scripts/engines.sh), the
#            driver's own checks and the differential suite through it
#            (scripts/pg_driver.sh), and the local bundle test (B2,
#            scripts/bundle_test.sh); on each, the external
#            plugins' and the toy dialect's cases (external/scripts/engines.sh,
#            Phase 9); the example apps (scripts/examples.sh: examples/shop/
#            on PostgreSQL, examples/tasks/ in the sqlite-system job; and the
#            DDL of their migration files, tests/schema.py --snapshot); the pgvector cases on a container of
#            pgvector/pgvector:pg15 when docker has the image (03 R69,
#            external/scripts/pgvector_local.sh)
#            DuckDB 2.0.1 (12.2: the pinned release in .tmp/duckdb/v2.0.1,
#            scripts/duckdb_201.sh): the relay's smoke test in both modes, the
#            differential suite, the DDL and write cases through libduckdb, and
#            the transactions and migrations (scripts/e2e.sh duckdb)
#            MySQL 8.4 (12.3: the container of scripts/mysql_local.sh, started
#            when it is not running and removed at the end): the relay's smoke
#            test, the differential suite, the DDL and write cases, and the
#            transactions, migrations and two runners (scripts/e2e.sh mysql)
#            SQL Server 2022 (12.4: the container of scripts/mssql_local.sh,
#            started when it is not running and removed at the end): the
#            relay's smoke test, the differential suite, the DDL and write
#            cases, and the transactions, migrations and two runners
#            (scripts/e2e.sh mssql). Local only: not in the GitHub matrix
#   budget   scripts/build_budget.sh, with --budget only
#
# Usage: ROC=/path/to/roc scripts/ci_local.sh [--budget]
#   CC: the C compiler for SQLite 3.37.2 (default cc; else `zig cc` when zig is on
#   the PATH or in ~/.local/zig)
#
# What it cannot reproduce: the GitHub runner image, the setup-roc action (it
# builds the compiler from .roc-version; here ROC is given), the postgres:15
# container (here the postgres:15-alpine binaries under bubblewrap), the
# caches and the schedule.
set -uo pipefail
. "$(dirname "$0")/env.sh"
cd "$REPO"
budget=0
[ "${1:-}" = --budget ] && budget=1

results=()
failed=0
step() {
	local name="$1"
	shift
	echo "=== $name"
	if "$@"; then
		results+=("ok    $name")
	else
		results+=("FAIL  $name")
		failed=1
	fi
}

# test
step "test: scripts/all_tests.sh" env ROC="$ROC" BUILD_BUDGET=0 scripts/all_tests.sh

# engines: postgres-15
pg_smoke() {
	scripts/pg15_local.sh start || return 1
	PSQL="$REPO/scripts/pg15_local.sh psql" python3 -I tests/smoke.py postgres 15 &&
		PSQL="$REPO/scripts/pg15_local.sh psql" python3 -I tests/differential.py tests/expected/differential.jsonl postgres &&
		PSQL="$REPO/scripts/pg15_local.sh psql" python3 -I tests/schema.py tests/expected/schema.jsonl postgres --snapshot=tests/snapshot/db/postgres/schema.sql --snapshot=examples/shop/db/schema.sql &&
		PSQL="$REPO/scripts/pg15_local.sh psql" python3 -I tests/writes.py tests/expected/writes.jsonl postgres &&
		PSQL="$REPO/scripts/pg15_local.sh psql" external/scripts/engines.sh postgres &&
		PGHOST=127.0.0.1 PGPORT="${PG_PORT:-55441}" scripts/e2e.sh postgres &&
		PSQL="$REPO/scripts/pg15_local.sh psql" PGHOST=127.0.0.1 PGPORT="${PG_PORT:-55441}" scripts/examples.sh postgres &&
		scripts/pg15_local.sh auth &&
		PGHOST=127.0.0.1 PGPORT="${PG_PORT:-55441}" postgres-wire/scripts/engines.sh &&
		PGHOST=127.0.0.1 PGPORT="${PG_PORT:-55441}" scripts/pg_driver.sh &&
		PGHOST=127.0.0.1 PGPORT="${PG_PORT:-55441}" scripts/bundle_test.sh
	local status=$?
	scripts/pg15_local.sh stop
	return $status
}
trap 'scripts/pg15_local.sh stop' EXIT
step "engines: postgres-15" pg_smoke

# engines: pgvector (03 R69), when docker and the image pgvector/pgvector:pg15 are here
if command -v docker >/dev/null 2>&1 && docker image inspect pgvector/pgvector:pg15 >/dev/null 2>&1; then
	step "engines: pgvector" "$CAPPED" 1G 400 external/scripts/pgvector_local.sh
else
	results+=("skip  engines: pgvector (no docker or no image pgvector/pgvector:pg15)")
fi

# engines: sqlite-3.37.2
if [ -z "${CC:-}" ] && ! command -v cc >/dev/null 2>&1; then
	zig="$(command -v zig || ls -d "$HOME"/.local/zig/*/zig 2>/dev/null | sort -V | tail -1)"
	[ -n "$zig" ] && export CC="$zig cc"
fi
lite_smoke() {
	scripts/sqlite_3372.sh "$REPO/.tmp/sqlite-3.37.2" >/dev/null || return 1
	python3 -I tests/smoke.py sqlite "$REPO/.tmp/sqlite-3.37.2/libsqlite3.so.0" 3.37.2 &&
		python3 -I tests/differential.py tests/expected/differential.jsonl sqlite "$REPO/.tmp/sqlite-3.37.2/libsqlite3.so.0" &&
		python3 -I tests/schema.py tests/expected/schema.jsonl sqlite "$REPO/.tmp/sqlite-3.37.2/libsqlite3.so.0" --snapshot=tests/snapshot/db/sqlite/schema.sql --snapshot=examples/tasks/db/schema.sql &&
		python3 -I tests/writes.py tests/expected/writes.jsonl sqlite "$REPO/.tmp/sqlite-3.37.2/libsqlite3.so.0" &&
		external/scripts/engines.sh sqlite "$REPO/.tmp/sqlite-3.37.2/libsqlite3.so.0" &&
		scripts/e2e.sh "$REPO/.tmp/sqlite-3.37.2/libsqlite3.so.0"
}
step "engines: sqlite-3.37.2" lite_smoke

# engines: sqlite-system
system_smoke() {
	python3 -I tests/smoke.py sqlite system &&
		python3 -I tests/differential.py tests/expected/differential.jsonl sqlite system &&
		python3 -I tests/schema.py tests/expected/schema.jsonl sqlite system --snapshot=tests/snapshot/db/sqlite/schema.sql --snapshot=examples/tasks/db/schema.sql &&
		python3 -I tests/writes.py tests/expected/writes.jsonl sqlite system &&
		external/scripts/engines.sh sqlite system &&
		scripts/e2e.sh system &&
		scripts/examples.sh sqlite
}
step "engines: sqlite-system" system_smoke

# engines: duckdb-2.0.1 (each run capped; libduckdb has memory_limit 1GB, 03 R138)
duck_smoke() {
	scripts/duckdb_201.sh || return 1
	"$CAPPED" 4G 300 python3 -I tests/relay_smoke.py duckdb &&
		"$CAPPED" 4G 300 python3 -I tests/relay_smoke.py duckdb-lib &&
		"$CAPPED" 4G 900 python3 -I tests/differential.py tests/expected/differential.jsonl duckdb &&
		"$CAPPED" 4G 600 python3 -I tests/schema.py tests/expected/schema.jsonl duckdb &&
		"$CAPPED" 4G 600 python3 -I tests/writes.py tests/expected/writes.jsonl duckdb &&
		scripts/e2e.sh duckdb
}
step "engines: duckdb-2.0.1" duck_smoke

# engines: mysql-8.4 (the relay runs capped; the container has a 1 GB limit)
my_smoke() {
	local started=0 status=0
	if ! docker ps --format '{{.Names}}' | grep -qx "${MYSQL_CONTAINER:-reify-mysql-local}"; then
		scripts/mysql_local.sh start || return 1
		started=1
	fi
	"$CAPPED" 2G 300 python3 -I tests/relay_smoke.py mysql &&
		"$CAPPED" 2G 900 python3 -I tests/differential.py tests/expected/differential.jsonl mysql &&
		"$CAPPED" 2G 600 python3 -I tests/schema.py tests/expected/schema.jsonl mysql &&
		"$CAPPED" 2G 600 python3 -I tests/writes.py tests/expected/writes.jsonl mysql &&
		scripts/e2e.sh mysql || status=1
	[ "$started" = 1 ] && scripts/mysql_local.sh stop
	return $status
}
step "engines: mysql-8.4" my_smoke

# engines: mssql-2022 (the relay runs capped; the container has its own memory limit)
ms_smoke() {
	local started=0 status=0
	if ! docker ps --format '{{.Names}}' | grep -qx "${MSSQL_CONTAINER:-reify-mssql-local}"; then
		scripts/mssql_local.sh start || return 1
		started=1
	fi
	"$CAPPED" 2G 300 python3 -I tests/relay_smoke.py mssql &&
		"$CAPPED" 2G 1200 python3 -I tests/differential.py tests/expected/differential.jsonl mssql &&
		"$CAPPED" 2G 900 python3 -I tests/schema.py tests/expected/schema.jsonl mssql &&
		"$CAPPED" 2G 900 python3 -I tests/writes.py tests/expected/writes.jsonl mssql &&
		scripts/e2e.sh mssql || status=1
	[ "$started" = 1 ] && scripts/mssql_local.sh stop
	return $status
}
step "engines: mssql-2022" ms_smoke

# budget
if [ "$budget" = 1 ]; then
	step "budget: scripts/build_budget.sh" scripts/build_budget.sh
else
	results+=("skip  budget (pass --budget)")
fi

echo "=== summary"
printf '%s\n' "${results[@]}"
exit $failed
