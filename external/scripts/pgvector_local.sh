#!/usr/bin/env bash
# The pgvector engine cases (03 R69, target `postgres+pgvector`) on a local
# container of the image pgvector/pgvector:pg15, which must already be pulled
# (this script pulls nothing). The container has no published port, 2 GB of
# memory and a time limit; it is stopped and removed at the end.
# Usage: external/scripts/pgvector_local.sh
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
image=pgvector/pgvector:pg15
name="sqlb-pgvector-$$"
if ! docker image inspect "$image" >/dev/null 2>&1; then
	echo "pgvector_local.sh: the image $image is not on this machine" >&2
	exit 1
fi
trap 'docker stop "$name" >/dev/null 2>&1 || true' EXIT
docker run --rm -d --name "$name" --memory 2g --memory-swap 2g -e POSTGRES_HOST_AUTH_METHOD=trust "$image" \
	postgres -c fsync=off >/dev/null
# Ready when the image's first start is over and the server answers: at most 30 s.
for _ in $(seq 150); do
	if docker logs "$name" 2>&1 | grep -q "init process complete" &&
		docker exec "$name" psql -U postgres -tAc "SELECT 1" >/dev/null 2>&1; then
		break
	fi
	sleep 0.2
done
PSQL="docker exec -i $name psql -U postgres" timeout 300 "$HERE/scripts/engines.sh" pgvector
