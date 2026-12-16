# Sourced by the scripts: repository-local temporary and cache directories,
# so that nothing is written to /tmp or to the home cache.
# Usage: . "$(dirname "$0")/env.sh"   (from a script in scripts/)
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export TMPDIR="$REPO/.tmp/tmp"
export ROC_CACHE_DIR="${ROC_CACHE_DIR:-$REPO/.cache/roc}"
export XDG_CACHE_HOME="$REPO/.cache/xdg"
export NO_COLOR=1
mkdir -p "$TMPDIR" "$ROC_CACHE_DIR" "$XDG_CACHE_HOME"
ROC="${ROC:-roc}"
# A relative path to roc is from the folder the script was started in.
case "$ROC" in */*) ROC="$(realpath "$ROC")" ;; esac
# The compiler runs through scripts/roc_warn_ok.sh, which turns the exit code 2
# of a run with warnings only in downloaded packages into 0 (see that script).
if [ -z "${ROC_COMPILER:-}" ]; then
	ROC_COMPILER="$ROC"
	export ROC_COMPILER
	ROC="$REPO/scripts/roc_warn_ok.sh"
fi
CAPPED="$REPO/scripts/capped.sh"
# One capped run of the compiler: 16 GB, 10 minutes.
roc_capped() {
	"$CAPPED" 16G "${ROC_TIMEOUT:-600}" "$ROC" "$@"
}
# The DuckDB pin (19 §5.1, 03 R138, 20 §1): the v2.0.1 release files and what
# they hold. scripts/duckdb_201.sh fetches them into .tmp/duckdb/v2.0.1/ when
# they are missing (CI) and checks each against these hashes.
DUCKDB_VERSION=v2.0.1
DUCKDB_DIR="$REPO/.tmp/duckdb/$DUCKDB_VERSION"
DUCKDB_CLI_TAR_SHA256=b676268be4d39e4e41a904442c9796c9914e645cc085c7505f048f2c992b5eca
DUCKDB_CLI_SHA256=47d96c334a04beb3b6b9d6571eb49b97af9f6ab2d4f96d4d8eb9a3f406962117
DUCKDB_LIBS_TAR_SHA256=e25502612fed533a243b61f23a2a574daad030e7e88906222a5f0ab30d06769e
export LIBDUCKDB_SHA256=8c21ed8e6016bda56658332f00cc3c36c9fe37950a18ce5fd25d963d848e2b8b
export DUCKDB="${DUCKDB:-$DUCKDB_DIR/duckdb}"
export LIBDUCKDB="${LIBDUCKDB:-$DUCKDB_DIR/libduckdb.so}"
