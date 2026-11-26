#!/usr/bin/env bash
# The smoke test of one engine relay of Phase 12.0 (tests/relay_smoke.py,
# 19 §5.1, 20-phase12-findings.md).
# Usage: scripts/relay_smoke.sh mysql | mssql | duckdb | duckdb-lib
#
# MySQL and SQL Server: if the engine container (scripts/mysql_local.sh,
# scripts/mssql_local.sh) is not running, this script starts it and removes it
# at the end. DuckDB needs no server: the relay runs the pinned CLI.
# The relay runs capped (scripts/capped.sh: 2 GB, 300 s).
set -euo pipefail
. "$(dirname "$0")/env.sh"
cd "$REPO"
engine="${1:-}"
case "$engine" in
mysql) local_sh=scripts/mysql_local.sh name="${MYSQL_CONTAINER:-reify-mysql-local}" ;;
mssql) local_sh=scripts/mssql_local.sh name="${MSSQL_CONTAINER:-reify-mssql-local}" ;;
duckdb | duckdb-lib) local_sh="" name="" ;;
*)
	echo "usage: $0 mysql | mssql | duckdb | duckdb-lib" >&2
	exit 2
	;;
esac
if [ -n "$local_sh" ] && ! docker ps --format '{{.Names}}' | grep -qx "$name"; then
	"$local_sh" start
	trap '"$local_sh" stop' EXIT
fi
"$CAPPED" 2G 300 python3 -I tests/relay_smoke.py "$engine"
