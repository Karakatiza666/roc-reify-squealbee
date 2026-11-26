#!/usr/bin/env bash
# The build-time budget (05 §14.3, 08 §7). Four cold builds, one at a time:
#
#   build            program                    limit   peak memory
#   static_speed     400 static queries         30 s    4 GB    --opt=speed
#   dynamic_speed    400 dynamic queries       150 s    4 GB    --opt=speed
#   dynamic_dev      400 dynamic queries        20 s    8 GB    --opt=dev
#   runtime_one      one run-time statement     30 s    4 GB    --opt=speed
#
# 05 §14.3 sets 4 GB for the two optimised programs and 8 GB for any program.
# A build over a limit fails the budget, and a failed budget blocks the phase
# (it runs at the ends of Phases 0, 2 and 6).
#
# Since Phase 2 the static program and the one-statement program use the
# package (scripts/gen_budget.py writes them, importing src/main.roc); since
# Phase 6 the dynamic program does too, on a database with a plugin whose
# transform walks every statement at run time (`Ast.map_selects`, 08 §7).
#
# runtime_one (08 §7) renders one statement at run time, so the whole
# renderer is in its binary: it is the price of any run-time rendering.
#
# The renderer must not be in a static program's binary (08 §7): every query
# was rendered while compiling. The check looks for text that only the
# renderer, the translator or the builders hold (their error messages,
# `RENDERER_MARKERS`): the static binary must have none of it, and the
# runtime_one binary must have some, which shows that the check can see a
# renderer.
#
# Each build is cold (a fresh ROC_CACHE_DIR, deleted afterwards), runs alone in
# a capped scope (scripts/capped.sh: 16 GB, no swap), and is killed at twice its
# limit so that an over-budget build still reports its time. Then the binary
# runs and must print every query's SQL with no render or bind error. Each build
# appends one line to .tmp/budget/results.txt; binaries and caches are deleted.
#
# Upstream: roc-lang/roc#13234 (the newest upstream nightly made LLVM's
# MemCpyOptPass 3 to 5 times slower on unboxed AST constants) is the
# regression to watch. When the fork pin (.roc-version) moves to a newer
# upstream, run this script first: the dynamic build, whose remaining cost is
# MemCpyOptPass, is the first to show it (05 §14.3).
#
# Usage: ROC=/path/to/roc scripts/build_budget.sh [static_speed|dynamic_speed|dynamic_dev ...]
#   QUERIES=400 (the count the limits are for)
#   KEEP_BIN_DIR=dir (a copy of each binary is kept there)
#   PKG_DIR=dir (the package tree to build, default this tree; 03 R173 builds a
#     reference worktree with the same program and the same script)
#   BUILD_FLAGS="--timings" (more flags for `roc build`; the log is kept)
# Bytes (03 R175): each binary line gives the sum of the .text, .rodata and
# .data.rel.ro sections (`size -A`); the file size moves in page steps.
# Numbers on a loaded machine vary by about ±30% (04 §9); the load average is
# recorded with each result.
set -uo pipefail
. "$(dirname "$0")/env.sh"
QUERIES="${QUERIES:-400}"
PKG_DIR="$(realpath "${PKG_DIR:-$REPO}")"
read -r -a build_flags <<<"${BUILD_FLAGS:-}"
work="$REPO/.tmp/budget"
results="$work/results.txt"
mkdir -p "$work"
builds=("$@")
[ "${#builds[@]}" -gt 0 ] || builds=(static_speed dynamic_speed dynamic_dev runtime_one)

# Text only the renderer (src/Dialect.roc, src/Render.roc) or the translator
# and builders (src/Translate.roc, src/Sql.roc) hold: never SQL.
RENDERER_MARKERS=("ORDER BY a parameter or a literal sorts by a constant" "needs the capability" "translation refused" "outer-joined: nothing tells")

# The loaded bytes of a binary (03 R175): `text=.. rodata=.. relro=.. sum=..`.
sections() {
	size -A "$1" | awk '$1==".text"{t=$2} $1==".rodata"{r=$2} $1==".data.rel.ro"{d=$2} END{printf "text=%d rodata=%d relro=%d sum=%d", t, r, d, t+r+d}'
}

failures=0
fail() {
	echo "build budget: FAIL $1" >&2
	failures=$((failures + 1))
}

