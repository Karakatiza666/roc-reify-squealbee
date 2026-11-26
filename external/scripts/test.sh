#!/usr/bin/env bash
# The checks of the external plugins and the toy dialect, as their own
# repository would run them in CI (05 §15 Phase 9). Usage, from anywhere:
#   ROC=/path/to/roc external/scripts/test.sh
#
# The package is a checkout next to this directory (SQL_PACKAGE, by default
# the parent directory). Its scripts give the capped runs (16 GB, a time
# limit), the repository-local temporary and cache directories, the
# must-not-compile harness and the engine runner.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SQL_PACKAGE="${SQL_PACKAGE:-$(cd "$HERE/.." && pwd)}"
. "$SQL_PACKAGE/scripts/env.sh"
cd "$HERE"

find src tests -name '*.roc' -print0 | xargs -0 "$ROC" fmt --check
roc_capped check src/main.roc
# The engine cases: their SQL and bound values against the golden file, which
# scripts/engines.sh runs on PostgreSQL 15 and SQLite.
roc_capped check tests/main.roc
roc_capped tests/main.roc >"$TMPDIR/external_plugins.jsonl"
diff "$TMPDIR/external_plugins.jsonl" tests/expected/plugins.jsonl
# The run-time hooks through a scripted driver: on_connect, extras, transform_row.
roc_capped check tests/runner.roc
roc_capped tests/runner.roc >"$TMPDIR/external_runner.txt"
diff "$TMPDIR/external_runner.txt" tests/expected/runner.txt
# Conflicts and refusals, with their controls.
for f in tests/must-compile/*.roc; do
	(cd tests/must-compile && roc_capped test "$(basename "$f")")
done
python3 -I "$SQL_PACKAGE/tests/must_not_compile.py" "$ROC" --root="$HERE"
echo "external tests passed"
