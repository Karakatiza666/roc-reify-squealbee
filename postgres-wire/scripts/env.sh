# Sourced by the scripts: the package root, temporary and cache directories
# inside it (nothing in /tmp), and a capped run of the compiler.
# Values already set in the environment win, so a parent repository can share
# its caches. Usage: . "$(dirname "$0")/env.sh"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export TMPDIR="${TMPDIR:-$ROOT/.tmp/tmp}"
export ROC_CACHE_DIR="${ROC_CACHE_DIR:-$ROOT/.cache/roc}"
export XDG_CACHE_HOME="${XDG_CACHE_HOME:-$ROOT/.cache/xdg}"
export NO_COLOR=1
mkdir -p "$TMPDIR" "$ROC_CACHE_DIR" "$XDG_CACHE_HOME"
ROC="${ROC:-roc}"
# A relative path to roc is from the folder the script was started in.
case "$ROC" in */*) ROC="$(realpath "$ROC")" ;; esac
CAPPED="$ROOT/scripts/capped.sh"
# One capped run of the compiler: 16 GB, 10 minutes.
roc_capped() {
	"$CAPPED" 16G "${ROC_TIMEOUT:-600}" "$ROC" "$@"
}
