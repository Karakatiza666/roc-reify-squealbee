#!/usr/bin/env bash
# The revert check of the polarity tests (05 §5.4): a copy of the package whose
# dialects render every null-safe comparison as `=` (and its negation as `<>`),
# as the g6 probe's mutant did. The polarity cases must fail on it; if they all
# pass, they cannot tell the forms apart and the suite is too weak.
#
# Usage: ROC=/path/to/roc tests/polarity_mutant.sh [postgres] [duckdb] [mysql] [mssql] [sqlite LIBRARY]...
#   (default: sqlite system; `postgres` uses $PSQL, as tests/differential.py does;
#   `duckdb` uses LIBDUCKDB;
#   `mysql` the container of scripts/mysql_local.sh, `mssql` that of scripts/mssql_local.sh)
# The mutant lives in .tmp/mutant/ only; the source tree is not changed.
# Exit 0 when the mutant is caught on every engine given, 1 when it survives.
set -euo pipefail
. "$(dirname "$0")/../scripts/env.sh"
cd "$REPO"
work="$REPO/.tmp/mutant"
rm -rf "$work"
mkdir -p "$work/tests"
cp -r src "$work/src"
cp -r tests/differential "$work/tests/differential"
sed -i 's/null_safe_eq: { same: "IS NOT DISTINCT FROM", not_same: "IS DISTINCT FROM" }/null_safe_eq: { same: "=", not_same: "<>" }/' "$work/src/Postgres.roc"
sed -i 's/null_safe_eq: { same: "IS", not_same: "IS NOT" }/null_safe_eq: { same: "=", not_same: "<>" }/' "$work/src/Sqlite.roc"
sed -i 's/null_safe_eq: { same: "IS NOT DISTINCT FROM", not_same: "IS DISTINCT FROM" }/null_safe_eq: { same: "=", not_same: "<>" }/' "$work/src/Duckdb.roc"
sed -i 's/null_safe_eq: { same: "<=>", not_same: "<=>" }/null_safe_eq: { same: "=", not_same: "<>" }/' "$work/src/Mysql.roc"
sed -i 's/null_safe_eq: { same: "IS NOT DISTINCT FROM", not_same: "IS DISTINCT FROM" }/null_safe_eq: { same: "=", not_same: "<>" }/' "$work/src/Mssql.roc"
# The mutation must have applied to every dialect.
grep -q 'same: "=", not_same: "<>"' "$work/src/Postgres.roc"
grep -q 'same: "=", not_same: "<>"' "$work/src/Sqlite.roc"
grep -q 'same: "=", not_same: "<>"' "$work/src/Duckdb.roc"
grep -q 'same: "=", not_same: "<>"' "$work/src/Mysql.roc"
grep -q 'same: "=", not_same: "<>"' "$work/src/Mssql.roc"
roc_capped "$work/tests/differential/main.roc" >"$work/cases.jsonl"
[ "$#" -eq 0 ] && set -- sqlite system
caught=1
while [ "$#" -gt 0 ]; do
	engine=("$1")
	shift
	if [ "${engine[0]}" = sqlite ]; then
		engine+=("$1")
		shift
	fi
	echo "=== mutant on ${engine[*]}"
	if python3 -I tests/differential.py "$work/cases.jsonl" "${engine[@]}" --rule=polarity >"$work/out.txt"; then
		echo "the mutant SURVIVED on ${engine[*]}: the polarity cases did not notice"
		caught=0
	fi
	grep -c '^FAIL' "$work/out.txt" | sed 's/^/polarity cases failing on the mutant: /'
	tail -1 "$work/out.txt"
done
[ "$caught" = 1 ] && echo "mutant caught" || exit 1
