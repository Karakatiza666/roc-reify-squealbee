#!/usr/bin/env bash
# The example apps of examples/ against their engines (examples/README.md).
# Usage: ROC=/path/to/roc scripts/examples.sh sqlite | postgres
#
#   sqlite    examples/tasks/ (basic-cli, the SQLite it bundles): builds the
#             migration tool and the app, applies the migrations to a new
#             database file (`migrate.roc -- up`, twice: the second runs no
#             file), then runs the app's checks (`cli.roc -- check`), which
#             print one `ok` or `FAIL` line each and exit 1 on a FAIL.
#   postgres  examples/shop/ (basic-webserver) on the PostgreSQL server at
#             PGHOST:PGPORT (user PGUSER, password PGPASSWORD): makes the
#             database reify_shop anew with $PSQL (a psql command line, as for
#             tests/*.py), applies the migrations with the migration tool
#             (basic-cli, PgCli), starts the server (whose `init!` applies
#             them again: no file runs) on 127.0.0.1:HTTP_PORT (default
#             55445), and runs the checks of tests/shop_http.py over HTTP,
#             which print one `ok` or `FAIL` line each and exit 1 on a FAIL.
#             The server stops at the end, or at its time limit.
#
# The snapshot checks of both apps (the migrations make the Roc schema) are
# `roc test` of each migrate.roc (scripts/snapshot_check.sh); their files'
# DDL also runs on SQLite 3.37.2 and on the runner's SQLite
# (tests/schema.py --snapshot, scripts/ci_local.sh). Each build and run is
# capped (scripts/capped.sh); binaries and files stay under .tmp/examples/.
set -euo pipefail
. "$(dirname "$0")/env.sh"
cd "$REPO"
out="$REPO/.tmp/examples"
mkdir -p "$out"

build() {
	roc_capped build "$1" --output="$out/$2" >"$out/$2.build.log" 2>&1 || {
		cat "$out/$2.build.log"
		exit 1
	}
}

case "${1:-}" in
sqlite)
	build examples/tasks/migrate.roc tasks_migrate
	build examples/tasks/cli.roc tasks
	db="$out/tasks.sqlite"
	rm -f "$db"
	echo "# examples/tasks: migrations"
	"$CAPPED" 2G 60 "$out/tasks_migrate" up "$db"
	"$CAPPED" 2G 60 "$out/tasks_migrate" up "$db" | tee "$out/tasks_up2.txt"
	grep -q '^ran \[\], ' "$out/tasks_up2.txt" || {
		echo "examples.sh: the second up ran a file" >&2
		exit 1
	}
	echo "# examples/tasks: the app's checks"
	"$CAPPED" 2G 60 "$out/tasks" --db "$db" check
	;;
postgres)
	: "${PSQL:?PSQL: a psql command line for the server, as for tests/*.py}"
	export PGHOST="${PGHOST:-127.0.0.1}" PGPORT="${PGPORT:-5432}"
	build examples/shop/migrate.roc shop_migrate
	build examples/shop/server.roc shop
	$PSQL -q -c "DROP DATABASE IF EXISTS reify_shop" -c "CREATE DATABASE reify_shop" >/dev/null
	# After psql, which would log in to this database too.
	export PGDATABASE=reify_shop
	echo "# examples/shop: migrations"
	"$CAPPED" 2G 60 "$out/shop_migrate" up
	echo "# examples/shop: the server's checks over HTTP"
	http_port="${HTTP_PORT:-55445}"
	HTTP_PORT="$http_port" "$CAPPED" 2G 180 "$out/shop" >"$out/shop.log" 2>&1 &
	server=$!
	status=0
	"$CAPPED" 1G 120 python3 -I tests/shop_http.py "$http_port" || status=$?
	kill "$server" 2>/dev/null || true
	wait "$server" 2>/dev/null || true
	grep -q '^migrations: ran \[\]; ' "$out/shop.log" || {
		echo "examples.sh: the server's init! ran a file that migrate.roc -- up had applied" >&2
		status=1
	}
	# The 500 of tests/shop_http.py: its body is generic, the error is in the log.
	grep -q '^internal error: ' "$out/shop.log" || {
		echo "examples.sh: the server's log has no 'internal error: ' line for the 500" >&2
		status=1
	}
	if [ "$status" != 0 ]; then
		cat "$out/shop.log"
		exit "$status"
	fi
	;;
*)
	echo "usage: $0 sqlite | postgres" >&2
	exit 2
	;;
esac
