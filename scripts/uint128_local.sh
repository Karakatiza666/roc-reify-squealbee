#!/usr/bin/env bash
# The engine case of `Postgres.uint128` (27 R544, tests/e2e/uint128.roc) on a
# local container of the image that UINT128_IMAGE names: a PostgreSQL 15 image
# with the extension pg-uint128 installed (`CREATE EXTENSION uint128` must
# work in it), such as the one scripts/uint128.Dockerfile builds. The image must already be on this machine (this script pulls
# nothing). Without UINT128_IMAGE the case is skipped, exit 0. The
# container publishes one port on 127.0.0.1, has 1 GB of memory and a time
# limit, and is stopped at the end.
# Usage: UINT128_IMAGE=name:tag scripts/uint128_local.sh
set -euo pipefail
. "$(dirname "$0")/env.sh"
cd "$REPO"
if [ -z "${UINT128_IMAGE:-}" ]; then
	echo "uint128_local.sh: skipped (UINT128_IMAGE names no image with the extension pg-uint128)"
	exit 0
fi
if ! docker image inspect "$UINT128_IMAGE" >/dev/null 2>&1; then
	echo "uint128_local.sh: the image $UINT128_IMAGE is not on this machine" >&2
	exit 1
fi
out="$REPO/.tmp/e2e"
mkdir -p "$out"
roc_capped build tests/e2e/uint128.roc --output="$out/uint128"
name="sqlb-uint128-$$"
port="$(python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
trap 'docker stop "$name" >/dev/null 2>&1 || true' EXIT
docker run --rm -d --name "$name" --memory 1g --memory-swap 1g -p "127.0.0.1:$port:5432" \
	-e POSTGRES_HOST_AUTH_METHOD=trust "$UINT128_IMAGE" postgres -c fsync=off >/dev/null
# Ready when the image's first start is over and the server answers: at most 60 s.
for _ in $(seq 300); do
	if docker logs "$name" 2>&1 | grep -q "init process complete" &&
		docker exec "$name" psql -U postgres -tAc "SELECT 1" >/dev/null 2>&1; then
		break
	fi
	sleep 0.2
done
PGHOST=127.0.0.1 PGPORT="$port" PGUSER=postgres "$CAPPED" 2G 120 "$out/uint128"
