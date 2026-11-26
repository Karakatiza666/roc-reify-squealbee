#!/usr/bin/env bash
# A private MySQL 8.4 server for local runs (19 §5, 03 R109): the container
# reify-mysql-local from the local image mysql:8.4, with a 1 GB memory limit,
# published only on 127.0.0.1 at a free port. The root password is random,
# made at start into .tmp/mysql-local/ (never committed), and goes to the
# container through an env file, never on a command line. tests/relay/ is
# mounted read only at /relay (the side of tests/relay_mysql.py in the shell).
#
# Usage: scripts/mysql_local.sh start | stop | status | sql [mysql args...]
#   start   start the container and wait (at most 180 s) until it takes queries
#   stop    stop and remove the container and its volume
#   sql     run the mysql client in the container (stdin passes through)
# Files: .tmp/mysql-local/{password,env,port}
set -euo pipefail
. "$(dirname "$0")/env.sh"
name="${MYSQL_CONTAINER:-reify-mysql-local}"
state="$REPO/.tmp/mysql-local"

free_port() {
	python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])'
}

client() {
	MYSQL_PWD="$(cat "$state/password")" timeout 60 docker exec -i -e MYSQL_PWD "$name" mysql -uroot -h127.0.0.1 --default-character-set=utf8mb4 reify "$@"
}

case "${1:-}" in
start)
	if docker ps -a --format '{{.Names}}' | grep -qx "$name"; then
		echo "mysql_local.sh: $name exists; run stop first" >&2
		exit 1
	fi
	mkdir -p "$state"
	chmod 700 "$state"
	python3 -I -c 'import secrets; print(secrets.token_urlsafe(24))' >"$state/password"
	chmod 600 "$state/password"
	{
		echo "MYSQL_ROOT_PASSWORD=$(cat "$state/password")"
		echo "MYSQL_DATABASE=reify"
	} >"$state/env"
	chmod 600 "$state/env"
	free_port >"$state/port"
	docker run -d --name "$name" --memory=1g --memory-swap=1g \
		-p "127.0.0.1:$(cat "$state/port"):3306" --env-file "$state/env" \
		-v "$REPO/tests/relay:/relay:ro" \
		mysql:8.4 --innodb-buffer-pool-size=64M --performance-schema=OFF \
		--character-set-server=utf8mb4 --collation-server=utf8mb4_0900_bin >/dev/null
	for _ in $(seq 180); do
		if client -e 'SELECT 1' >/dev/null 2>&1; then
			echo "mysql_local.sh: $name ready on 127.0.0.1:$(cat "$state/port")"
			exit 0
		fi
		if ! docker ps --format '{{.Names}}' | grep -qx "$name"; then
			break
		fi
		sleep 1
	done
	docker logs "$name" 2>&1 | tail -20 >&2
	echo "mysql_local.sh: $name did not become ready" >&2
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
	echo "usage: $0 start | stop | status | sql [mysql args...]" >&2
	exit 2
	;;
esac
