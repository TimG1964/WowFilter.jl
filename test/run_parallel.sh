#!/bin/sh
# Run the named test groups at the same time, one process each, then show results.
cd "$(dirname "$0")/.." || exit 1
d=$(mktemp -d); s=0
for g in "$@"; do julia -t 1 --startup-file=no --project=. test/runtests.jl "$g" > "$d/$g" 2>&1 & eval "p_$g=$!"; done
for g in "$@"; do eval "wait \$p_$g" || s=1; echo "=== $g"; cat "$d/$g"; done
rm -r "$d"; exit $s
