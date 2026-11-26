#!/usr/bin/env bash
# Builds the SQLite 3.37.2 library, the floor of 03 U1, as OUTDIR/libsqlite3.so.0.
# Usage: [CC="zig cc"] scripts/sqlite_3372.sh [OUTDIR]   (default .tmp/sqlite-3.37.2)
#
# The design work (02, 05) tested against Ubuntu 22.04's build of 3.37.2, the
# libsqlite3.so.0 of the core22 snap. This script gives CI and every machine
# the same version from source: the official amalgamation from sqlite.org,
# checked against a pinned SHA-256 (recorded when it was first downloaded,
# 2026-11-19), compiled with the options of that Ubuntu build that change
# what SQL does (`PRAGMA compile_options` of the snap library), so that
# FTS5 and the math functions match. Ubuntu's ENABLE_UPDATE_DELETE_LIMIT is
# left out: it needs the full source tree, not the amalgamation.
#
# Two of Ubuntu's options are left out on purpose (03 P1): the floor is a
# plain 3.37 build, so this library has no JSON1 (`json_each` is the optional
# capability `json1`) and the default limit of 32,766 parameters
# (`Sqlite.spec.adapter.max_params`), not Ubuntu's 250,000.
#
# The download is cached in .cache/sqlite/. The compile runs capped.
set -euo pipefail
. "$(dirname "$0")/env.sh"
out="${1:-$REPO/.tmp/sqlite-3.37.2}"
url="https://www.sqlite.org/2022/sqlite-amalgamation-3370200.zip"
sha256="cb25df0fb90b77be6660f6ace641bbea88f3d0441110d394ce418f35f7561bb0"
cache="$REPO/.cache/sqlite"
zip="$cache/sqlite-amalgamation-3370200.zip"
mkdir -p "$cache" "$out"
if [ ! -f "$zip" ] || ! echo "$sha256  $zip" | sha256sum -c --status; then
	curl -sSfL --retry 3 -o "$zip.part" "$url"
	mv "$zip.part" "$zip"
fi
if ! echo "$sha256  $zip" | sha256sum -c --status; then
	echo "sqlite_3372.sh: $zip does not have the pinned SHA-256 $sha256" >&2
	exit 1
fi
src="$out/src"
rm -rf "$src"
mkdir -p "$src"
unzip -q -o -j "$zip" -d "$src"
CC="${CC:-cc}"
# shellcheck disable=SC2086 # CC may be a command with arguments, such as "zig cc".
"$CAPPED" 4G 600 $CC -O2 -fPIC -shared -o "$out/libsqlite3.so.0" "$src/sqlite3.c" \
	-Wl,-soname,libsqlite3.so.0 -lpthread -lm -ldl \
	-DSQLITE_THREADSAFE=1 -DSQLITE_USE_URI=1 -DSQLITE_SECURE_DELETE -DSQLITE_SOUNDEX \
	-DSQLITE_ENABLE_COLUMN_METADATA -DSQLITE_ENABLE_DBSTAT_VTAB -DSQLITE_ENABLE_FTS3 \
	-DSQLITE_ENABLE_FTS3_PARENTHESIS -DSQLITE_ENABLE_FTS3_TOKENIZER -DSQLITE_ENABLE_FTS4 \
	-DSQLITE_ENABLE_FTS5 -DSQLITE_ENABLE_LOAD_EXTENSION \
	-DSQLITE_ENABLE_MATH_FUNCTIONS -DSQLITE_ENABLE_PREUPDATE_HOOK -DSQLITE_ENABLE_RTREE \
	-DSQLITE_ENABLE_SESSION -DSQLITE_ENABLE_STMTVTAB -DSQLITE_ENABLE_UNLOCK_NOTIFY \
	-DSQLITE_LIKE_DOESNT_MATCH_BLOBS -DSQLITE_MAX_SCHEMA_RETRY=25 \
	-DSQLITE_DEFAULT_RECURSIVE_TRIGGERS=1 -DSQLITE_OMIT_LOOKASIDE=1 -DSQLITE_TEMP_STORE=1 \
	-DSQLITE_DEFAULT_FILE_FORMAT=4 -DSQLITE_MAX_EXPR_DEPTH=1000 -DSQLITE_DEFAULT_PAGE_SIZE=4096 \
	-DSQLITE_DEFAULT_SECTOR_SIZE=4096 -DSQLITE_DEFAULT_AUTOVACUUM=1 -DSQLITE_MALLOC_SOFT_LIMIT=1024 \
	-DSQLITE_DEFAULT_JOURNAL_SIZE_LIMIT=-1
rm -rf "$src"
echo "$out/libsqlite3.so.0"
