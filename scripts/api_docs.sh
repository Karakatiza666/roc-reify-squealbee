#!/usr/bin/env bash
# The API reference (gap 17, 03 R307, R390). Usage:
#   ROC=/path/to/roc scripts/api_docs.sh [OUT]          (default OUT: .tmp/api-docs)
#
# Runs `roc docs` on each package of the repository, by the name of its
# release bundle (scripts/bundle.sh), and writes OUT/index.html, a page
# that lists them:
#
# | OUT/<name>/       | Source                   |
# | ----------------- | ------------------------ |
# | squealbee/        | src                      |
# | pg-session/       | adapters/postgres        |
# | basic-cli/        | adapters/basic-cli       |
# | basic-webserver/  | adapters/basic-webserver |
# | postgres-wire/    | postgres-wire/src        |
#
# `roc docs` names a package after the folder of its main.roc (`src`,
# `postgres`). So each package is first copied to
# .tmp/api-docs-stage/<name>/ (its .roc files only), and the relative
# paths of its header are changed to point from there to the same packages.
#
# Fails when `roc docs` fails for a package, when a package has no
# index.html, or when a page holds the path of this checkout.
# VERSION (default: `git describe --tags --always`) is printed on the index
# page. Each `roc docs` runs capped (scripts/capped.sh).
set -euo pipefail
. "$(dirname "$0")/env.sh"
cd "$REPO"
out="$(realpath -m "${1:-.tmp/api-docs}")"
stage="$REPO/.tmp/api-docs-stage"
version="${VERSION:-$(git describe --tags --always 2>/dev/null || echo unknown)}"
rm -rf "$out" "$stage"
mkdir -p "$out" "$stage"

# name, source folder, one line about it (for the index page).
packages=(
	"squealbee|src|The package: queries, writes, schemas, migrations and the five dialects (Sql, Dialect, Ast, Postgres, Sqlite, Duckdb, Mysql, Mssql)"
	"pg-session|adapters/postgres|The platform-free half of the PostgreSQL drivers (PgSession)"
	"basic-cli|adapters/basic-cli|The drivers for basic-cli and the migration tool (SqliteCli, PgCli, MigrateCli)"
	"basic-webserver|adapters/basic-webserver|The drivers for basic-webserver (SqliteServer, PgServer)"
	"postgres-wire|postgres-wire/src|roc-postgres-wire: the PostgreSQL protocol in pure Roc (PgWire, Scram, Md5)"
)

# The stage is three folders below the repository: .tmp/api-docs-stage/<name>/.
for entry in "${packages[@]}"; do
	IFS='|' read -r name src _ <<<"$entry"
	mkdir -p "$stage/$name"
	cp "$src"/*.roc "$stage/$name/"
	sed -i \
		-e 's#"\.\./\.\./postgres-wire/src/main\.roc"#"../postgres-wire/main.roc"#' \
		-e 's#"\.\./\.\./src/main\.roc"#"../squealbee/main.roc"#' \
		-e 's#"\.\./postgres/main\.roc"#"../pg-session/main.roc"#' \
		"$stage/$name/main.roc"
	if grep -q '"\.\./\.\./' "$stage/$name/main.roc"; then
		echo "api_docs.sh: the header of $src names a path that this script does not know" >&2
		exit 1
	fi
done

rows=""
for entry in "${packages[@]}"; do
	IFS='|' read -r name src about <<<"$entry"
	log="$stage/$name.log"
	echo "roc docs $src -> $out/$name"
	if ! roc_capped docs "$stage/$name/main.roc" --output="$out/$name" >"$log" 2>&1; then
		cat "$log" >&2
		echo "api_docs.sh: roc docs failed for $src" >&2
		exit 1
	fi
	if [ ! -f "$out/$name/index.html" ]; then
		cat "$log" >&2
		echo "api_docs.sh: roc docs wrote no index.html for $src" >&2
		exit 1
	fi
	rows+="<tr><td><a href=\"$name/\">$name</a></td><td>$about</td></tr>"$'\n'
done

if grep -rlF "$REPO" "$out" >&2; then
	echo "api_docs.sh: these pages hold the path of this checkout" >&2
	exit 1
fi

cat >"$out/index.html" <<EOF
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>roc-reify-squealbee API reference</title>
<style>
body { font-family: system-ui, sans-serif; max-width: 52rem; margin: 2rem auto; padding: 0 1rem; line-height: 1.5; }
table { border-collapse: collapse; }
td { border-top: 1px solid #ccc; padding: 0.4rem 0.8rem 0.4rem 0; vertical-align: top; }
</style>
</head>
<body>
<h1>roc-reify-squealbee API reference</h1>
<p>The reference of each package, made by <code>roc docs</code> from the doc comments of the source at <code>$version</code>. It can have changes that are not in a release yet. The user guide is <code>docs/guide/</code> in the repository.</p>
<table>
$rows</table>
</body>
</html>
EOF
echo "api docs: $out/index.html"
