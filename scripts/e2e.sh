#!/usr/bin/env bash
# The end-to-end reads of Phase 4 (tests/e2e/, 05 §15), the transactions of
# Phase 7, the migrations of Phase 8 (tests/e2e/Migrations.roc) and the
# search example of Phase 6 (tests/search/) through the real platforms.
# Usage: ROC=/path/to/roc scripts/e2e.sh [LIBRARY...]
#
# The checks of tests/e2e/cli*.roc are one app per engine (23 §27), each
# built in its own job: cli_lite (SQLite), cli_pg, cli_duck, cli_my, cli_ms.
# Without LIBRARY: builds tests/e2e/cli_lite.roc and tests/search/cli.roc
# (basic-cli 0.29.0) and tests/e2e/server.roc (basic-webserver 0.22.0) and
# runs each on the SQLite that its platform bundles (3.49).
# With LIBRARY (a libsqlite3 shared library, or `system`): builds cli_lite.roc
# and tests/search/cli.roc and runs each in pipe mode against each LIBRARY (tests/e2e.py), such as
# SQLite 3.37.2 without JSON1, which neither platform can load. The LIBRARY
# `postgres` instead runs the transaction checks of Phase 7 and the migrations
# of Phase 8 on the PostgreSQL server at PGHOST:PGPORT through the PostgreSQL
# driver of Phase 10 (`cli_pg`), then through the basic-webserver driver
# (tests/e2e/server_pg.roc, Phase 10b), a running basic-webserver app over
# HTTP (tests/e2e/serve_pg.roc, tests/http_pg.py, Phase 11), and two migration runners at once
# (scripts/race.sh postgres, then postgres-interleave). Without LIBRARY, the
# race also runs on SQLite. The LIBRARY `duckdb` runs the DuckDB transactions
# and migrations of Phase 12.2 (`cli_duck`) through tests/relay_duckdb.py
# --lib (LIBDUCKDB) with the second session of tests/relay/duckdb_contend.sql.
# The LIBRARY `mysql` runs the MySQL transactions and migrations of Phase 12.3
# (`cli_my`) through tests/relay_mysql.py with the second session of
# tests/relay/mysql_contend.sql (a real deadlock), then two migration runners
# at once (scripts/race.sh mysql), and two that interleave sections
# (scripts/race.sh mysql-interleave, 03 R165). It needs the container of
# scripts/mysql_local.sh.
# The LIBRARY `mssql` runs the SQL Server transactions and migrations of
# Phase 12.4 (`cli_ms`) through tests/relay_mssql.py with the second session
# of tests/relay/mssql_contend.sql (a real deadlock, 1205), then two
# migration runners at once (scripts/race.sh mssql). It needs the container
# of scripts/mssql_local.sh.
# With the LIBRARY duckdb, mysql or mssql, E2E_RELAY_PARTS="cli uniques import
# nested race dialects rows" (default all) splits the run the same way:
# dialects runs the engine's dialects app (tests/e2e/dialects_duck.roc,
# dialects_my.roc or dialects_ms.roc: the common checks of
# tests/e2e/DialectsCommon.roc and the engine's module, 03 R422, R423, R480)
# and rows runs tests/e2e/rows.roc through the relay.
# Without LIBRARY, the part dialects runs tests/e2e/dialects_lite.roc on
# basic-cli's SQLite (`dialects_lite lite FILE`); with a SQLite LIBRARY, it
# runs the same app in pipe mode through tests/e2e.py (03 R481), after cli and
# search. One app per engine, each built in its own job (F-15n.6).
# The part import runs `MigrateCli import` (03 R414) on basic-cli's SQLite
# without LIBRARY (tests/import/dialects_lite.roc), and through the relay
# with duckdb, mysql or mssql (dialects_duck.roc, dialects_my.roc,
# dialects_ms.roc): one app per engine with their shared module
# tests/import/ImportCommon.roc (03 R485), each built in its own job
# (F-15j2.2) as .tmp/e2e/import_<engine>.
#
# Each build and run is capped (scripts/capped.sh); the binaries and the
# server's database file stay under .tmp/e2e/.
set -euo pipefail
. "$(dirname "$0")/env.sh"
cd "$REPO"
out="$REPO/.tmp/e2e"
mkdir -p "$out"
# The nested-list checks through an engine relay (tests/e2e/nested.roc), built once.
build_nested() {
	[ -n "${nested_built:-}" ] && return 0
	[ -n "${E2E_NO_BUILD:-}" ] && [ -x "$out/nested" ] && return 0
	roc_capped build tests/e2e/nested.roc --output="$out/nested" >"$out/nested.build.log" 2>&1 || {
		cat "$out/nested.build.log"
		exit 1
	}
	nested_built=1
}
# E2E_PARTS="cli search server uniques dialects import" (default all) splits the run without LIBRARY:
# cli (the basic-cli checks), search (tests/search/, its own part: its build takes about 500 s), server (basic-webserver, the race)
# and uniques (tests/e2e/uniques.roc, which key a unique violation names,
# 03 R270: a small app of its own, built and run with each LIBRARY too).
# The uniques part also builds and runs tests/e2e/rows.roc (ready_single, raw
# rows and the reply check, 03 R297, R301, R302) on basic-cli's SQLite. The
# part dialects builds and runs tests/e2e/dialects_lite.roc (03 R422, R480);
# with a SQLite LIBRARY, E2E_PARTS="cli dialects" (default all) splits the
# run too: cli runs cli_lite and search runs search through tests/e2e.py, dialects runs
# dialects_lite through it.
e2e_part() {
	[ -z "${E2E_PARTS:-}" ] && return 0
	case " $E2E_PARTS " in *" $1 "*) return 0 ;; esac
	return 1
}
# E2E_NO_BUILD=1 reuses the cli_* and search binaries already in .tmp/e2e/, so
# that one job builds them (`E2E_BUILD_ONLY=1 scripts/e2e.sh x`) and each
# engine run is its own job of at most 600 s. E2E_PG_PARTS="cli numeric u128 arrays rows import
# server http race" (default all) splits the LIBRARY `postgres` the same way.
pg_part() {
	[ -z "${E2E_PG_PARTS:-}" ] && return 0
	case " $E2E_PG_PARTS " in *" $1 "*) return 0 ;; esac
	return 1
}

