#!/usr/bin/env bash
# The local bundle test (05 §15.1 B2; 03 R68, R89, R99). Usage:
#   ROC=/path/to/roc scripts/bundle_test.sh
#   PGHOST, PGPORT (optional): also run the PostgreSQL apps on that server
#   (with PG_AUTH=1, the default, the pg_hba.conf lines of
#   scripts/pg15_local.sh auth).
#
# 1. Serves .tmp/bundle-test/serve on 127.0.0.1 (a time limit of 20 minutes),
#    with the layout of the release URLs: <repository>/<version>/<file>.
# 2. Builds every bundle with scripts/bundle.sh, with the local URLs as the
#    URL bases, so the bundles name each other by those URLs.
# 3. In a new, empty package cache (the platforms copied in), compiles and
#    runs the consumers against the bundle URLs, with `--replace-dep` for
#    each relative path that their headers name:
#      external/ (the plugins and the toy dialect): check, the engine cases
#        and the runner against their golden files;
#      postgres-wire/tests/wire.roc (check; on PGHOST also run);
#      tests/e2e/cli_lite.roc (SqliteCli) on SQLite, and on PGHOST
#        tests/e2e/cli_pg.roc (PgCli); tests/e2e/server_pg.roc
#        (PgServer): check, and on PGHOST also run;
#      examples/tasks/ and examples/shop/ (the apps and their migration
#        tools): check;
#      the docs' app: the header of docs/guide/snippets/bundle_header.txt
#        (the release URLs, here replaced by the local ones) with the body
#        of docs/guide/snippets/bundle_app.roc, built and run;
#      the docs' engines app: the same header without the adapter, with the
#        body of docs/guide/snippets/engines.roc (DuckDB, MySQL and SQL
#        Server from the bundle of the package), its expects and its run.
# 4. Checks that every bundle came over HTTP (the server's log).
#
# BUNDLE_STEPS (see below) runs a part of 3; the HTTP check of 4 needs all.
#
# Part B (after the release): URLS=.tmp/bundles/urls.txt scripts/bundle_test.sh
# skips 1, 2 and 4 and runs 3 against the published URLs of that file
# (scripts/bundle.sh with the default URL bases). That run downloads the
# bundles from GitHub, so it needs the network.
#
# The compiler accepts http:// only to 127.0.0.1, localhost and [::1], and
# https:// to any host (the fork's src/base/url.zig `isSafeUrl`). A closed
# proxy (https_proxy) keeps every other download from the network.
set -euo pipefail
. "$(dirname "$0")/env.sh"
cd "$REPO"
VERSION="${VERSION:-0.0.5}"
base="$REPO/.tmp/bundle-test"
out="$base/bundles"
serve="$base/serve"
if [ -n "${URLS:-}" ]; then
	urls="$(realpath "$URLS")"
	mkdir -p "$base"
else
	mkdir -p "$serve/roc-postgres-wire" "$serve/roc-reify-squealbee" "$out/roc-postgres-wire" "$out/roc-reify-squealbee"
	ln -sfn "$out/roc-postgres-wire" "$serve/roc-postgres-wire/$VERSION"
	ln -sfn "$out/roc-reify-squealbee" "$serve/roc-reify-squealbee/$VERSION"
	port="${TEST_PORT:-$((40000 + RANDOM % 20000))}"
	timeout 1200 python3 -I -m http.server "$port" --bind 127.0.0.1 --directory "$serve" >"$base/http.log" 2>&1 &
	server=$!
	trap 'kill "$server" 2>/dev/null || true' EXIT
	for _ in $(seq 50); do
		(: >"/dev/tcp/127.0.0.1/$port") 2>/dev/null && break
		sleep 0.1
	done
	local_url="http://127.0.0.1:$port"

	echo "# build the bundles with local URLs"
	WIRE_URL_BASE="$local_url/roc-postgres-wire/$VERSION" SQL_URL_BASE="$local_url/roc-reify-squealbee/$VERSION" \
		BUNDLE_PORT="$((port + 1))" scripts/bundle.sh "$out"
	urls="$out/urls.txt"
fi
url() { awk -v n="$1" '$1 == n { print $3 }' "$urls"; }
WIRE="$(url roc-postgres-wire)"
SQL="$(url squealbee)"
CLI="$(url basic-cli)"
WEB="$(url basic-webserver)"

# A new package cache: the bundles must come from the server.
cache="$base/cache"
mkdir -p "$cache/roc/packages"
find "$cache/roc/packages" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
for h in 7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr BM2BUXA8mwbcoKPUfRV8cLtsUdnsSBPwjNLPRUJQAQ7Q 6ZUwqYhCS8PU9Mo6MF7oV82ET2o7KYb57CLKDq4cq4sS; do
	cp -r "$XDG_CACHE_HOME/roc/packages/$h" "$XDG_CACHE_HOME/roc/packages/$h.deps" "$cache/roc/packages/"
