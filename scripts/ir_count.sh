#!/usr/bin/env bash
# The IR count of a generated budget program (03 R173 (3); the method of 15
# "IR counts"): the LLVM instructions of the module that the build writes before
# LLVM optimises it, and after `alwaysinline` (clang -O0). Exact and
# independent of the load, so it finds growth that a time cannot see.
#
# Usage: scripts/ir_count.sh [TREE] [N]
#   TREE: the package tree (default this tree; .tmp/wt-r0 is the reference of R173)
#   N: queries (default 100); KIND=dynamic (default) or static
#   ZIG: a zig with clang (default `zig` on PATH, else the newest ~/.local/zig/zig-*/zig)
# The speed build runs capped with --keep-temp; it stops when the bitcode is
# written. Prints the counts and the largest functions; keeps nothing.
set -uo pipefail
. "$(dirname "$0")/env.sh"
TREE="$(realpath "${1:-$REPO}")"
N="${2:-100}"
KIND="${KIND:-dynamic}"
ZIG="${ZIG:-$(command -v zig || ls -d "$HOME"/.local/zig/zig-*/zig 2>/dev/null | sort -V | tail -1)}"
[ -x "$ZIG" ] || {
	echo "ir_count.sh: no zig (set ZIG)" >&2
	exit 2
}
work="$REPO/.tmp/ir/$(basename "$TREE")-$KIND-$N"
rm -rf "$work"
mkdir -p "$work/cache"
python3 "$REPO/scripts/gen_budget.py" "$KIND" "$N" "$work/p.roc" "$TREE/src/main.roc"
echo "tree $(git -C "$TREE" rev-parse --short HEAD)$(git -C "$TREE" diff --quiet HEAD -- src || echo ' (with changes)'), $KIND, $N queries, load $(cut -d' ' -f1-3 /proc/loadavg)"

unit="ir-count-$$"
(cd "$work" && ROC_CACHE_DIR="$work/cache" XDG_CACHE_HOME="$work/cache" systemd-run --user --scope --quiet --unit="$unit" -p MemoryMax=16G -p MemorySwapMax=0 \
	timeout 300 "$ROC" build --opt=speed --keep-temp --output="$work/p.bin" p.roc >"$work/build.log" 2>&1) &
pid=$!
# Wait (at most 300 s) for the bitcode to stop growing, then stop the build.
bc="" last=-1
for _ in $(seq 1 600); do
	sleep 0.5
	bc=$(ls "$work"/cache/tmp/*/roc_app_llvm*.bc 2>/dev/null | head -1)
	if [ -n "$bc" ]; then
		sz=$(stat -c %s "$bc")
		[ "$sz" = "$last" ] && [ "$sz" -gt 0 ] && break
		last=$sz
	fi
	kill -0 "$pid" 2>/dev/null || break
done
[ -n "$bc" ] && cp "$bc" "$work/p.bc"
systemctl --user stop "$unit.scope" 2>/dev/null
wait "$pid" 2>/dev/null
if [ ! -f "$work/p.bc" ]; then
	echo "ir_count.sh: no bitcode (log: $work/build.log)" >&2
	exit 1
fi

capped_zig() { "$CAPPED" 16G 300 "$ZIG" clang -cc1 -triple x86_64-unknown-linux-musl -emit-llvm "$@"; }
capped_zig -disable-llvm-passes -x ir "$work/p.bc" -o "$work/pre.ll" || exit 1
capped_zig -O0 -x ir "$work/pre.ll" -o "$work/ai.ll" || exit 1

# Instructions per function: "functions N instructions N", then the largest.
python3 - "$work/pre.ll" "$work/ai.ll" <<'EOF'
import re, sys
for label, path in (("pre-LLVM", sys.argv[1]), ("after alwaysinline", sys.argv[2])):
    fns, cur, n = [], None, 0
    for line in open(path):
        if line.startswith("define "):
            cur, n = re.search(r'@("[^"]+"|[\w.$]+)', line).group(1), 0
        elif cur and line.startswith("}"):
            fns.append((n, cur))
            cur = None
        elif cur and line.startswith("  ") and not line.strip().startswith(";"):
            n += 1
    fns.sort(reverse=True)
    print("%s: module %d instructions in %d functions; largest %d (%s)" % (label, sum(f[0] for f in fns), len(fns), fns[0][0], fns[0][1][:60]))
    for k, name in fns[1:3]:
        print("    %d %s" % (k, name[:60]))
EOF
rm -rf "$work"
