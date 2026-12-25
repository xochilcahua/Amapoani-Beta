#!/bin/bash
set -u
cd "$(dirname "$0")/../.."
OUT="evidence/T2-5"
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
run swift package clean
run swift build
run swift test
run python3 -m unittest discover -s tests/scripts
run python3 scripts/check-no-comments.py --changed main
printf 'git %s\n' "$(git rev-parse --short HEAD)" >> "$SUMMARY"
printf 'overall %d\n' "$STATUS" >> "$SUMMARY"
tail -n 200 "$LOG" > "$OUT/gate-tail.log"
exit "$STATUS"