done
export XDG_CACHE_HOME="$cache"
if [ -z "${URLS:-}" ]; then
	export https_proxy=http://127.0.0.1:9 HTTPS_PROXY=http://127.0.0.1:9 all_proxy= ALL_PROXY=
	: >"$base/http.log"
fi

# OLD is a file: the compiler resolves it from the current directory and
# replaces every dependency that names that file.
# A replacement that no dependency uses is an error, so each app has its list.
cli_dep=(
	--replace-dep "$REPO/src/main.roc" "$SQL"
	--replace-dep "$REPO/postgres-wire/src/main.roc" "$WIRE"
	--replace-dep "$REPO/adapters/basic-cli/main.roc" "$CLI"
)
web_dep=(
	--replace-dep "$REPO/src/main.roc" "$SQL"
	--replace-dep "$REPO/postgres-wire/src/main.roc" "$WIRE"
	--replace-dep "$REPO/adapters/basic-webserver/main.roc" "$WEB"
)
bin="$base/bin"
mkdir -p "$bin"
# BUNDLE_STEPS="external wire cli cli-pg server examples docs" (default all)
# runs a part of step 3, so that each part fits in a job of 600 s. The cli
# checks are one app per platform adapter, each built in a part of its own
# (23 §27): cli (tests/e2e/cli_lite.roc, SqliteCli) and cli-pg
# (tests/e2e/cli_pg.roc, PgCli). With a cold cache, the one app
# tests/e2e/cli.roc did not build in 600 s, nor did the two apps in one part.
bstep() {
	[ -z "${BUNDLE_STEPS:-}" ] && return 0
	case " $BUNDLE_STEPS " in *" $1 "*) return 0 ;; esac
	return 1
}

if bstep external; then
echo "# external/ against the bundle of the package"
(
	cd external
	roc_capped check src/main.roc --replace-dep "$REPO/src/main.roc" "$SQL"
	roc_capped tests/main.roc --replace-dep "$REPO/src/main.roc" "$SQL" >"$base/external_plugins.jsonl"
	diff "$base/external_plugins.jsonl" tests/expected/plugins.jsonl
	roc_capped tests/runner.roc --replace-dep "$REPO/src/main.roc" "$SQL" >"$base/external_runner.txt"
	diff "$base/external_runner.txt" tests/expected/runner.txt
)
echo "ok    external/"
fi

if bstep wire; then
echo "# postgres-wire/tests against the bundle of roc-postgres-wire"
(
	cd postgres-wire
	roc_capped check tests/wire.roc --replace-dep "$REPO/postgres-wire/src/main.roc" "$WIRE"
	if [ -n "${PGHOST:-}" ]; then
		roc_capped build tests/wire.roc --replace-dep "$REPO/postgres-wire/src/main.roc" "$WIRE" --output="$bin/wire" >"$base/wire.build.log" 2>&1 || {
			cat "$base/wire.build.log"
			exit 1
		}
		"$CAPPED" 4G 300 "$bin/wire"
	fi
)
echo "ok    postgres-wire/tests"
fi

if bstep cli; then
echo "# apps with SqliteCli and PgServer against the bundles"
# cli_lite.roc names no postgres-wire of its own: its adapter's bundle does.
lite_cli_dep=(
	--replace-dep "$REPO/src/main.roc" "$SQL"
	--replace-dep "$REPO/adapters/basic-cli/main.roc" "$CLI"
)
roc_capped build tests/e2e/cli_lite.roc "${lite_cli_dep[@]}" --output="$bin/cli_lite" >"$base/cli_lite.build.log" 2>&1 || {
	cat "$base/cli_lite.build.log"
	exit 1
}
mkdir -p "$base/run"
find "$base/run" -mindepth 1 -maxdepth 1 -name '*.sqlite*' -delete
(cd "$base/run" && "$CAPPED" 4G 120 "$bin/cli_lite" >"$base/cli.txt")
echo "ok    tests/e2e/cli_lite.roc, SqliteCli"
roc_capped check tests/e2e/server_pg.roc "${web_dep[@]}"
fi
if bstep cli-pg && [ -n "${PGHOST:-}" ]; then
	echo "# the app with PgCli against the bundles"
	roc_capped build tests/e2e/cli_pg.roc "${cli_dep[@]}" --output="$bin/cli_pg" >"$base/cli_pg.build.log" 2>&1 || {
		cat "$base/cli_pg.build.log"
		exit 1
	}
	"$CAPPED" 4G 120 "$bin/cli_pg" >"$base/cli_pg.txt"
	echo "ok    tests/e2e/cli_pg.roc, PgCli"