relay_part() {
	[ -z "${E2E_RELAY_PARTS:-}" ] && return 0
	case " $E2E_RELAY_PARTS " in *" $1 "*) return 0 ;; esac
	return 1
}

# Builds the app $1 from $2, unless E2E_NO_BUILD=1 and its binary is there
# (one app per job: build it alone with `$ROC build $2 --output=.tmp/e2e/$1`,
# then run with E2E_NO_BUILD=1, N-15.11).
build_one() {
	local app="$1" src="$2"
	[ -n "${E2E_NO_BUILD:-}" ] && [ -x "$out/$app" ] && return 0
	roc_capped build "$src" --output="$out/$app" >"$out/$app.build.log" 2>&1 || {
		cat "$out/$app.build.log"
		exit 1
	}
}

# Runs a dialects app (the command after $1) and checks that the engine
# $1's own checks ran (03 R482): an app that lost its engine module would
# still pass its common checks. The app's report is kept in .tmp/e2e/.
run_dialects() {
	local engine="$1" log="$out/dialects_$1.log"
	shift
	"$@" 2>&1 | tee "$log"
	grep -qx "ok    $engine: the engine's own checks" "$log" || {
		echo "the dialects app did not run the $engine checks"
		return 1
	}
}

# Whether the selected parts run the app $1 (cli_lite, cli_pg, cli_duck,
# cli_my, cli_ms, search or uniques), so that a run builds only what it runs
# (N-15.22): `E2E_PG_PARTS=numeric` builds none of them. The cli checks are
# one app per engine (23 §27): cli_lite (basic-cli's SQLite, and a SQLite
# LIBRARY through tests/e2e.py), cli_pg, cli_duck, cli_my and cli_ms.
# E2E_BUILD_ONLY=1 with a LIBRARY builds every app that the LIBRARY runs.
runs_app() {
	local app="$1" lib
	shift
	if [ "$#" = 0 ]; then
		case "$app" in
		cli_lite) e2e_part cli ;;
		search) e2e_part search ;;
		uniques) e2e_part uniques ;;
		*) return 1 ;;
		esac
		return
	fi
	for lib in "$@"; do
		case "$lib:$app" in
		# cli_pg, uniques pg: the part cli.
		postgres:cli_pg | postgres:uniques) [ -n "${E2E_BUILD_ONLY:-}" ] || pg_part cli ;;
		duckdb:cli_duck | mysql:cli_my | mssql:cli_ms) [ -n "${E2E_BUILD_ONLY:-}" ] || relay_part cli ;;
		duckdb:uniques | mysql:uniques | mssql:uniques) [ -n "${E2E_BUILD_ONLY:-}" ] || relay_part uniques ;;
		mysql:keys_my | mssql:keys_ms) [ -n "${E2E_BUILD_ONLY:-}" ] || relay_part cli ;;
		postgres:keys_pg) [ -n "${E2E_BUILD_ONLY:-}" ] || pg_part cli ;;
		postgres:* | duckdb:* | mysql:* | mssql:*) false ;;
		# A SQLite library: tests/e2e.py runs cli_lite and search (the part cli).
		*:cli_lite) [ -n "${E2E_BUILD_ONLY:-}" ] || e2e_part cli ;;
		*:search) [ -n "${E2E_BUILD_ONLY:-}" ] || e2e_part search ;;
		*) false ;;
		esac && return 0
	done
	return 1
}
# Builds the app $1 from $2 when the selected parts run it, unless
# E2E_NO_BUILD=1 and its binary is there.
build_app() {
	local app="$1" src="$2"
	shift 2
	runs_app "$app" "$@" || return 0
	build_one "$app" "$src"
}

