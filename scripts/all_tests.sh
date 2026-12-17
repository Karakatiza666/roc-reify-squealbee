#!/usr/bin/env bash
# The local and CI checks. Usage: ROC=/path/to/roc scripts/all_tests.sh
#
# Every compiler run is capped (scripts/capped.sh: its own systemd scope with
# 16 GB and no swap locally, a time limit everywhere). Temporary files and
# caches stay in the repository (.tmp/, .cache/).
#
# With BUILD_BUDGET=1, also runs the build-time budget (scripts/build_budget.sh,
# about two minutes: three cold builds of 400-query programs).
# The engine runs (smoke queries, the differential suite; DuckDB and MySQL
# too: their golden lines are checked here) are separate
# (scripts/ci_local.sh, the CI matrix). The end-to-end reads of Phase 4 run here
# on the platforms' own SQLite (scripts/e2e.sh: they need the compiler and the
# platforms), and on the other SQLite builds in scripts/ci_local.sh.
#
# PARTS="core apps mnc drivers e2e e2e-search e2e-server e2e-uniques e2e-dialects docs-snippets docs-snapshot
# docs-migrate-tool tutorial" runs only the named parts (default: all of them). `docs`
# names the three docs parts. `tutorial` (not one of them) runs the seven apps
# of tutorial/ and compares each one's output with tutorial/expected/. Locally each
# part fits in one capped job of at most 600 s, where the whole run does not.
set -euo pipefail
. "$(dirname "$0")/env.sh"
cd "$REPO"
# part NAME: true when the part NAME runs (PARTS unset runs every part).
# The name `docs` stands for its three parts (docs-snippets, docs-snapshot,
# docs-migrate-tool).
part() {
	[ -z "${PARTS:-}" ] && return 0
	case " $PARTS " in *" $1 "*) return 0 ;; esac
	case "$1" in docs-snippets | docs-snapshot | docs-migrate-tool) case " $PARTS " in *" docs "*) return 0 ;; esac ;; esac
	return 1
}

