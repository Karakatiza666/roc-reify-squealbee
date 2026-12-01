#!/usr/bin/env bash
# The PostgreSQL driver of the package on a PostgreSQL server (05 §15 Phase 10):
# the driver's own checks (adapters/postgres/tests/driver.roc: authentication,
# values, errors, the busy guard, through PgCli and PgSession) and the
# package's differential suite through the driver (tests/differential.py,
# engine `pgwire`, over tests/expected/differential.jsonl).
# Usage: ROC=/path/to/roc scripts/pg_driver.sh
#   PGHOST, PGPORT, PGUSER, PGPASSWORD: the server; PG_AUTH=0 skips the
#   authentication checks (they need the pg_hba.conf lines of
#   scripts/pg15_local.sh auth). PG_BOUNCER_PORT: also the checks through
#   PgBouncer in transaction mode on that port (scripts/pg_bouncer.sh start).
# Each build and run is capped (scripts/capped.sh).
set -euo pipefail
. "$(dirname "$0")/env.sh"
out="$REPO/.tmp/pgdriver"
mkdir -p "$out"
cd "$REPO/adapters/postgres"
for app in driver differential; do
	roc_capped build "tests/$app.roc" --output="$out/$app" >"$out/$app.build.log" 2>&1 || {
		cat "$out/$app.build.log"
		exit 1
	}
done
PGDRIVER_LOG="$out/writes.log" "$CAPPED" 4G 300 "$out/driver"
cd "$REPO"
"$CAPPED" 4G 600 python3 -I tests/differential.py tests/expected/differential.jsonl pgwire "$out/differential"
