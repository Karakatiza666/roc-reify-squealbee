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
# Then the migration tool of the adapters (MigrateCli, 03 R275), on a copy of
# examples/tasks/: a schema change fails `check`; `plan notes` writes
# 0003_notes.sql, the snapshot and Migrations.roc (formatted, and the app's
# `roc test` passes); `up` applies three files; `squash all` writes one file
# that replaces them, and removes them; `up` on the old database runs nothing,
# on a new one the squashed file; a file that Migrations.roc does not list
# fails `check`, and `files` lists it.
#
# Usage: ROC=/path/to/roc scripts/snapshot_check.sh
#
# SNAPSHOT_STEPS="checks tool" runs only the named steps (default: both):
# `checks` is the apps' `roc test` and the teeth, `tool` the migration tool.
# scripts/all_tests.sh runs them as two parts (docs-snapshot,
# docs-migrate-tool), each well within one 600 s job.
set -euo pipefail
. "$(dirname "$0")/env.sh"
# step NAME: true when the step NAME runs (SNAPSHOT_STEPS unset runs both).
step() {
	[ -z "${SNAPSHOT_STEPS:-}" ] && return 0
	case " $SNAPSHOT_STEPS " in *" $1 "*) return 0 ;; esac
	return 1
}
if step checks; then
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
fi

if step tool; then
# The migration tool (MigrateCli) on a copy of examples/tasks/.
tool="$REPO/.tmp/migrate-tool"
rm -rf "$tool"
mkdir -p "$tool/examples"
ln -s "$REPO/src" "$tool/src"
ln -s "$REPO/adapters" "$tool/adapters"
ln -s "$REPO/postgres-wire" "$tool/postgres-wire"
cp -r "$REPO/examples/tasks" "$tool/examples/tasks"
rm -f "$tool/examples/tasks/"*.sqlite
fail() {
	echo "snapshot check: FAIL: the migration tool: $1" >&2
	exit 1
}
# run LOG ARGS..: the built tool from the copy's root.
run() {
	local log="$1"
	shift
	(cd "$tool" && "$CAPPED" 2G 60 "$tool/migrate" "$@") >"$tool/$log" 2>&1
}
build_tool() {
	roc_capped build "$tool/examples/tasks/migrate.roc" --output="$tool/migrate" >"$tool/build.log" 2>&1 || {
		cat "$tool/build.log"
		fail "the tool does not build"
	}
}
sed -i -e 's/^\tProject := { id : Sql.Key(Tasks.Project), name : Str }.{$/\tProject := { id : Sql.Key(Tasks.Project), name : Str, note ?: Str }.{/' -e 's/^\tNewProject : { name : Str }$/\tNewProject : { name : Str, note ?: Str }/' "$tool/examples/tasks/Tasks.roc"
grep -q 'note ?: Str' "$tool/examples/tasks/Tasks.roc" || fail "could not change the schema (examples/tasks/Tasks.roc changed?)"
build_tool
run check0.log check && { cat "$tool/check0.log"; fail "check passed a schema change with no file"; }
run plan.log plan notes || { cat "$tool/plan.log"; fail "plan failed"; }
[ -f "$tool/examples/tasks/db/migrations/0003_notes.sql" ] || { cat "$tool/plan.log"; fail "plan did not write 0003_notes.sql"; }
grep -q 'import "db/migrations/0003_notes.sql" as m_0003_notes : Str' "$tool/examples/tasks/Migrations.roc" && grep -q '("0003_notes", m_0003_notes),' "$tool/examples/tasks/Migrations.roc" || { cat "$tool/examples/tasks/Migrations.roc"; fail "plan did not list the file in Migrations.roc"; }
"$ROC" fmt --check "$tool/examples/tasks/Migrations.roc" >/dev/null || fail "the written Migrations.roc is not formatted"
roc_capped test "$tool/examples/tasks/migrate.roc" >"$tool/test.log" 2>&1 || { cat "$tool/test.log"; fail "roc test fails after plan"; }
build_tool
run check1.log check || { cat "$tool/check1.log"; fail "check fails after plan"; }
run up1.log up old.sqlite || { cat "$tool/up1.log"; fail "up failed"; }
grep -q '^ran \["0001_init", "0002_tags_and_refs", "0003_notes"\], ' "$tool/up1.log" || { cat "$tool/up1.log"; fail "up did not run the three files"; }
run squash.log squash all || { cat "$tool/squash.log"; fail "squash failed"; }
[ "$(cd "$tool/examples/tasks/db/migrations" && echo *.sql)" = "0004_all.sql" ] || fail "squash left $(cd "$tool/examples/tasks/db/migrations" && echo *.sql)"
head -1 "$tool/examples/tasks/db/migrations/0004_all.sql" | grep -q ' replaces 0001_init 0002_tags_and_refs 0003_notes$' || fail "the squashed file does not name the files it replaces"
build_tool
run check2.log check || { cat "$tool/check2.log"; fail "check fails after squash"; }
run up2.log up old.sqlite || { cat "$tool/up2.log"; fail "up after squash failed on the old database"; }
grep -q '^ran \[\], recorded \["0004_all"\], ' "$tool/up2.log" || { cat "$tool/up2.log"; fail "up after squash did not record the squashed file on the old database"; }
run up3.log up new.sqlite || { cat "$tool/up3.log"; fail "up after squash failed on a new database"; }
grep -q '^ran \["0004_all"\], ' "$tool/up3.log" && grep -q '^the database is the schema$' "$tool/up3.log" || { cat "$tool/up3.log"; fail "up after squash did not run the squashed file on a new database"; }
cp "$tool/examples/tasks/db/migrations/0004_all.sql" "$tool/examples/tasks/db/migrations/0005_stray.sql"
run check3.log check && { cat "$tool/check3.log"; fail "check passed a file that Migrations.roc does not list"; }
grep -q 'the folder has 0004_all, 0005_stray' "$tool/check3.log" || { cat "$tool/check3.log"; fail "check does not name the folder's files"; }
run files.log files || { cat "$tool/files.log"; fail "files failed"; }
grep -q '("0005_stray", m_0005_stray),' "$tool/examples/tasks/Migrations.roc" || fail "files did not list the folder's files"
echo "snapshot check: the migration tool plans, lists, squashes and applies (MigrateCli)"
rm -rf "$tool"
fi
