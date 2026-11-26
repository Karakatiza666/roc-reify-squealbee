#!/usr/bin/env bash
# The checks on a PostgreSQL server (tests/wire.roc): the extended and the
# simple protocol, server errors, the transaction status, a large result, and
# the login methods with the allow-list.
# Usage, from anywhere: ROC=/path/to/roc scripts/engines.sh
#   PGHOST, PGPORT, PGUSER, PGPASSWORD: the server; PG_AUTH=0 skips the
#   login-method checks (they need the pg_hba.conf lines of README.md).
set -euo pipefail
. "$(dirname "$0")/env.sh"
out="$ROOT/.tmp/engines"
mkdir -p "$out"
cd "$ROOT"
roc_capped build tests/wire.roc --output="$out/wire" >"$out/wire.build.log" 2>&1 || {
	cat "$out/wire.build.log"
	exit 1
}
"$CAPPED" 4G 300 "$out/wire"
