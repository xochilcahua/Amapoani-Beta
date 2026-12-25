#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
cd "$here/../.."
{ git log -1 --format='code commit %h' -- scripts tests
  python3 -B -m unittest discover -s tests/scripts 2>&1; } > "$here/tests.log"
python3 -B "$here/faults.py" > "$here/faults.log"
if [ "${1:-}" = --live ]; then
  { git log -1 --format='code commit %h' -- scripts tests
    "$here/smoke.sh" 2>&1; } | sed "s|$HOME|~|g" > "$here/smoke.log"
fi
cat "$here"/*.log
