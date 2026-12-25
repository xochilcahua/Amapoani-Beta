#!/bin/bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT"
bash evidence/T3-1/run-gate.sh
python3 evidence/T3-1/plant-faults.py > evidence/T3-1/faults.txt
bash evidence/T3-1/real-engine.sh
