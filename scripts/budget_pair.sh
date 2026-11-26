#!/usr/bin/env bash
# The paired budget (03 R173, R175): this tree against a fixed reference tree.
#
#   mode      what
#   pairs     one warm-up build of each tree (not counted), then PAIRS rounds of
#             (reference, this tree), one build at a time; each run, the median
#             time and load of each tree, and d = median(new) - median(ref)
#   timings   one `--timings` build of each tree; the logs are kept
#   refbins   the four budget rows of the reference tree, binaries kept in
#             .tmp/r0/bin (once, for the byte measures)
#   bytes     the section sum (.text + .rodata + .data.rel.ro) and the file size
#             of each binary in DIR against .tmp/r0/bin
#
# Usage: scripts/budget_pair.sh pairs|timings|refbins|bytes DIR
#   BUILD=dynamic_dev  PAIRS=4  QUERIES=400
#   REF_TREE=.tmp/wt-r0 (made at REF_COMMIT=8f48bbe when missing)
# Each build is scripts/build_budget.sh (capped, a cold cache) with PKG_DIR set
# to the tree, so both trees build the same program with the same script.
# Results: stdout and .tmp/r0/pairs.md. The limits of 03 R173 are read by a person.
set -uo pipefail
. "$(dirname "$0")/env.sh"
mode="${1:-pairs}"
BUILD="${BUILD:-dynamic_dev}"
PAIRS="${PAIRS:-4}"
export QUERIES="${QUERIES:-400}"
REF_COMMIT="${REF_COMMIT:-8f48bbe}"
REF_TREE="$(realpath -m "${REF_TREE:-$REPO/.tmp/wt-r0}")"
out="$REPO/.tmp/r0"
mkdir -p "$out"

if [ ! -d "$REF_TREE/src" ]; then
	git -C "$REPO" worktree add --detach "$REF_TREE" "$REF_COMMIT" >&2 || exit 1
fi

# One build of BUILD for tree $1; prints "secs load".
one() {
	local line
	line=$(PKG_DIR="$1" "$REPO/scripts/build_budget.sh" "$BUILD" 2>&1 | grep "build=$BUILD " | tail -1)
	echo "$line" >&2
	local secs load
	secs=$(sed -n 's/.* secs=\([^ ]*\) .*/\1/p' <<<"$line")
	load=$(sed -n 's/.* load=\([^ ]*\) .*/\1/p' <<<"$line")
	echo "${secs:--} ${load:--}"
}

# The median of the numbers on stdin.
median() {
	python3 -c 'import sys, statistics; xs = [float(x) for x in sys.stdin.read().split()]; print("%.2f" % statistics.median(xs) if xs else "-")'
}

# The loaded bytes of a binary (03 R175): "text rodata relro sum".
sections() {
	size -A "$1" | awk '$1==".text"{t=$2} $1==".rodata"{r=$2} $1==".data.rel.ro"{d=$2} END{print t, r, d, t+r+d}'
}

case "$mode" in
pairs)
	{
		echo
		echo "### $(date -u +%FT%TZ) $BUILD, QUERIES=$QUERIES, $PAIRS pairs, reference $(git -C "$REF_TREE" rev-parse --short HEAD), new $(git -C "$REPO" rev-parse --short HEAD)$(git -C "$REPO" diff --quiet HEAD -- src || echo ' (with changes)')"
		echo
	} | tee -a "$out/pairs.md"
	echo "warm-up: reference $(one "$REF_TREE"), new $(one "$REPO")" | tee -a "$out/pairs.md"
	echo | tee -a "$out/pairs.md"
	echo "| Pair | Reference (s) | Load | New (s) | Load |" | tee -a "$out/pairs.md"
	echo "| ---: | ---: | ---: | ---: | ---: |" | tee -a "$out/pairs.md"
	ref_t="" ref_l="" new_t="" new_l=""
	for i in $(seq 1 "$PAIRS"); do
		read -r rt rl < <(one "$REF_TREE")
		read -r nt nl < <(one "$REPO")
		ref_t+=" $rt" ref_l+=" $rl" new_t+=" $nt" new_l+=" $nl"
		echo "| $i | $rt | $rl | $nt | $nl |" | tee -a "$out/pairs.md"
	done
	mr=$(median <<<"$ref_t")
	mn=$(median <<<"$new_t")
	d=$(python3 -c "print('%+.2f' % ($mn - $mr))")
	echo "| median | $mr | $(median <<<"$ref_l") | $mn | $(median <<<"$new_l") |" | tee -a "$out/pairs.md"
	echo | tee -a "$out/pairs.md"
	echo "d (new - reference) = $d s" | tee -a "$out/pairs.md"
	;;
timings)
	for tree in "$REF_TREE" "$REPO"; do
		name=$([ "$tree" = "$REPO" ] && echo new || echo ref)
		PKG_DIR="$tree" BUILD_FLAGS=--timings "$REPO/scripts/build_budget.sh" "$BUILD" 2>&1 | grep "build=$BUILD "
		cp "$REPO/.tmp/budget/$BUILD/build.log" "$out/timings-$BUILD-$name.log"
		echo "kept: $out/timings-$BUILD-$name.log"
	done
	;;
refbins)
	PKG_DIR="$REF_TREE" KEEP_BIN_DIR="$out/bin" "$REPO/scripts/build_budget.sh"
	;;
bytes)
	dir="${2:?usage: budget_pair.sh bytes DIR}"
	echo "| Build | Reference sum | New sum | Sum diff | .text diff | .rodata diff | .data.rel.ro diff | File diff |"
	echo "| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |"
	for b in static_speed dynamic_speed dynamic_dev runtime_one; do
		r="$out/bin/$b.bin" n="$dir/$b.bin"
		if [ ! -f "$r" ] || [ ! -f "$n" ]; then
			echo "| $b | - | - | missing | | | | |"
			continue
		fi
		read -r rt rr rd rs < <(sections "$r")
		read -r nt nr nd ns < <(sections "$n")
		echo "| $b | $rs | $ns | $((ns - rs)) | $((nt - rt)) | $((nr - rr)) | $((nd - rd)) | $(($(stat -c %s "$n") - $(stat -c %s "$r"))) |"
	done
	;;
*)
	echo "usage: $0 pairs|timings|refbins|bytes DIR" >&2
	exit 2
	;;
esac