elif bstep cli-pg; then
	echo "skip  the PgCli app (no PGHOST)"
fi
if bstep server && [ -n "${PGHOST:-}" ]; then
	roc_capped build tests/e2e/server_pg.roc "${web_dep[@]}" --output="$bin/server_pg" >"$base/server_pg.build.log" 2>&1 || {
		cat "$base/server_pg.build.log"
		exit 1
	}
	"$CAPPED" 4G 180 "$bin/server_pg" >"$base/server_pg.txt"
	echo "ok    tests/e2e/server_pg.roc, PgServer"
elif bstep server; then
	echo "skip  the PostgreSQL server app (no PGHOST)"
fi

if bstep examples; then
echo "# the example apps against the bundles"
lite_dep=(
	--replace-dep "$REPO/src/main.roc" "$SQL"
	--replace-dep "$REPO/adapters/basic-cli/main.roc" "$CLI"
)
roc_capped check examples/tasks/cli.roc "${lite_dep[@]}"
roc_capped check examples/tasks/migrate.roc "${lite_dep[@]}"
roc_capped check examples/shop/migrate.roc "${lite_dep[@]}"
roc_capped check examples/shop/server.roc --replace-dep "$REPO/src/main.roc" "$SQL" --replace-dep "$REPO/adapters/basic-webserver/main.roc" "$WEB"
echo "ok    examples/tasks/, examples/shop/"
fi

if bstep docs; then
echo "# the docs' app (DOC29): the release header with the local URLs, and its body"
app="$base/app"
mkdir -p "$app"
rel="https://github.com/Karakatiza666/roc-reify-squealbee/releases/download/$VERSION"
sed -e "s#$rel/basic-cli-[^\"]*#$CLI#" -e "s#$rel/squealbee-[^\"]*#$SQL#" docs/guide/snippets/bundle_header.txt >"$app/main.roc"
if grep -q "<hash>" "$app/main.roc" || { [ -z "${URLS:-}" ] && grep -q "releases/download/$VERSION" "$app/main.roc"; }; then
	echo "bundle_test.sh: docs/guide/snippets/bundle_header.txt names a bundle that this test does not fill in" >&2
	exit 1
fi
echo >>"$app/main.roc"
sed -n '/^# snippet: body$/,$p' docs/guide/snippets/bundle_app.roc | sed '1d;/^# snippet end: body$/d' >>"$app/main.roc"
roc_capped "$app/main.roc" >"$base/app.txt"
grep -q "from the bundles" "$base/app.txt"
echo "ok    docs/guide/snippets/bundle_app.roc with the header of the docs"

echo "# the docs' engines app (DOC34): Duckdb, Mysql and Mssql from the bundle of the package"
eng="$base/engines"
mkdir -p "$eng"
sed -e '/cli_sql:/d' -e "s#$rel/squealbee-[^\"]*#$SQL#" docs/guide/snippets/bundle_header.txt >"$eng/main.roc"
if grep -q "<hash>" "$eng/main.roc" || { [ -z "${URLS:-}" ] && grep -q "releases/download/$VERSION" "$eng/main.roc"; }; then
	echo "bundle_test.sh: the engines app names a bundle that this test does not fill in" >&2
	exit 1
fi
echo >>"$eng/main.roc"
sed -n '/^# snippet: body$/,$p' docs/guide/snippets/engines.roc | sed '1d;/^# snippet end: body$/d' >>"$eng/main.roc"
roc_capped test "$eng/main.roc" >"$base/engines.test.txt"
roc_capped "$eng/main.roc" >"$base/engines.txt"
grep -q 'FROM `users` AS `t1`' "$base/engines.txt"
grep -q "FETCH NEXT 10 ROWS ONLY" "$base/engines.txt"
echo "ok    docs/guide/snippets/engines.roc with the bundle of the package"
fi

# Every bundle came over HTTP into the new cache.
[ -n "${BUNDLE_STEPS:-}" ] && {
	echo "bundle test passed (steps: $BUNDLE_STEPS)"
	exit 0
}
[ -n "${URLS:-}" ] && {
	echo "bundle test passed (published URLs)"
	exit 0
}
for f in $(awk '{ print $2 }' "$urls"); do
	grep -q "GET /[a-z-]*/$VERSION/$f HTTP" "$base/http.log" || {
		echo "bundle_test.sh: $f was not fetched over HTTP" >&2
		exit 1
	}
done
echo "bundle test passed"