"$ROC" version
if part core; then
# Formatting of the package, the examples, the tests and the proposal's programs.
# The design prototype (proto/) and the probes that run against it
# (tests/*/proto/) are kept as they ran in 05, and are not formatted.
find src examples tests docs/proposals guide tutorial adapters -name '*.roc' -not -path '*/proto/*' -print0 | xargs -0 "$ROC" fmt --check
# The public package, and the internal one that only the tests use.
roc_capped check src/main.roc
roc_capped check src/internal.roc
# The expects next to the code, including the internal modules' (Render, Bind).
roc_capped test src/main.roc
roc_capped test src/internal.roc
# The differential cases of Phase 1 (05 §5.4, §5.5): their expects hold the
# golden SQL of the rendering rules, and the rendered cases must equal the
# golden file that the engine jobs run (scripts/ci_local.sh, the CI matrix).
roc_capped check tests/differential/main.roc
roc_capped test tests/differential/main.roc
roc_capped tests/differential/main.roc >"$TMPDIR/differential.jsonl"
diff "$TMPDIR/differential.jsonl" tests/expected/differential.jsonl
# The DDL cases of Phase 3 (05 §15): the schema's statements and the cases'
# writes and reads per target must equal the golden file that the engine jobs
# run (tests/schema.py); the golden file also pins each dialect's DDL text.
roc_capped check tests/schema/main.roc
roc_capped tests/schema/main.roc >"$TMPDIR/schema.jsonl"
diff "$TMPDIR/schema.jsonl" tests/expected/schema.jsonl
# The write cases of Phase 5 (05 §15): their expects hold the golden SQL of each
# write shape and the refactor tests; the cases per target (the package's DDL,
# the writes with their bound values, the read of the table afterwards) must
# equal the golden file that the engine jobs run (tests/writes.py).
roc_capped check tests/writes/main.roc
roc_capped test tests/writes/main.roc
roc_capped tests/writes/main.roc >"$TMPDIR/writes.jsonl"
diff "$TMPDIR/writes.jsonl" tests/expected/writes.jsonl
# The runner of Phase 4 (05 §10, §11) through a scripted driver: connect!, run!,
# then, all, map, atomic, extras and the error paths; and the transactions of
# Phase 7 (05 §6.3): transaction!, retries, the ROLLBACK tag, savepoints, the
# busy guard; and the migration runner of Phase 8 (05 §9.4, §9.5). The
# transcript of the statements each case sends must equal the golden file.
roc_capped check tests/runner/main.roc
roc_capped tests/runner/main.roc >"$TMPDIR/runner.txt"
diff "$TMPDIR/runner.txt" tests/expected/runner.txt
# The optional Adapter and Spec fields of Phase 12.1 (03 R110, R111, R134) on
# test dialects: savepoint forms, error_aborts, a refused BEGIN, one row per
# step, positional placeholders.
roc_capped check tests/runner/adapters.roc
roc_capped tests/runner/adapters.roc >"$TMPDIR/runner_adapters.txt"
diff "$TMPDIR/runner_adapters.txt" tests/expected/runner_adapters.txt
# The migrations of Phase 8 with no server (05 §13 "Migration logic"): the
# expects of the file format, the snapshot check and `decide`, and every file
# and snapshot that a plan writes for each dialect across the schema versions
# of tests/e2e/Migrations.roc, against the golden file.
roc_capped check tests/migrate/main.roc
roc_capped test tests/migrate/main.roc
roc_capped tests/migrate/main.roc >"$TMPDIR/migrate_plans.txt"
diff "$TMPDIR/migrate_plans.txt" tests/expected/migrate_plans.txt
fi
if part apps; then
# The tour app (examples/sql-tour/), and the programs of the tests that
# print a golden output (the two-dialect migration tool of tests/snapshot/, and
# tests/types/), must check, pass its expects and print its golden output (a
# file with no `app` header, such as tests/snapshot/Blog.roc, is a module of
# them).
for f in examples/sql-tour/*.roc tests/snapshot/*.roc tests/types/*.roc; do
	grep -q '^app ' "$f" || continue
	roc_capped check "$f"
	roc_capped test "$f"
	name="$(basename "$f" .roc)"
	if [ -f "tests/expected/$name.txt" ]; then
		out="$TMPDIR/$name.out"
		roc_capped "$f" >"$out"
		diff "$out" "tests/expected/$name.txt"
	fi
done
# The controls of the harness that have expects: run them too.
for f in tests/must-compile/*.roc; do
	roc_capped test "$f"
done
fi
if part mnc; then
# Programs that must not compile, and their controls.
python3 -I tests/must_not_compile.py "$ROC"
fi
if part drivers; then
# The plugins and the toy dialect outside the package (Phase 9, external/): its
# own checks, as its repository's CI runs them. CI runs them in the job
# `external` (SKIP_EXTERNAL=1 in the job `test`).
if [ "${SKIP_EXTERNAL:-0}" != 1 ]; then
	ROC="$ROC" external/scripts/test.sh
fi
# roc-postgres-wire (Phase 10, postgres-wire/, a package of its own): its
# package, expects and engine app with no server; its engine checks run in
# scripts/ci_local.sh and CI.
postgres-wire/scripts/test.sh
# The drivers (adapters/): the shared session (adapters/postgres, PgSession),
# the basic-cli adapter (PgCli, SqliteCli), the basic-webserver adapter
# (PgServer, SqliteServer), and the driver's apps that scripts/pg_driver.sh runs.
roc_capped check adapters/postgres/main.roc
roc_capped test adapters/postgres/main.roc
roc_capped check adapters/basic-cli/main.roc
roc_capped test adapters/basic-cli/main.roc
roc_capped check adapters/basic-webserver/main.roc
roc_capped check adapters/postgres/tests/driver.roc
roc_capped check adapters/postgres/tests/differential.roc
# The example apps (examples/README.md, one folder each): each app and its migration tool check
# and pass their expects (the tools' expects are the snapshot checks, which
# scripts/snapshot_check.sh runs too). scripts/examples.sh runs them against
# their engines (scripts/ci_local.sh, CI).
for f in examples/tasks/cli.roc examples/tasks/migrate.roc examples/shop/server.roc examples/shop/migrate.roc; do
	roc_capped check "$f"
	roc_capped test "$f"
done
# The end-to-end reads, writes and transactions on basic-cli and basic-webserver (tests/e2e/),
# the migrations of Phase 8 on basic-cli (tests/e2e/Migrations.roc), and the search
# checks of Phase 6 (tests/search/).
for engine in lite pg duck my ms; do
	roc_capped check "tests/e2e/cli_$engine.roc"
done
roc_capped check tests/e2e/server.roc
roc_capped check tests/e2e/server_pg.roc
roc_capped check tests/e2e/serve_pg.roc
roc_capped check tests/e2e/race.roc
roc_capped check tests/e2e/uniques.roc
roc_capped check tests/e2e/keys_my.roc
roc_capped check tests/e2e/keys_ms.roc
roc_capped check tests/e2e/keys_pg.roc
roc_capped check tests/e2e/numeric.roc
roc_capped check tests/e2e/u128.roc
roc_capped check tests/e2e/uint128.roc
roc_capped check tests/e2e/arrays.roc
roc_capped check tests/e2e/rows.roc
roc_capped check tests/e2e/nested.roc
# The dialects checks, one app per engine (03 R480) with their shared module.
roc_capped check tests/e2e/dialects_lite.roc
roc_capped check tests/e2e/dialects_duck.roc
roc_capped check tests/e2e/dialects_my.roc
roc_capped check tests/e2e/dialects_ms.roc
roc_capped check tests/import/main.roc
# The importer on the other engines, one app per engine (03 R485).
roc_capped check tests/import/dialects_lite.roc
roc_capped check tests/import/dialects_duck.roc
roc_capped check tests/import/dialects_my.roc
roc_capped check tests/import/dialects_ms.roc
roc_capped check tests/search/cli.roc
fi
if part e2e; then
E2E_PARTS=cli scripts/e2e.sh
fi
if part e2e-search; then
E2E_PARTS=search scripts/e2e.sh
fi
if part e2e-uniques; then
E2E_PARTS=uniques scripts/e2e.sh
fi
if part e2e-dialects; then
E2E_PARTS=dialects scripts/e2e.sh
fi
if part e2e-server; then
E2E_PARTS=server scripts/e2e.sh
fi
if part docs-snippets; then
# The user docs (05 §15.1, the snippet rule): each Roc block of README.md and
# guide/ is a file under guide/snippets/ or a cut of one, and the
# quoted messages of the error catalogue are those of the must-not-compile
# cases (scripts/doc_snippets.py fails when a text differs). Every snippet app
# compiles, and its expects pass; a shell snippet parses.
python3 -I scripts/doc_snippets.py "$REPO" README.md guide/*.md >"$TMPDIR/snippets.txt"
# Each relative link and anchor of the docs names a file and a heading that exist.
python3 -I scripts/doc_links.py README.md guide/*.md tutorial/README.md postgres-wire/README.md examples/README.md examples/sql-tour/README.md examples/tasks/README.md examples/shop/README.md
for f in guide/snippets/*.roc; do
	grep -q '^app ' "$f" || continue
	roc_capped check "$f"
	if grep -q '^expect ' "$f"; then
		roc_capped test "$f"
	fi
done
for f in tutorial/*.roc; do
	roc_capped check "$f"
	if grep -q '^expect ' "$f"; then
		roc_capped test "$f"
	fi
done
grep '\.sh$' "$TMPDIR/snippets.txt" | while read -r f; do bash -n "$f"; done
fi
if part tutorial; then
# The tutorial's apps (tutorial/): each one runs on an in-memory SQLite and its
# output must equal tutorial/expected/NN-name.txt. The seven builds fit one
# capped job of 600 s; run the part by itself.
for f in tutorial/*.roc; do
	name="$(basename "$f" .roc)"
	roc_capped "$f" >"$TMPDIR/tutorial_$name.txt"
	diff "$TMPDIR/tutorial_$name.txt" "tutorial/expected/$name.txt"
done
fi
if part docs-snapshot; then
# The snapshot check (03 Q4): every app's `expect Sql.check(..)`, and a schema
# change with no file must fail it.
SNAPSHOT_STEPS=checks scripts/snapshot_check.sh
fi
if part docs-migrate-tool; then
# The migration tool of the adapters (MigrateCli) on a copy of examples/tasks/
# (the second step of scripts/snapshot_check.sh).
SNAPSHOT_STEPS=tool scripts/snapshot_check.sh
fi
# The release-build budget: slow, so only on request.
if [ "${BUILD_BUDGET:-0}" = 1 ]; then
	scripts/build_budget.sh
fi
echo "all tests passed${PARTS:+ (parts: $PARTS)}"
