#!/usr/bin/env bash
# PgBouncer in transaction pooling mode in front of the local PostgreSQL
# server of scripts/pg15_local.sh, for the driver's PgBouncer checks
# (adapters/postgres/tests/driver.roc with PG_BOUNCER_PORT). It runs the
# docker image edoburu/pgbouncer as the container PG_BOUNCER_NAME (default reify-pgbouncer-<PG_PORT>),
# on the host's network, listening on 127.0.0.1:$PG_BOUNCER_PORT (default
# PG_PORT + 1000). Its config is under .tmp/pgbouncer/. `auth_type = trust`:
# the server's own login rule (trust for postgres on 127.0.0.1) applies.
# PG_BOUNCER_PREPARED: its max_prepared_statements (default 200, PgBouncer's
# own default since 1.22; 0 turns named statements off).
# A pool of three server connections, handed out in turn (server_round_robin:
# a released one goes last), so that the driver's pool check can tell a
# one-write retry after 26000 from a retry in two writes (03 R375).
# Usage: scripts/pg_bouncer.sh start | stop
set -euo pipefail
. "$(dirname "$0")/env.sh"
PG_PORT="${PG_PORT:-55441}"
PG_BOUNCER_PORT="${PG_BOUNCER_PORT:-$((PG_PORT + 1000))}"
name="${PG_BOUNCER_NAME:-reify-pgbouncer-$PG_PORT}"
dir="$REPO/.tmp/pgbouncer"

case "${1:-}" in
start)
	mkdir -p "$dir"
	cat >"$dir/pgbouncer.ini" <<EOF
[databases]
* = host=127.0.0.1 port=$PG_PORT
[pgbouncer]
listen_addr = 127.0.0.1
listen_port = $PG_BOUNCER_PORT
unix_socket_dir =
auth_type = trust
auth_file = /etc/pgbouncer/userlist.txt
pool_mode = transaction
default_pool_size = 3
server_round_robin = 1
track_extra_parameters = search_path
max_prepared_statements = ${PG_BOUNCER_PREPARED:-200}
EOF
	echo '"postgres" ""' >"$dir/userlist.txt"
	docker rm -f "$name" >/dev/null 2>&1 || true
	docker run -d --name "$name" --network host --memory 256m \
		-v "$dir/pgbouncer.ini:/etc/pgbouncer/pgbouncer.ini:ro" -v "$dir/userlist.txt:/etc/pgbouncer/userlist.txt:ro" \
		--entrypoint /usr/bin/pgbouncer edoburu/pgbouncer /etc/pgbouncer/pgbouncer.ini >/dev/null
	for _ in $(seq 50); do
		(exec 3<>"/dev/tcp/127.0.0.1/$PG_BOUNCER_PORT") 2>/dev/null && exit 0
		sleep 0.2
	done
	docker logs "$name" >&2
	exit 1
	;;
stop)
	docker rm -f "$name" >/dev/null 2>&1 || true
	;;
*)
	echo "usage: $0 start | stop" >&2
	exit 2
	;;
esac
