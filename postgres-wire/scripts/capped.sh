#!/usr/bin/env bash
# Runs one command in its own memory-capped scope with a time limit.
# Usage: scripts/capped.sh <MemoryMax> <seconds> <command> [args...]
#   scripts/capped.sh 16G 600 roc check src/main.roc
#
# Locally the cap is a systemd user scope (MemoryMax, no swap): the
# machine must never run out of memory, so a missing systemd is an error,
# not a reason to run uncapped. On a CI runner (CI=true), where there is no
# user systemd, the runner itself is the cap and only the time limit
# applies. The exit code is the command's; 124 means the time limit hit,
# 137 usually means the memory cap killed it.
set -uo pipefail
if [ "$#" -lt 3 ]; then
	echo "usage: $0 <MemoryMax> <seconds> <command> [args...]" >&2
	exit 2
fi
mem="$1"
secs="$2"
shift 2
if [ "${CI:-}" = true ]; then
	exec timeout "$secs" "$@"
fi
if ! command -v systemd-run >/dev/null 2>&1; then
	echo "capped.sh: systemd-run not found; refusing to run uncapped (set CI=true on a CI runner)" >&2
	exit 2
fi
# systemd-run expands `$$` and `${NAME}` in the command line unless told not to,
# which would change an argument such as a SQL string with `$$` quoting.
expand=()
if systemd-run --help 2>/dev/null | grep -q -- --expand-environment; then
	expand=(--expand-environment=no)
fi
exec systemd-run --user --scope --quiet "${expand[@]}" -p MemoryMax="$mem" -p MemorySwapMax=0 timeout "$secs" "$@"
