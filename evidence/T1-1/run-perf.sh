#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
OUT="evidence/T1-1"
swift test -c release --filter draftOperationsStayUnderOneMillisecondInRelease > "$OUT/perf.log" 2>&1
grep -E "T1-1 perf|passed|failed" "$OUT/perf.log" | tail -n 10
