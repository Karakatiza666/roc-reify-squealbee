#!/usr/bin/env bash
# Two migration runners in two processes at once (03 R56, 05 §15 Phase 10):
# builds examples/e2e/race.roc, starts it twice at the same time on one
# database, and then checks that each section ran once and the history is
# complete (the app's `check` modes).
# Usage: ROC=/path/to/roc scripts/race.sh postgres | postgres-interleave | sqlite | mysql | mysql-interleave | mssql
#   postgres: the server of PGHOST and PGPORT (database sqlb_race, made again)
#   postgres-interleave: the same, with runners that wait after each release
#     of the lock, so that they interleave sections (each run 120 s at most)
#   sqlite:   a fresh database file under .tmp/race/ (basic-cli's SQLite)
#   mysql:    the container of scripts/mysql_local.sh through two relays
#     (tests/relay_mysql.py) on one database, reify_g0, made again first;
#     the runners' lock is GET_LOCK
#   mysql-interleave: as mysql, with runners that wait after each
#     RELEASE_LOCK when they wrote the newest section, so that they
#     interleave sections (03 R165)
#   mssql:    the container of scripts/mssql_local.sh through two relays
#     (tests/relay_mssql.py) on one database, reify_g0, made again first;
#     the runners' lock is sp_getapplock (03 R163)
# Each build and run is capped (scripts/capped.sh).
set -euo pipefail
. "$(dirname "$0")/env.sh"
cd "$REPO"
out="$REPO/.tmp/race"
mkdir -p "$out"
roc_capped build examples/e2e/race.roc --output="$out/race" >"$out/build.log" 2>&1 || {
	cat "$out/build.log"
	exit 1
}
case "${1:-}" in
postgres)
	"$CAPPED" 1G 60 "$out/race" pg-reset
	mode=(pg)
	check=(pg-check)
	;;
postgres-interleave)
	# Each runner waits after it gives the lock back, so the other takes the
	# next section (17 F-10.8): both runners write sections, each once.
	"$CAPPED" 1G 60 "$out/race" pg-reset
	mode=(pg-interleave)
	check=(pg-check-interleaved)
	;;
mysql | mysql-interleave | mssql)
	# The first relay makes reify_g0 again; the runners and the check keep it.
	run=""
	checked=check
	if [ "$1" = mysql-interleave ]; then
		run=-interleave
		checked=check-interleaved
	fi
	if [ "$1" != mssql ]; then
		relay=tests/relay_mysql.py
		app=my
		export RELAY_MYSQL_KEEP=1
	else
		relay=tests/relay_mssql.py
		app=ms
		export RELAY_MSSQL_KEEP=1
	fi
	RELAY_MYSQL_KEEP=0 RELAY_MSSQL_KEEP=0 "$CAPPED" 1G 60 python3 -I "$relay" "$out/race" "$app-check" >/dev/null 2>&1 || true
	mode=(python3 -I "$relay" "$out/race" "$app$run")
	check=(python3 -I "$relay" "$out/race" "$app-$checked")
	"$CAPPED" 1G 120 "${mode[@]}" >"$out/a.out" 2>&1 &
	a=$!
	"$CAPPED" 1G 120 "${mode[@]}" >"$out/b.out" 2>&1 &
	b=$!
	status=0
	wait "$a" || status=1
	wait "$b" || status=1
	echo "# runner A: $(grep -v '^#' "$out/a.out")"
	echo "# runner B: $(grep -v '^#' "$out/b.out")"
	[ "$status" = 0 ] || {
		echo "a runner failed"
		exit 1
	}
	"$CAPPED" 1G 60 "${check[@]}" 2>&1 | grep -v '^# MySQL\|^# SQL Server'
	exit "${PIPESTATUS[0]}"
	;;
sqlite)
	rm -f "$out/race.sqlite" "$out/race.sqlite-journal"
	mode=(lite "$out/race.sqlite")
	check=(lite-check "$out/race.sqlite")
	;;
*)
	echo "usage: $0 postgres | postgres-interleave | sqlite | mysql | mysql-interleave | mssql" >&2
	exit 2
	;;
esac
"$CAPPED" 1G 120 "$out/race" "${mode[@]}" >"$out/a.out" 2>&1 &
a=$!
"$CAPPED" 1G 120 "$out/race" "${mode[@]}" >"$out/b.out" 2>&1 &
b=$!
status=0
wait "$a" || status=1
wait "$b" || status=1
echo "# runner A: $(cat "$out/a.out")"
echo "# runner B: $(cat "$out/b.out")"
[ "$status" = 0 ] || {
	echo "a runner failed"
	exit 1
}
"$CAPPED" 1G 60 "$out/race" "${check[@]}"
