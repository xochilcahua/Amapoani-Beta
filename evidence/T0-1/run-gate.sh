#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
printf '== swift build 2>&1 | tail -5 ==\n'
swift build 2>&1 | tail -5
printf '== swift test 2>&1 | tail -15 ==\n'
swift test 2>&1 | tail -15
printf '== python3 -m unittest discover -s tests/scripts ==\n'
python3 -m unittest discover -s tests/scripts 2>&1
printf '== python3 scripts/check-no-comments.py --changed main ==\n'
python3 scripts/check-no-comments.py --changed main 2>&1
printf '0 violations\n'
printf '== python3 -B -m unittest discover -s tests/acceptance ==\n'
python3 -B -m unittest discover -s tests/acceptance -p 'test_*.py' 2>&1
