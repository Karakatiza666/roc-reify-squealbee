#!/bin/bash
# Runs each prototype of 25: `roc check`, then, when it passes, the app.
# Call it inside a capped job (one medium slot is enough; standalone files,
# no package import). Each step has its own time limit.
# Usage: ROC=path/to/roc run_all.sh [NAME..]  (in this directory)
cd "$(dirname "$0")" || exit 2
names=("$@")
[ ${#names[@]} -eq 0 ] && names=(p*.roc)
for f in "${names[@]}"; do
	f=${f%.roc}.roc
	echo "===== $f"
	if timeout 120 "$ROC" check "$f" 2>&1; then
		echo "----- run"
		timeout 120 "$ROC" "$f" 2>&1
	fi
done