budget() {
	local label="$1" kind opt limit mem_gb
	case "$label" in
	static_speed) kind=static opt=speed limit=30 mem_gb=4 ;;
	dynamic_speed) kind=dynamic opt=speed limit=150 mem_gb=4 ;;
	dynamic_dev) kind=dynamic opt=dev limit=20 mem_gb=8 ;;
	runtime_one) kind=one opt=speed limit=30 mem_gb=4 ;;
	*)
		fail "$label: unknown build (static_speed, dynamic_speed, dynamic_dev or runtime_one)"
		return
		;;
	esac
	local app="$work/$label"
	rm -rf "$app"
	mkdir -p "$app"
	python3 "$REPO/scripts/gen_budget.py" "$kind" "$QUERIES" "$app/budget.roc" "$PKG_DIR/src/main.roc"
	local cache="$work/cache-$label"
	rm -rf "$cache"
	mkdir -p "$cache"
	local kill_at=$((limit * 2 > limit + 60 ? limit * 2 : limit + 60))
	[ "$kill_at" -le 600 ] || kill_at=600
	local load
	load="$(cut -d' ' -f1 /proc/loadavg)"
	(
		cd "$app" &&
			ROC_CACHE_DIR="$cache" "$CAPPED" 16G "$kill_at" python3 "$REPO/scripts/measure.py" "$app/measure.json" -- \
				"$ROC" build --opt="$opt" "${build_flags[@]}" --output="$app/budget.bin" budget.roc
	) >"$app/build.log" 2>&1
	local status=$?
	rm -rf "$cache"
	local secs=- rss_kb=- peak_kb=-
	if [ -f "$app/measure.json" ]; then
		read -r secs rss_kb peak_kb < <(python3 -c 'import json,sys; m=json.load(open(sys.argv[1])); print(m["secs"], m["maxrss_kb"], m["cgroup_peak_kb"] if m["cgroup_peak_kb"] is not None else "-")' "$app/measure.json")
	fi
	local line="$(date -u +%FT%TZ) build=$label queries=$QUERIES opt=$opt rc=$status secs=$secs limit_secs=$limit maxrss_kb=$rss_kb cgroup_peak_kb=$peak_kb limit_gb=$mem_gb load=$load pkg=$PKG_DIR roc=$("$ROC" version 2>/dev/null | sed 's/^Roc compiler version //' | tr -d '\n')"
	echo "$line" >>"$results"
	echo "$line"
	if [ "$status" = 124 ]; then
		fail "$label: killed at ${kill_at}s, over the ${limit}s limit (log: $app/build.log)"
		return
	fi
	# Exit code 2 is a build with warnings: the static program's window shape
	# has unused names.
	if { [ "$status" != 0 ] && [ "$status" != 2 ]; } || ! grep -q '^0 errors' "$app/build.log" || [ ! -x "$app/budget.bin" ]; then
		tail -20 "$app/build.log" >&2
		fail "$label: the build failed (exit $status, log: $app/build.log)"
		return
	fi
	if python3 -c 'import sys; sys.exit(0 if float(sys.argv[1]) <= float(sys.argv[2]) else 1)' "$secs" "$limit"; then :; else
		fail "$label: ${secs}s, over the ${limit}s limit"
	fi
	local mem_kb=$rss_kb
	[ "$peak_kb" = - ] || [ "$peak_kb" -lt "$rss_kb" ] || mem_kb=$peak_kb
	if [ "$mem_kb" -gt $((mem_gb * 1024 * 1024)) ]; then
		fail "$label: peak memory ${mem_kb} kB, over ${mem_gb} GB"
	fi
	# Every query must render; the binary runs capped too.
	"$CAPPED" 4G 120 "$app/budget.bin" >"$app/out.txt" 2>&1
	local run_status=$?
	local rendered
	rendered=$(grep -cE $'^SQL\t(SELECT|WITH|INSERT|UPDATE|DELETE) ' "$app/out.txt")
	local want=$QUERIES
	[ "$kind" != one ] || want=1
	if [ "$run_status" != 0 ] || [ "$rendered" != "$want" ] || grep -q 'RENDER-ERROR\|BIND-ERROR' "$app/out.txt"; then
		fail "$label: the program printed $rendered statements of $want (exit $run_status, output: $app/out.txt)"
	fi
	# The renderer: absent from the static binary, present in runtime_one's.
	local size found=0 m
	size=$(stat -c %s "$app/budget.bin")
	for m in "${RENDERER_MARKERS[@]}"; do
		if grep -qaF "$m" "$app/budget.bin"; then found=$((found + 1)); fi
	done
	echo "$label: binary $size bytes, sections $(sections "$app/budget.bin"), renderer markers found: $found of ${#RENDERER_MARKERS[@]}" | tee -a "$results"
	if [ "$kind" = static ] && [ "$found" != 0 ]; then
		fail "$label: the binary holds the renderer (08 §7)"
	fi
	if [ "$kind" = one ] && [ "$found" = 0 ]; then
		fail "$label: no renderer marker in a binary that renders at run time; the renderer check cannot see a renderer"
	fi
	# KEEP_BIN_DIR=dir keeps a copy of each binary, so that growth can be attributed.
	if [ -n "${KEEP_BIN_DIR:-}" ]; then
		mkdir -p "$KEEP_BIN_DIR" && cp "$app/budget.bin" "$KEEP_BIN_DIR/$label.bin"
	fi
	rm -f "$app/budget.bin"
}

"$ROC" version
for b in "${builds[@]}"; do
	budget "$b"
done
if [ "$failures" -gt 0 ]; then
	echo "build budget: $failures failure(s)" >&2
	exit 1
fi
echo "build budget: within the limits of 05 §14.3"
