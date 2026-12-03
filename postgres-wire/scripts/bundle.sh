#!/usr/bin/env bash
# Builds the release bundle: OUT/<hash>.tar.zst (default OUT: .tmp/bundle).
# The package has no dependencies, so its bundle needs no URL. Prints the
# bundle's path and its release URL under URL_BASE (default: the GitHub
# release of VERSION, 0.0.2).
# Usage, from anywhere: ROC=/path/to/roc scripts/bundle.sh [OUT]
set -euo pipefail
. "$(dirname "$0")/env.sh"
cd "$ROOT"
VERSION="${VERSION:-0.0.2}"
URL_BASE="${URL_BASE:-https://github.com/Karakatiza666/roc-postgres-wire/releases/download/$VERSION}"
out="$(mkdir -p "${1:-$ROOT/.tmp/bundle}" && cd "${1:-$ROOT/.tmp/bundle}" && pwd)"
find "$out" -maxdepth 1 -name '*.tar.zst' -delete
roc_capped bundle src/main.roc --output-dir "$out" >"$out/bundle.log" 2>&1 || {
	cat "$out/bundle.log"
	exit 1
}
asset="$(echo "$out"/*.tar.zst)"
# A bundle holds only this package's files; a relative path in its header
# would not exist after a download.
if zstd -dc "$asset" | tar -xO main.roc | grep -q '"\.\{1,2\}/'; then
	echo "bundle.sh: main.roc names a relative path" >&2
	exit 1
fi
echo "asset: $asset"
echo "url: $URL_BASE/$(basename "$asset")"
