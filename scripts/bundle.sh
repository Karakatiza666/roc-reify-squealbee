#!/usr/bin/env bash
# The release bundles (05 §15.1 B1; 03 R68, R89, R99). Usage:
#   ROC=/path/to/roc scripts/bundle.sh [OUT]          (default OUT: .tmp/bundles)
#
# Builds, in this order, each with `roc bundle`:
#
# | Bundle                               | Source                      | Dependencies (by URL)  |
# | ------------------------------------ | --------------------------- | ---------------------- |
# | OUT/roc-postgres-wire/H.tar.zst      | postgres-wire/src           | none                   |
# | OUT/roc-reify-squealbee/squealbee-H  | src                         | none                   |
# | .../pg-session-H.tar.zst             | adapters/postgres           | wire, sql              |
# | .../basic-cli-H.tar.zst              | adapters/basic-cli          | wire, pg-session, sql  |
# | .../basic-webserver-H.tar.zst        | adapters/basic-webserver    | wire, pg-session, sql  |
#
# The in-repository headers name relative paths ("../../src/main.roc"). A
# bundle cannot: the path does not exist after a download. So each adapter
# is copied to OUT/stage/, and its header gets the URL of each dependency:
#   WIRE_URL_BASE/<file>  (default https://github.com/Karakatiza666/roc-postgres-wire/releases/download/$WIRE_VERSION)
#   SQL_URL_BASE/<file>   (default https://github.com/Karakatiza666/roc-reify-squealbee/releases/download/$VERSION)
# VERSION and WIRE_VERSION default to the values below. The file name holds the bundle's hash, so a
# dependent bundle is built after its dependencies. The prefix of the file
# name (`squealbee-`, `pg-session-`, ..) keeps the packages of one release apart:
# the compiler groups URLs by the text around the version.
#
# The compiler resolves a dependency while it bundles. It finds each one in
# its package cache by hash, so before a dependent bundle is built, this
# script serves OUT on 127.0.0.1 and fetches each new bundle once through
# that local URL. Then the release URLs resolve with no download, before
# anything is published. A private cache (OUT/cache, with the platforms
# copied from .cache/xdg) and a closed proxy make sure nothing is fetched
# from the network: a missing package fails the build.
#
# Each bundle of roc-reify-squealbee has the package.toml next to its main.roc (the description and tags that
# Talon shows). A bundle without one fails the build. roc-postgres-wire has none here.
#
# OUT/urls.txt lists each bundle's name, file and URL.
set -euo pipefail
. "$(dirname "$0")/env.sh"
cd "$REPO"
VERSION="${VERSION:-0.0.7}"
# The release of roc-postgres-wire that has this bundle. It moves only when the bundle's hash changes.
WIRE_VERSION="${WIRE_VERSION:-0.0.6}"
WIRE_URL_BASE="${WIRE_URL_BASE:-https://github.com/Karakatiza666/roc-postgres-wire/releases/download/$WIRE_VERSION}"
SQL_URL_BASE="${SQL_URL_BASE:-https://github.com/Karakatiza666/roc-reify-squealbee/releases/download/$VERSION}"
out="$(mkdir -p "${1:-$REPO/.tmp/bundles}" && cd "${1:-$REPO/.tmp/bundles}" && pwd)"
wire_dir="$out/roc-postgres-wire"
sql_dir="$out/roc-reify-squealbee"
stage="$out/stage"
cache="$out/cache"
for d in "$wire_dir" "$sql_dir"; do
	mkdir -p "$d"
	find "$d" -maxdepth 1 -name '*.tar.zst' -delete
done
mkdir -p "$stage" "$cache/roc/packages"
# The platforms (basic-cli 0.29.0, basic-webserver 0.22.0) and the package
# they need (roc-lang/http 1.0.0), from the
# repository's cache (filled by the tests); nothing is downloaded.
for h in 9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC BM2BUXA8mwbcoKPUfRV8cLtsUdnsSBPwjNLPRUJQAQ7Q 6ZUwqYhCS8PU9Mo6MF7oV82ET2o7KYb57CLKDq4cq4sS; do
	if [ ! -d "$cache/roc/packages/$h" ]; then
		[ -d "$XDG_CACHE_HOME/roc/packages/$h" ] || {
			echo "bundle.sh: the platform $h is not in $XDG_CACHE_HOME (run scripts/all_tests.sh first)" >&2
			exit 1
		}
		cp -r "$XDG_CACHE_HOME/roc/packages/$h" "$XDG_CACHE_HOME/roc/packages/$h.deps" "$cache/roc/packages/"
	fi