build_app uniques tests/e2e/uniques.roc "$@"
build_app keys_my tests/e2e/keys_my.roc "$@"
build_app keys_ms tests/e2e/keys_ms.roc "$@"
build_app keys_pg tests/e2e/keys_pg.roc "$@"
if [ "$#" = 0 ] && e2e_part uniques; then
	echo "# unique keys, basic-cli's SQLite"
	"$CAPPED" 2G 60 "$out/uniques" lite
	build_one rows tests/e2e/rows.roc
	echo "# one row, raw rows, the reply check, basic-cli's SQLite"
	"$CAPPED" 2G 60 "$out/rows" lite
fi
if [ "$#" = 0 ] && e2e_part dialects; then
	build_one dialects_lite tests/e2e/dialects_lite.roc
	echo "# the common checks and SQLite's own (tests/e2e/dialects_lite.roc), basic-cli's SQLite"
	rm -f "$out/dialects_lite.sqlite"
	run_dialects sqlite "$CAPPED" 2G 60 "$out/dialects_lite" lite "$out/dialects_lite.sqlite"
fi
# `MigrateCli import` on the four other engines (03 R412 to R414, R485;
# tests/import/dialects_<engine>.roc, one app per engine). Each run makes its
# module and plan under $out/import-<engine>/.
import_dir() {
	rm -rf "$out/import-$1"
	mkdir -p "$out/import-$1"
	echo "$out/import-$1"
}
if [ "$#" = 0 ] && e2e_part import; then
	build_one import_lite tests/import/dialects_lite.roc
	echo "# import, plan, adopt, basic-cli's SQLite (tests/import/dialects_lite.roc)"
	"$CAPPED" 2G 60 "$out/import_lite" lite "$(import_dir lite)"
fi
for engine in lite pg duck my ms; do
	build_app "cli_$engine" "tests/e2e/cli_$engine.roc" "$@"
done
build_app search tests/search/cli.roc "$@"
if [ -n "${E2E_BUILD_ONLY:-}" ]; then
	build_nested
	exit 0
