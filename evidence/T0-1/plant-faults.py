#!/usr/bin/env python3
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CHECKER = ROOT / "scripts" / "check-no-comments.py"

MUTATIONS = [
    (
        "Changed mode skips renamed and copied files",
        '''                "--diff-filter=AMRC",''',
        '''                "--diff-filter=AM",''',
    ),
    (
        "ANSI-C quote escapes disabled",
        '''    def parse_ansi_c_quote(self):
        self.advance(self.index + 2)
        while self.index < self.length:
            ch = self.text[self.index]
            if ch == "\\\\":
                self.advance(self.index + 2)
                continue
            if ch == "'":
                self.advance(self.index + 1)
                return''',
        '''    def parse_ansi_c_quote(self):
        self.advance(self.index + 2)
        while self.index < self.length:
            ch = self.text[self.index]
            if False:
                self.advance(self.index + 2)
                continue
            if ch == "'":
                self.advance(self.index + 1)
                return''',
    ),
    (
        "Nested Swift block comment depth disabled",
        '''                depth = 1
                while self.index < self.length and depth > 0:
                    if self.text.startswith("/*", self.index):
                        depth += 1''',
        '''                depth = 1
                while self.index < self.length and depth > 0:
                    if False:
                        depth += 1''',
    ),
    (
        "Swift bare regex literals disabled",
        '''            if ch == "/":
                if self.regex_can_start() and self.has_bare_regex_close():
                    self.parse_regex(0)
                    continue''',
        '''            if ch == "/":
                if False:
                    self.parse_regex(0)
                    continue''',
    ),
    (
        "Shell double-quoted parameter expansion disabled",
        '''            if self.text.startswith("${", self.index):
                self.parse_parameter_expansion()
                continue
            if self.text.startswith("$((", self.index):''',
        '''            if False:
                self.parse_parameter_expansion()
                continue
            if self.text.startswith("$((", self.index):''',
    ),
]


def main():
    original = CHECKER.read_text()
    rows = []
    try:
        for name, old, new in MUTATIONS:
            if original.count(old) != 1:
                print(f"mutation pattern not unique for: {name}", file=sys.stderr)
                return 2
            CHECKER.write_text(original.replace(old, new, 1))
            result = subprocess.run(
                [
                    sys.executable,
                    "-m",
                    "unittest",
                    "discover",
                    "-s",
                    "tests/scripts",
                    "-p",
                    "test_check_no_comments.py",
                ],
                cwd=ROOT,
                capture_output=True,
                text=True,
            )
            failures = re.findall(r"^(?:FAIL|ERROR): (\S+)", result.stderr, re.M)
            if result.returncode == 0 or not failures:
                print(f"fault not caught: {name}", file=sys.stderr)
                return 1
            for failure in failures:
                rows.append((name, failure, result.returncode))
    finally:
        CHECKER.write_text(original)
    print("| Fault | Failing test | Exit |")
    print("| --- | --- | ---: |")
    for name, failure, code in rows:
        print(f"| {name} | {failure} | {code} |")
    return 0


if __name__ == "__main__":
    sys.exit(main())