done
export XDG_CACHE_HOME="$cache"
export https_proxy=http://127.0.0.1:9 HTTPS_PROXY=http://127.0.0.1:9 all_proxy= ALL_PROXY=

# The local server for the cache fill: the same layout as OUT, under the
# version, so that the URLs have a version as the release URLs do.
serve="$out/serve"
mkdir -p "$serve/wire" "$serve/sql"
ln -sfn "$wire_dir" "$serve/wire/$VERSION"
ln -sfn "$sql_dir" "$serve/sql/$VERSION"
port="${BUNDLE_PORT:-$((40000 + RANDOM % 20000))}"
timeout 900 python3 -I -m http.server "$port" --bind 127.0.0.1 --directory "$serve" >"$out/http.log" 2>&1 &
server=$!
trap 'kill "$server" 2>/dev/null || true' EXIT
for _ in $(seq 50); do
	(: >"/dev/tcp/127.0.0.1/$port") 2>/dev/null && break
	sleep 0.1
done

: >"$out/urls.txt"
# bundle NAME SOURCE_MAIN DIR PREFIX BASE: one bundle; sets $file.
bundle() {
	local name="$1" main="$2" dir="$3" prefix="$4" base="$5" log="$out/$1.log"
	local files=("$main")
	if [ "$dir" = "$sql_dir" ]; then
		[ -f "${main%/*}/package.toml" ] || {
			echo "bundle.sh: $name has no ${main%/*}/package.toml" >&2
			exit 1
		}
		files+=("${main%/*}/package.toml")
	fi
	roc_capped bundle "${files[@]}" --output-dir "$dir" >"$log" 2>&1 || {
		cat "$log"
		exit 1
	}
	local made
	made="$(sed -n 's#^Created: .*/\([^/]*\.tar\.zst\)$#\1#p' "$log")"
	[ -n "$made" ] || {
		cat "$log"
		exit 1
	}
	file="$prefix$made"
	[ "$made" = "$file" ] || mv "$dir/$made" "$dir/$file"
	if zstd -dc "$dir/$file" | tar -xO main.roc | grep -q '"\.\{1,2\}/'; then
		echo "bundle.sh: the header of $name names a relative path" >&2
		exit 1
	fi
	if [ "${#files[@]}" = 2 ] && ! zstd -dc "$dir/$file" | tar -xO package.toml | cmp -s - "${files[1]}"; then
		echo "bundle.sh: $name has no package.toml at its root" >&2
		exit 1
	fi
	echo "$name $file $base/$file" >>"$out/urls.txt"
	echo "$name: $base/$file"
}
# fill URL: puts the bundle at a local URL into the cache, by its hash.
fill() {
	local seed="$stage/fill"
	mkdir -p "$seed"
	printf 'package\n\t[]\n\t{\n\t\tdep: "%s",\n\t}\n' "$1" >"$seed/main.roc"
	roc_capped check "$seed/main.roc" >"$out/fill.log" 2>&1 || {
		cat "$out/fill.log"
		exit 1
	}
}
# stage NAME DIR: copies an adapter and points its header at the URLs.
stage() {
	local d="$stage/$1"
	mkdir -p "$d"
	find "$d" -maxdepth 1 -name '*.roc' -delete
	cp "$2"/*.roc "$d/"
	cp "$2/package.toml" "$d/"
	sed -i \
		-e "s#\"../../postgres-wire/src/main.roc\"#\"$WIRE_URL_BASE/$wire_file\"#" \
		-e "s#\"../../src/main.roc\"#\"$SQL_URL_BASE/$sql_file\"#" \
		-e "s#\"../postgres/main.roc\"#\"$SQL_URL_BASE/$session_file\"#" \
		"$d/main.roc"
	staged="$d/main.roc"
}

bundle roc-postgres-wire postgres-wire/src/main.roc "$wire_dir" "" "$WIRE_URL_BASE"
wire_file="$file"
fill "http://127.0.0.1:$port/wire/$VERSION/$wire_file"
bundle squealbee src/main.roc "$sql_dir" squealbee- "$SQL_URL_BASE"
sql_file="$file"
fill "http://127.0.0.1:$port/sql/$VERSION/$sql_file"
session_file=unset
stage pg-session adapters/postgres
bundle pg-session "$staged" "$sql_dir" pg-session- "$SQL_URL_BASE"
session_file="$file"
fill "http://127.0.0.1:$port/sql/$VERSION/$session_file"
stage basic-cli adapters/basic-cli
bundle basic-cli "$staged" "$sql_dir" basic-cli- "$SQL_URL_BASE"
stage basic-webserver adapters/basic-webserver
bundle basic-webserver "$staged" "$sql_dir" basic-webserver- "$SQL_URL_BASE"
echo "urls: $out/urls.txt"