fi
if [ "$#" = 0 ]; then
	if e2e_part cli; then
	echo "# basic-cli 0.29.0"
	# Its transaction checks make a database file in the current directory.
	(cd "$out" && "$CAPPED" 4G 120 ./cli_lite)
	fi
	if e2e_part search; then
	echo "# search, basic-cli 0.29.0"
	"$CAPPED" 4G 120 "$out/search"
	fi
	if e2e_part server; then
	roc_capped build tests/e2e/server.roc --output="$out/server" >"$out/server.build.log" 2>&1 || {
		cat "$out/server.build.log"
		exit 1
	}
	echo "# basic-webserver 0.22.0"
	(cd "$out" && "$CAPPED" 4G 120 ./server)
	echo "# two migration runners at once, basic-cli's SQLite"
	scripts/race.sh sqlite
	fi
else
	for lib in "$@"; do
		if [ "$lib" = postgres ]; then
			# The transactions of Phase 7 (tests/e2e/BankPg.roc), a deadlock,
			# and the migrations of Phase 8 (tests/e2e/Migrations.roc) on
			# PostgreSQL through the driver of Phase 10, then two runners at once.
			if pg_part cli; then
			"$CAPPED" 4G 120 "$out/cli_pg"
			echo "# the key of an insert, PostgreSQL (returning_key)"
			"$CAPPED" 2G 60 "$out/keys_pg"
			echo "# unique keys, PostgreSQL"
			"$CAPPED" 2G 60 "$out/uniques" pg
			fi
			# `Sql.Numeric` (03 R298; tests/e2e/numeric.roc, an app of its own).
			if pg_part numeric; then
			roc_capped build tests/e2e/numeric.roc --output="$out/numeric" >"$out/numeric.build.log" 2>&1 || {
				cat "$out/numeric.build.log"
				exit 1
			}
			echo "# exact decimals, PostgreSQL"
			"$CAPPED" 2G 60 "$out/numeric"
			fi
			# `Postgres.u128` (27 R544; tests/e2e/u128.roc, an app of its own).
			if pg_part u128; then
			build_one u128 tests/e2e/u128.roc
			echo "# U128 as a domain over NUMERIC(39), PostgreSQL"
			"$CAPPED" 2G 60 "$out/u128"
			fi
			# List columns read back (03 R300; tests/e2e/arrays.roc, an app of its own).
			if pg_part arrays; then
			if ! { [ -n "${E2E_NO_BUILD:-}" ] && [ -x "$out/arrays" ]; }; then
			roc_capped build tests/e2e/arrays.roc --output="$out/arrays" >"$out/arrays.build.log" 2>&1 || {
				cat "$out/arrays.build.log"
				exit 1
			}
			fi
			echo "# arrays, PostgreSQL"
			"$CAPPED" 2G 60 "$out/arrays"
			fi
			# `ready_single`, raw rows and the reply check (03 R297, R301,
			# R302; tests/e2e/rows.roc, an app of its own).
			if pg_part rows; then
			build_one rows tests/e2e/rows.roc
			echo "# one row, raw rows, the reply check, PostgreSQL"
			"$CAPPED" 2G 60 "$out/rows" pg
			fi
			# `MigrateCli import` and `adopt`, native enum and domain columns
			# (03 R305, R306; tests/import/main.roc, an app of its own). It
			# writes its module and plan under $out/import-files.
			if pg_part import; then
			if ! { [ -n "${E2E_NO_BUILD:-}" ] && [ -x "$out/import" ]; }; then
			roc_capped build tests/import/main.roc --output="$out/import" >"$out/import.build.log" 2>&1 || {
				cat "$out/import.build.log"
				exit 1
			}
			fi
			rm -rf "$out/import-files"
			mkdir -p "$out/import-files"
			echo "# import, adopt, native enum and domain columns, PostgreSQL"
			"$CAPPED" 2G 60 "$out/import" "$out/import-files"
			fi
			# The same checks through the basic-webserver driver (PgServer,
			# Phase 10b), and its limit of 64 streams.
			if pg_part server; then
			roc_capped build tests/e2e/server_pg.roc --output="$out/server_pg" >"$out/server_pg.build.log" 2>&1 || {
				cat "$out/server_pg.build.log"
				exit 1
			}
			echo "# basic-webserver 0.22.0, PostgreSQL"
			"$CAPPED" 4G 180 "$out/server_pg"
			fi
			if pg_part http; then
			# 03 R101, R96: a running PgServer app under HTTP requests
			# (tests/e2e/serve_pg.roc, tests/http_pg.py); the server stops
			# at the last request, a crash, or its time limit.
			roc_capped build tests/e2e/serve_pg.roc --output="$out/serve_pg" >"$out/serve_pg.build.log" 2>&1 || {
				cat "$out/serve_pg.build.log"
				exit 1
			}
			echo "# basic-webserver 0.22.0, PostgreSQL, over HTTP"
			http_port="${HTTP_PORT:-57443}"
			HTTP_PORT="$http_port" "$CAPPED" 4G 120 "$out/serve_pg" >"$out/serve_pg.log" 2>&1 &
			server=$!
			status=0
			"$CAPPED" 1G 120 python3 -I tests/http_pg.py "$http_port" || status=$?
			kill "$server" 2>/dev/null || true
			wait "$server" 2>/dev/null || true
			if [ "$status" != 0 ]; then
				cat "$out/serve_pg.log"
				exit "$status"
			fi
			fi
			if pg_part race; then
			echo "# two migration runners at once, PostgreSQL"
			scripts/race.sh postgres
			echo "# two migration runners that interleave sections, PostgreSQL"
			scripts/race.sh postgres-interleave
			fi
			continue
		fi
		if [ "$lib" = duckdb ]; then
			# 03 R138, R135: libduckdb (memory_limit 1GB, 2 threads) and a
			# second session that makes a real write-write conflict.
			if relay_part cli; then
			echo "# DuckDB, transactions and migrations"
			"$CAPPED" 4G 180 python3 -I tests/relay_duckdb.py --lib --contend tests/relay/duckdb_contend.sql "$out/cli_duck" duck
			fi
			if relay_part uniques; then
			echo "# unique keys, DuckDB"
			"$CAPPED" 2G 120 python3 -I tests/relay_duckdb.py --lib "$out/uniques" duck
			fi
			if relay_part nested; then
			echo "# DuckDB, nested lists (03 R250)"
			build_nested
			"$CAPPED" 4G 180 python3 -I tests/relay_duckdb.py --lib "$out/nested" duck
			fi
			if relay_part dialects; then
			build_one dialects_duck tests/e2e/dialects_duck.roc
			echo "# the common checks and DuckDB's own (tests/e2e/dialects_duck.roc)"
			run_dialects duckdb "$CAPPED" 2G 120 python3 -I -u tests/relay_duckdb.py --lib "$out/dialects_duck" duck
			fi
			if relay_part rows; then
			build_one rows tests/e2e/rows.roc
			echo "# one row, raw rows, the reply check, DuckDB"
			"$CAPPED" 2G 120 python3 -I -u tests/relay_duckdb.py --lib "$out/rows" duck
			fi
			if relay_part import; then
			build_one import_duck tests/import/dialects_duck.roc
			echo "# import, adopt!, DuckDB (tests/import/dialects_duck.roc)"
			"$CAPPED" 2G 120 python3 -I -u tests/relay_duckdb.py --lib "$out/import_duck" duck "$(import_dir duck)"
			fi
			continue
		fi
		if [ "$lib" = mysql ]; then
			# 03 R135: a second session that makes a real deadlock (1213).
			if relay_part cli; then
			echo "# MySQL, transactions and migrations"
			"$CAPPED" 4G 300 python3 -I tests/relay_mysql.py --contend tests/relay/mysql_contend.sql "$out/cli_my" my
			echo "# MySQL, the key of an insert on two sessions (returning_key)"
			"$CAPPED" 2G 120 python3 -I tests/relay_mysql.py "$out/keys_my" my
			fi
			if relay_part uniques; then
			echo "# unique keys, MySQL"
			"$CAPPED" 2G 120 python3 -I tests/relay_mysql.py "$out/uniques" my
			fi
			if relay_part nested; then
			echo "# MySQL, nested lists (03 R250)"
			build_nested
			"$CAPPED" 4G 300 python3 -I tests/relay_mysql.py "$out/nested" my
			fi
			if relay_part dialects; then
			build_one dialects_my tests/e2e/dialects_my.roc
			echo "# the common checks and MySQL's own (tests/e2e/dialects_my.roc)"
			run_dialects mysql "$CAPPED" 2G 300 python3 -I -u tests/relay_mysql.py "$out/dialects_my" my
			fi
			if relay_part rows; then
			build_one rows tests/e2e/rows.roc
			echo "# one row, raw rows, the reply check, MySQL"
			"$CAPPED" 2G 300 python3 -I -u tests/relay_mysql.py "$out/rows" my
			fi
			if relay_part import; then
			build_one import_my tests/import/dialects_my.roc
			echo "# import, adopt!, MySQL (tests/import/dialects_my.roc)"
			"$CAPPED" 2G 300 python3 -I -u tests/relay_mysql.py "$out/import_my" my "$(import_dir my)"
			fi
			if relay_part race; then
			echo "# two migration runners at once, MySQL"
			scripts/race.sh mysql
			echo "# two migration runners that interleave sections, MySQL (03 R165)"
			scripts/race.sh mysql-interleave
			fi
			continue
		fi
		if [ "$lib" = mssql ]; then
			# 03 R135: a second session with DEADLOCK_PRIORITY HIGH makes a real deadlock (1205).
			if relay_part cli; then
			echo "# SQL Server, transactions and migrations"
			"$CAPPED" 4G 600 python3 -I tests/relay_mssql.py --contend tests/relay/mssql_contend.sql "$out/cli_ms" ms
			echo "# SQL Server, the key of an insert (returning_key)"
			"$CAPPED" 2G 120 python3 -I tests/relay_mssql.py "$out/keys_ms" ms
			fi
			if relay_part uniques; then
			echo "# unique keys, SQL Server"
			"$CAPPED" 2G 120 python3 -I tests/relay_mssql.py "$out/uniques" ms
			fi
			if relay_part nested; then
			echo "# SQL Server, nested lists (03 R250)"
			build_nested
			"$CAPPED" 4G 300 python3 -I tests/relay_mssql.py "$out/nested" ms
			fi
			if relay_part dialects; then
			build_one dialects_ms tests/e2e/dialects_ms.roc
			echo "# the common checks and SQL Server's own (tests/e2e/dialects_ms.roc)"
			run_dialects mssql "$CAPPED" 2G 300 python3 -I -u tests/relay_mssql.py "$out/dialects_ms" ms
			fi
			if relay_part rows; then
			build_one rows tests/e2e/rows.roc
			echo "# one row, raw rows, the reply check, SQL Server"
			"$CAPPED" 2G 300 python3 -I -u tests/relay_mssql.py "$out/rows" ms
			fi
			if relay_part import; then
			build_one import_ms tests/import/dialects_ms.roc
			echo "# import, adopt!, SQL Server (tests/import/dialects_ms.roc)"
			"$CAPPED" 2G 300 python3 -I -u tests/relay_mssql.py "$out/import_ms" ms "$(import_dir ms)"
			fi
			if relay_part race; then
			echo "# two concurrent MERGE upserts, SQL Server (and the mutant without HOLDLOCK)"
			"$CAPPED" 2G 400 python3 -I tests/mssql_merge_race.py
			"$CAPPED" 2G 400 python3 -I tests/mssql_merge_race.py --mutant
			echo "# two migration runners at once, SQL Server"
			scripts/race.sh mssql
			fi
			continue
		fi
		if e2e_part cli; then
		"$CAPPED" 4G 120 python3 -I tests/e2e.py "$out/cli_lite" "$lib"
		fi
		if e2e_part search; then
		"$CAPPED" 4G 120 python3 -I tests/e2e.py "$out/search" "$lib"
		fi
		if e2e_part dialects; then
		build_one dialects_lite tests/e2e/dialects_lite.roc
		echo "# the common checks and SQLite's own (tests/e2e/dialects_lite.roc), $lib"
		run_dialects sqlite "$CAPPED" 2G 60 python3 -I -u tests/e2e.py "$out/dialects_lite" "$lib"
		fi
	done
fi
