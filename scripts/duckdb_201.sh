#!/usr/bin/env bash
# The pinned DuckDB v2.0.1 (19 §5.1, 03 R138): the CLI (`duckdb`) and the
# shared library (`libduckdb.so`) in .tmp/duckdb/v2.0.1/, each checked against
# its sha256 in scripts/env.sh. A file that is there with the pinned hash is
# kept; a missing one is extracted from its release archive, which is
# downloaded only when it too is missing (CI). Usage: scripts/duckdb_201.sh
set -euo pipefail
. "$(dirname "$0")/env.sh"
base="https://github.com/duckdb/duckdb/releases/download/$DUCKDB_VERSION"
mkdir -p "$DUCKDB_DIR"
ok() { echo "$2  $1" | sha256sum -c --status 2>/dev/null; }
fetch() { # ARCHIVE SHA256 MEMBER MEMBER_SHA256
	local tar="$DUCKDB_DIR/$1"
	ok "$DUCKDB_DIR/$3" "$4" && return 0
	if ! ok "$tar" "$2"; then
		curl -sSfL --retry 3 -o "$tar.part" "$base/$1"
		mv "$tar.part" "$tar"
	fi
	ok "$tar" "$2" || { echo "duckdb_201.sh: $tar does not have the pinned sha256 $2" >&2; exit 1; }
	tar -xzf "$tar" -C "$DUCKDB_DIR" "$3"
	ok "$DUCKDB_DIR/$3" "$4" || { echo "duckdb_201.sh: $3 does not have the pinned sha256 $4" >&2; exit 1; }
}
fetch duckdb-cli-linux-amd64.tar.gz "$DUCKDB_CLI_TAR_SHA256" duckdb "$DUCKDB_CLI_SHA256"
fetch duckdb-shared-libs-linux-amd64.tar.gz "$DUCKDB_LIBS_TAR_SHA256" libduckdb.so "$LIBDUCKDB_SHA256"
echo "DuckDB $DUCKDB_VERSION: $DUCKDB_DIR"
