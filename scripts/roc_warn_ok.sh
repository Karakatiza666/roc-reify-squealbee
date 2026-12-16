#!/usr/bin/env bash
# The compiler ($ROC_COMPILER) with one change to its exit code. `roc check`,
# `build` and `test` exit with 2 when the run had warnings, though no error.
# Since the nightly of 2026-12-16 the compiler warns of a name that a binding
# redeclares (`parent_units` in basic-cli 0.28.1's Path.roc), so every build of
# an app on that platform exits with 2 though the binary is built. This script
# turns that exit code into 0 when every warning is in a downloaded package
# (a path under `/packages/`) and the run reported no error and no failed test.
# A warning in this repository's own files keeps the exit code 2, so the
# sources stay free of warnings. This holds for `roc FILE.roc` (build and run)
# too, where the exit code is the program's when it ran: a program's output
# is shown when it ends, and a program's own failure text (or an exit code
# other than 2) keeps its exit code. Other subcommands (`fmt`, `version`)
# pass through unchanged.
set -u
real="${ROC_COMPILER:?ROC_COMPILER is not set (scripts/env.sh sets it)}"
case "${1:-}" in
check | build | test | *.roc) ;;
*) exec "$real" "$@" ;;
esac
out="$(mktemp -p "${TMPDIR:-.}")"
err="$(mktemp -p "${TMPDIR:-.}")"
trap 'rm -f "$out" "$err"' EXIT
"$real" "$@" >"$out" 2>"$err"
rc=$?
cat "$out"
cat "$err" >&2
if [ "$rc" = 2 ] && grep -q '^── ● ' "$err" && ! grep -Eq '[1-9][0-9]* errors?( |$)|FAILED|failed' "$out" "$err"; then
	own=$(grep '^── ● ' "$err" | grep -vc '/packages/' || true)
	[ "$own" = 0 ] && rc=0
fi
exit "$rc"
