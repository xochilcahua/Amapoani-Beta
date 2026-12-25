import datetime
import os
import pathlib
import subprocess
import sys


ROOT = pathlib.Path(__file__).resolve().parents[2]
LOG = ROOT / "evidence/T3-3/gate.log"
TAIL = ROOT / "evidence/T3-3/gate-tail.log"

STEPS = [
    ["swift", "package", "clean"],
    ["swift", "build"],
    ["swift", "test"],
    ["python3", "-m", "unittest", "discover", "-s", "tests/scripts"],
    ["python3", "scripts/check-no-comments.py", "--changed", "main"],
]


def capture(cmd):
    proc = subprocess.run(cmd, cwd=str(ROOT), capture_output=True, text=True)
    return proc.stdout.strip()


def main():
    lines = [
        f"commit: {capture(['git', 'rev-parse', 'HEAD'])}",
        f"branch: {capture(['git', 'branch', '--show-current'])}",
        f"date: {datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')}",
        f"loadavg: {[round(x, 2) for x in os.getloadavg()]}",
        "",
    ]
    all_ok = True
    for cmd in STEPS:
        header = "=== " + " ".join(cmd) + " ==="
        print(header, flush=True)
        lines.append(header)
        proc = subprocess.run(cmd, cwd=str(ROOT), capture_output=True, text=True)
        if proc.stdout:
            lines.append(proc.stdout.rstrip())
        if proc.stderr:
            lines.append(proc.stderr.rstrip())
        if proc.returncode == 0:
            lines.append("PASS")
            print("PASS", flush=True)
        else:
            lines.append(f"FAIL rc={proc.returncode}")
            print(f"FAIL rc={proc.returncode}", flush=True)
            all_ok = False
            break
        lines.append("")

    full = "\n".join(lines) + "\n"
    LOG.write_text(full, encoding="utf-8")
    tail_lines = full.splitlines()[-45:]
    TAIL.write_text("\n".join(tail_lines) + "\n", encoding="utf-8")
    return 0 if all_ok else 1


if __name__ == "__main__":
    sys.exit(main())
