#!/usr/bin/env bash
#
# Measure the release benchmark tool against a source tree.
# Usage: tools/bench.sh [root]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

CORPUS="${1:-$(odin root)/core}"
BENCH="$ROOT/out/bench"

if [[ ! -x $BENCH ]]; then
	echo "bench: missing $BENCH; run make bench-build" >&2
	exit 1
fi

echo "== environment"
echo "odin: $(odin version)"
echo "kernel: $(uname -srm)"
echo "cores: $(nproc)"
echo "commit: $(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
echo "corpus: $CORPUS"
echo

for run in 1 2 3; do
	echo "== run $run"
	/usr/bin/time -f '  lex   wall=%es rss=%MKB' "$BENCH" lex "$CORPUS"
	/usr/bin/time -f '  index wall=%es rss=%MKB' "$BENCH" index "$CORPUS"
	echo
done
