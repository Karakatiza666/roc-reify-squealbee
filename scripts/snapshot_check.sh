#!/usr/bin/env bash
# The snapshot check (03 Q4, Q8; 05 §3.12, §9.2): CI fails when a schema has a
# change that no migration file has.
#
# Each dialect's migrations live in their own folder with their own committed
# snapshot (db/postgres/, db/sqlite/). The check is an `expect` in the app's
# migration tool, next to them, `expect Sql.check(snapshot, schema).is_ok()`,
# one per dialect; this script runs `roc test` on every such app: each `*.roc`
# file at the top of examples/, of each app folder under examples/, and of
# tests/snapshot/ that contains `Sql.check(`. An application copies the
# migrate.roc of an example app (examples/shop/, PostgreSQL; examples/tasks/,
# SQLite) and runs the same `roc test` in its CI.
#
# Then it proves that the check has teeth: a copy of tests/snapshot/migrate.roc
# (the tool for two dialects), whose schema (tests/snapshot/Blog.roc) gains a
# column that no file has, must fail `roc test`, and its `check` command must
# exit 1 and name the statement.
#
# Usage: ROC=/path/to/roc scripts/snapshot_check.sh
set -euo pipefail
. "$(dirname "$0")/env.sh"
apps=()
for dir in "$REPO/examples" "$REPO"/examples/*/ "$REPO/tests/snapshot"; do
	[ -d "$dir" ] || continue
	while IFS= read -r -d '' f; do
		grep -q 'Sql\.check(' "$f" && grep -q '^app ' "$f" && apps+=("$f")
	done < <(find "$dir" -maxdepth 1 -name '*.roc' -print0 | sort -z)
done
if [ "${#apps[@]}" = 0 ]; then
	echo "snapshot check: no app has Sql.check" >&2
	exit 1
fi
for f in "${apps[@]}"; do
	echo "snapshot check: $f"
	roc_capped test "$f"
done

# The teeth: a schema change with no file fails the check.
teeth="$REPO/.tmp/snapshot-teeth"
rm -rf "$teeth"
mkdir -p "$teeth/tests/snapshot"
ln -s "$REPO/src" "$teeth/src"
ln -s "$REPO/adapters" "$teeth/adapters"
ln -s "$REPO/postgres-wire" "$teeth/postgres-wire"
cp -r "$REPO/tests/snapshot/db" "$teeth/tests/snapshot/db"
cp "$REPO/tests/snapshot/migrate.roc" "$teeth/tests/snapshot/migrate.roc"
sed 's/^Tag : { post : I64, label : Str }$/Tag : { post : I64, label : Str, note ?: Str }/' "$REPO/tests/snapshot/Blog.roc" >"$teeth/tests/snapshot/Blog.roc"
if cmp -s "$REPO/tests/snapshot/Blog.roc" "$teeth/tests/snapshot/Blog.roc"; then
	echo "snapshot check: the teeth test could not change the schema (tests/snapshot/Blog.roc changed?)" >&2
	exit 1
fi
if roc_capped test "$teeth/tests/snapshot/migrate.roc" >"$teeth/test.log" 2>&1; then
	cat "$teeth/test.log"
	echo "snapshot check: FAIL: a schema change with no file passed the check" >&2
	exit 1
fi
grep -q 'Sql.check(pg_snapshot' "$teeth/test.log" && grep -q 'Sql.check(lite_snapshot' "$teeth/test.log" || {
	cat "$teeth/test.log"
	echo "snapshot check: FAIL: roc test failed, but not on both snapshot checks" >&2
	exit 1
}
(cd "$teeth" && roc_capped tests/snapshot/migrate.roc -- check >"$teeth/check.log" 2>&1) && {
	cat "$teeth/check.log"
	echo "snapshot check: FAIL: the check command passed a schema change with no file" >&2
	exit 1
}
grep -q 'ALTER TABLE "tags" ADD COLUMN "note" TEXT' "$teeth/check.log" || {
	cat "$teeth/check.log"
	echo "snapshot check: FAIL: the check command does not name the missing statement" >&2
	exit 1
}
echo "snapshot check: a schema change with no file fails (roc test and the check command)"
rm -rf "$teeth"
