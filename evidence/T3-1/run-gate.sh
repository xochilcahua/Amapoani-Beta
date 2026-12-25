#!/bin/bash
set -u
cd "$(dirname "$0")/../.."
OUT="evidence/T3-1"
SUMMARY="$OUT/gate.txt"
LOG="$OUT/gate.log"
: > "$SUMMARY"
: > "$LOG"
STATUS=0
run() {
  printf '$ %s\n' "$*" >> "$SUMMARY"
  "$@" >> "$LOG" 2>&1
  code=$?
  printf 'exit %d\n' "$code" >> "$SUMMARY"
  if [ "$code" -ne 0 ]; then
    STATUS=$code
  fi
}
printf 'commit: %s\n' "$(git rev-parse HEAD)" >> "$SUMMARY"
printf 'loadavg: %s\n' "$(sysctl -n vm.loadavg)" >> "$SUMMARY"
run swift package clean
run swift build
run swift test
run python3 -m unittest discover -s tests/scripts
run python3 scripts/check-no-comments.py --changed main
printf 'loadavg end: %s\n' "$(sysctl -n vm.loadavg)" >> "$SUMMARY"
printf 'overall %d\n' "$STATUS" >> "$SUMMARY"
tail -n 120 "$LOG" > "$OUT/gate-tail.log"
exit "$STATUS"
