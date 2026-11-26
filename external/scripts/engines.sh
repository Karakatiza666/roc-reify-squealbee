#!/usr/bin/env bash
# The engine cases of the external plugins and the toy dialect
# (tests/expected/plugins.jsonl) on one engine, through the package's write
# runner. Usage:
#   external/scripts/engines.sh sqlite LIBRARY   LIBRARY: a libsqlite3, or `system`
#   external/scripts/engines.sh postgres         runs `$PSQL` (default `psql`)
#   external/scripts/engines.sh pgvector         the same, on a server with the extension
#                                                `vector` (target `postgres+pgvector`, 03 R69)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SQL_PACKAGE="${SQL_PACKAGE:-$(cd "$HERE/.." && pwd)}"
exec python3 -I "$SQL_PACKAGE/tests/writes.py" "$HERE/tests/expected/plugins.jsonl" "$@"
