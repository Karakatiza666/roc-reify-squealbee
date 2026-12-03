#!/usr/bin/env bash
# A private PostgreSQL 15 server for local runs, as the design work ran it:
# the binaries of the postgres:15-alpine image, unpacked under .tmp/ and run
# with bubblewrap in a memory-capped systemd scope. Its data directory, socket
# and temporary files are under .tmp/pg15-local/, and it listens only on a
# Unix socket and on 127.0.0.1:$PG_PORT (default 55441).
#
# Usage: scripts/pg15_local.sh start | stop | auth | psql [args...]
#   auth: ask the roles sqlb_scram, sqlb_md5 and sqlb_clear (the driver's
#   checks, Phase 10) and wire_scram, wire_md5 and wire_clear (the checks of
#   postgres-wire/) for scram-sha-256, md5 and password on 127.0.0.1, and reload
#   PG_ROOT: the unpacked image (default .tmp/pg15/root; made from the local
#   Docker image postgres:15-alpine when missing)
# In CI the server is the postgres:15 container instead (.github/workflows/tests.yaml).
set -euo pipefail
. "$(dirname "$0")/env.sh"
PG_ROOT="${PG_ROOT:-$REPO/.tmp/pg15/root}"
PG_PORT="${PG_PORT:-55441}"
state="$REPO/.tmp/pg15-local"
unit="sqlb-pg15-local-$PG_PORT"

in_root() {
	bwrap --ro-bind "$PG_ROOT" / --dev /dev --proc /proc --tmpfs /run \
		--bind "$state/tmp" /tmp --bind "$state/data" /pgdata --bind "$state/sock" /sock \
		--setenv PATH /usr/local/bin:/usr/bin:/bin --setenv LC_ALL C --setenv TMPDIR /tmp "$@"
}

unpack() {
	[ -x "$PG_ROOT/usr/local/bin/postgres" ] && return
	echo "pg15_local.sh: unpacking postgres:15-alpine into $PG_ROOT" >&2
	mkdir -p "$PG_ROOT"
	local id
	id="$(docker create postgres:15-alpine)"
	docker export "$id" | tar -x -C "$PG_ROOT"
	docker rm "$id" >/dev/null
}

case "${1:-}" in
start)
	unpack
	mkdir -p "$state/tmp" "$state/sock"
	if [ ! -f "$state/data/PG_VERSION" ]; then
		rm -rf "$state/data"
		mkdir -p "$state/data"
		"$CAPPED" 2G 120 bash -c "$(declare -f in_root); PG_ROOT='$PG_ROOT' state='$state' in_root initdb -D /pgdata -U postgres --auth=trust -E UTF8" >"$state/initdb.log" 2>&1
	fi
	# The server lives at most PG_TIMEOUT seconds (default 600, the machine's
	# limit for one job). Start it inside the capped job that uses it, and stop
	# it at the end of that job: it then counts against that job's slot, and the
	# slot is never held for longer than the job.
	systemd-run --user --scope --quiet --expand-environment=no --unit="$unit" -p MemoryMax=4G -p MemorySwapMax=0 \
		timeout "${PG_TIMEOUT:-600}" bash -c "$(declare -f in_root); PG_ROOT='$PG_ROOT' state='$state' in_root postgres -D /pgdata -p $PG_PORT -c listen_addresses=127.0.0.1 -c unix_socket_directories=/sock -c fsync=off -c shared_buffers=64MB" \
		>"$state/server.log" 2>&1 </dev/null &
	# The socket appears before recovery ends ("the database system is starting
	# up", 57P03): wait for a query to answer, not for the socket.
	for _ in $(seq 150); do
		if [ -S "$state/sock/.s.PGSQL.$PG_PORT" ] && "$0" psql -X -q -t -c "SELECT 1" >/dev/null 2>&1; then
			exit 0
		fi
		sleep 0.2
	done
	cat "$state/server.log" >&2
	exit 1
	;;
stop)
	systemctl --user stop "$unit.scope" 2>/dev/null || true
	;;
auth)
	hba="$state/data/pg_hba.conf"
	if ! grep -q wire_scram "$hba"; then
		{
			echo "host all sqlb_scram 127.0.0.1/32 scram-sha-256"
			echo "host all sqlb_md5 127.0.0.1/32 md5"
			echo "host all sqlb_clear 127.0.0.1/32 password"
			echo "host all wire_scram 127.0.0.1/32 scram-sha-256"
			echo "host all wire_md5 127.0.0.1/32 md5"
			echo "host all wire_clear 127.0.0.1/32 password"
			cat "$hba"
		} >"$hba.new"
		mv "$hba.new" "$hba"
	fi
	"$0" psql -X -q -c "SELECT pg_reload_conf()" >/dev/null
	;;
psql)
	shift
	"$CAPPED" 1G 120 bash -c "$(declare -f in_root); PG_ROOT='$PG_ROOT' state='$state' in_root psql -h /sock -p $PG_PORT -U postgres \"\$@\"" psql "$@"
	;;
*)
	echo "usage: $0 start | stop | auth | psql [args...]" >&2
	exit 2
	;;
esac
