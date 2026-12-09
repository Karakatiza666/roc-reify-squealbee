#!/bin/bash
# Runs each prototype of 26: `roc check`, then, when it passes, the app.
# Call it inside a capped job (scripts/job.sh of the machine). Each step has
# its own time limit of 120 s.
# Usage: ROC=path/to/roc run_all.sh [NAME..]  (in this directory)
cd "$(dirname "$0")" || exit 2
names=("$@")
[ ${#names[@]} -eq 0 ] && names=(k*.roc)
for f in "${names[@]}"; do
	f=${f%.roc}.roc
	echo "===== $f"
	if timeout 120 "$ROC" check "$f" 2>&1; then
		echo "----- run"
		timeout 120 "$ROC" "$f" 2>&1
	fi
done
