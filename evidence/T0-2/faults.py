#!/usr/bin/env python3
"""Plant one fault at a time in a temporary copy and check that the tests catch each."""
import os, shutil, subprocess, sys, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
FAULTS = [
    ("push removed from the shared deny list", "scripts/agent-rules.json", '"git push", ', ""),
    ("oc-task puts denials before allowances", "scripts/oc-task", 'for effect in ("allow", "deny"):',
     'for effect in ("deny", "allow"):'),
    ("agy-task passes wildcards through literally", "scripts/agy-task", 'if "*" not in words:', "if True:"),
    ("agy-task ignores deny-rule refusals", "scripts/agy-task", 'startswith("permission check failed")',
     'startswith("never")'),
]

missed = 0
for name, path, old, new in FAULTS:
    with tempfile.TemporaryDirectory() as tmp:
        for folder in ("scripts", "tests"):
            shutil.copytree(os.path.join(ROOT, folder), os.path.join(tmp, folder))
        subprocess.run(["git", "init", "-q", tmp], check=True)
        with open(os.path.join(tmp, path)) as f:
            text = f.read()
        assert text.count(old) == 1, name
        with open(os.path.join(tmp, path), "w") as f:
            f.write(text.replace(old, new))
        done = subprocess.run([sys.executable, "-B", "-m", "unittest", "discover", "-s", "tests/scripts"],
                              cwd=tmp, capture_output=True, text=True)
        missed += not done.returncode
        print(f"{'caught' if done.returncode else 'MISSED'}: {name} ({done.stderr.strip().splitlines()[-1]})")
sys.exit(missed)
