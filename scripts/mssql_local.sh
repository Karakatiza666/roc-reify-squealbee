#!/usr/bin/env bash
# A private SQL Server 2022 (Developer edition, local tests only) for local runs
# (19 §5, 03 R109): the container reify-mssql-local from the local image
# mcr.microsoft.com/mssql/server:2022-latest, with a 2 GB memory limit,
# published only on 127.0.0.1 at a free port. The sa password is random, made
# at start into .tmp/mssql-local/ (never committed), and goes to the container
# and to sqlcmd through the environment, never on a command line.
#
# Usage: scripts/mssql_local.sh start | stop | status | sql [sqlcmd args...]
#   start   start the container and wait (at most 240 s) until it takes queries
#   stop    stop and remove the container and its volume
#   sql     run sqlcmd in the container (stdin passes through)
# Files: .tmp/mssql-local/{password,env,port}
set -euo pipefail
. "$(dirname "$0")/env.sh"
name="${MSSQL_CONTAINER:-reify-mssql-local}"
state="$REPO/.tmp/mssql-local"

free_port() {
	python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])'
}

client() {
	SQLCMDPASSWORD="$(cat "$state/password")" timeout 60 docker exec -i -e SQLCMDPASSWORD "$name" \
		/opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -C -I -b "$@"
}

case "${1:-}" in
start)
	if docker ps -a --format '{{.Names}}' | grep -qx "$name"; then
		echo "mssql_local.sh: $name exists; run stop first" >&2
		exit 1
	fi
	mkdir -p "$state"
	chmod 700 "$state"
	# The sa password must have upper and lower case letters, digits and a symbol.
	python3 -I -c 'import secrets; print(secrets.token_hex(16) + "Aa9.")' >"$state/password"
	chmod 600 "$state/password"
	{
		echo "ACCEPT_EULA=Y"
		echo "MSSQL_PID=Developer"
		echo "MSSQL_MEMORY_LIMIT_MB=1536"
		echo "MSSQL_SA_PASSWORD=$(cat "$state/password")"
	} >"$state/env"
	chmod 600 "$state/env"
	free_port >"$state/port"
	docker run -d --name "$name" --memory=2g --memory-swap=2g \
		-p "127.0.0.1:$(cat "$state/port"):1433" --env-file "$state/env" \
		mcr.microsoft.com/mssql/server:2022-latest >/dev/null
	for _ in $(seq 240); do
		if client -Q 'SELECT 1' >/dev/null 2>&1; then
			echo "mssql_local.sh: $name ready on 127.0.0.1:$(cat "$state/port")"
			exit 0
		fi
		if ! docker ps --format '{{.Names}}' | grep -qx "$name"; then
			break
		fi
		sleep 1
	done
	docker logs "$name" 2>&1 | tail -20 >&2
	echo "mssql_local.sh: $name did not become ready" >&2
	exit 1
	;;
stop)
	docker rm -f -v "$name" >/dev/null 2>&1 || true
	;;
status)
	docker ps -a --filter "name=^$name\$" --format '{{.Names}} {{.Status}} {{.Ports}}'
	;;
sql)
	shift
	client "$@"
	;;
*)
	echo "usage: $0 start | stop | status | sql [sqlcmd args...]" >&2
	exit 2
	;;
esac
