#!/usr/bin/env bash
# The checks that need no server: format, the package and its expects
# (messages, MD5, SCRAM-SHA-256 with the RFC 7677 vectors), the engine app
# (tests/wire.roc) and the README's examples compile, and the README's
# Roc blocks are the same text as their files (scripts/snippets.py).
# Usage, from anywhere: ROC=/path/to/roc scripts/test.sh
set -euo pipefail
. "$(dirname "$0")/env.sh"
cd "$ROOT"
find src tests examples -name '*.roc' -print0 | xargs -0 "$ROC" fmt --check
roc_capped check src/main.roc
roc_capped test src/main.roc
roc_capped check tests/wire.roc
# Every Roc block of README.md is a whole file (or a cut of one) that compiles.
for f in $(python3 -I scripts/snippets.py "$ROOT" README.md); do
	case "$f" in *.roc) roc_capped check "$f" ;; esac
done
echo "postgres-wire tests passed"
