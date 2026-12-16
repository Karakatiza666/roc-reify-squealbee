#!/bin/bash
# Runs each prototype of 27: `roc check`, then, when it passes, the app.
# Call it inside a capped job (the machine's scripts/job.sh; the peak was 360 MiB).
# Usage: ROC=path/to/roc run_all.sh [NAME..]  (in this directory)
cd "$(dirname "$0")" || exit 2
names=("$@")
[ ${#names[@]} -eq 0 ] && names=(p*.roc)
for f in "${names[@]}"; do
	echo "===== $f"
	if timeout 150 "$ROC" check "$f" 2>&1; then
		echo "----- run"
		timeout 150 "$ROC" "$f" 2>&1
	fi
done
