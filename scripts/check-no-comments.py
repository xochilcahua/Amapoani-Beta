#!/usr/bin/env python3
"""Check source, test and script files for disallowed comments."""

import io
import os
import re
import subprocess
import sys
import tokenize
from pathlib import Path

EXTENSIONS = {
    ".swift": "swift",
    ".py": "python",
    ".pyw": "python",
    ".sh": "shell",
    ".bash": "shell",
    ".zsh": "shell",
    ".c": "c",
    ".h": "c",
    ".cc": "c",
    ".cpp": "c",
    ".cxx": "c",
    ".hpp": "c",
    ".hh": "c",
    ".m": "c",
    ".mm": "c",
    ".rs": "rust",
}

IGNORED_DIRS = {
    ".git",
    "work",
    "build",
    ".build",
    ".worktrees",
    ".agent-jobs",
    ".swiftpm",
    "__pycache__",
}

LEGACY_DIRS = {"app", "core", "speech"}

SHELL_INTERPRETERS = re.compile(r"(^|[/\s])(sh|bash|zsh|dash|ksh)(\s|$)")


def classify(path):
    suffix = path.suffix.lower()
    if suffix in EXTENSIONS:
        return EXTENSIONS[suffix]
    try:
        with open(path, "rb") as handle:
            head = handle.read(512)
    except OSError:
        return None
    if not head.startswith(b"#!"):
        return None
    first = head.split(b"\n", 1)[0].decode("utf-8", "replace").lower()
    if "python" in first:
        return "python"
    if SHELL_INTERPRETERS.search(first):
        return "shell"
    return None


def ignored(relative):
    parts = Path(relative).parts
    return any(part in IGNORED_DIRS for part in parts[:-1])


def path_text(text, line):
    lines = text.splitlines()
    if 0 < line <= len(lines):
        return lines[line - 1].strip()
    return ""


class SwiftScanner:
    REGEX_PREFIX_KEYWORDS = {
        "as",
        "await",
        "borrow",
        "case",
        "catch",
        "consume",
        "copy",
        "do",
        "else",
        "for",
        "guard",
        "if",
        "in",
        "is",
        "repeat",
        "return",
        "some",
        "switch",
        "throw",
        "try",
        "where",
        "while",
        "yield",
    }
    REGEX_PREFIX_CHARS = set("=([{,;:+-*/%.!<>&|^~?")

    def __init__(self, text, path, add):
        self.text = text
        self.path = path
        self.add = add
        self.length = len(text)
        self.index = 0
        self.line = 1

    def advance(self, target):
        if target > self.index:
            self.line += self.text.count("\n", self.index, target)
            self.index = target

    def report(self, line):
        self.add(self.path, line, path_text(self.text, line))

    def scan_code(self, stop=None):
        while self.index < self.length:
            ch = self.text[self.index]
            if stop is not None and ch == stop:
                self.advance(self.index + 1)
                return
            if stop is not None and ch == "(":
                self.advance(self.index + 1)
                self.scan_code(")")
                continue
            if self.text.startswith("//", self.index):
                line = self.line
                allowed = (
                    self.path.name == "Package.swift"
                    and line == 1
                    and self.index == 0
                    and self.text.startswith("// swift-tools-version:", self.index)
                )
                if not allowed:
                    self.report(line)
                newline = self.text.find("\n", self.index)
                self.advance(self.length if newline == -1 else newline)
                continue
            if self.text.startswith("/*", self.index):
                self.report(self.line)
                self.advance(self.index + 2)
                depth = 1
                while self.index < self.length and depth > 0:
                    if self.text.startswith("/*", self.index):
                        depth += 1
                        self.advance(self.index + 2)
                    elif self.text.startswith("*/", self.index):
                        depth -= 1
                        self.advance(self.index + 2)
                    else:
                        self.advance(self.index + 1)
                continue
            if ch == '"':
                self.parse_string(0)
                continue
            if ch == "#":
                end = self.index
                while end < self.length and self.text[end] == "#":
                    end += 1
                if end < self.length and self.text[end] == '"':
                    self.parse_string(end - self.index)
                    continue
                if end < self.length and self.text[end] == "/":
                    self.parse_regex(end - self.index)
                    continue
                self.advance(self.index + 1)
                continue
            if ch == "/":
                if self.regex_can_start() and self.has_bare_regex_close():
                    self.parse_regex(0)
                    continue
                self.advance(self.index + 1)
                continue
            self.advance(self.index + 1)

    def regex_can_start(self):
        index = self.index - 1
        while index >= 0 and self.text[index] in " \t\r":
            index -= 1
        if index < 0 or self.text[index] == "\n":
            return True
        ch = self.text[index]
        if ch in self.REGEX_PREFIX_CHARS:
            return True
        if ch.isalnum() or ch == "_":
            end = index + 1
            while index >= 0 and (self.text[index].isalnum() or self.text[index] == "_"):
                index -= 1
            return self.text[index + 1:end] in self.REGEX_PREFIX_KEYWORDS
        return False

    def has_bare_regex_close(self):
        index = self.index + 1
        if index >= self.length:
            return False
        if self.text[index].isspace() or self.text[index] in "/*":
            return False
        while index < self.length and self.text[index] != "\n":
            if self.text[index] == "\\":
                if index + 1 >= self.length or self.text[index + 1] == "\n":
                    return False
                index += 2
                continue
            if self.text[index] == "/":
                return True
            index += 1
        return False

    def parse_regex(self, hashes):
        self.advance(self.index + hashes + 1)
        closing = "/" + "#" * hashes
        while self.index < self.length:
            if self.text.startswith(closing, self.index):
                self.advance(self.index + len(closing))
                return
            if self.text[self.index] == "\\":
                self.advance(self.index + 2)
                continue
            self.advance(self.index + 1)

    def parse_string(self, hashes):
        if hashes:
            self.advance(self.index + hashes)
        multiline = self.text.startswith('"""', self.index)
        opening = '"""' if multiline else '"'
        closing = opening + "#" * hashes
        self.advance(self.index + len(opening))
        while self.index < self.length:
            if self.text.startswith(closing, self.index):
                self.advance(self.index + len(closing))
                return
            ch = self.text[self.index]
            if not multiline and ch == "\n":
                return
            if hashes == 0:
                if ch == "\\":
                    if self.index + 1 < self.length and self.text[self.index + 1] == "(":
                        self.advance(self.index + 2)
                        self.scan_code(")")
                        continue
                    if not multiline and self.index + 1 < self.length and self.text[self.index + 1] == "\n":
                        return
                    self.advance(self.index + 2)
                    continue
                self.advance(self.index + 1)
                continue
            if ch == "\\":
                marker = self.index + 1
                if self.text.startswith("#" * hashes, marker):
                    after = marker + hashes
                    if after < self.length and self.text[after] == "(":
                        self.advance(after + 1)
                        self.scan_code(")")
                        continue
                    if after < self.length and self.text[after] in '"\\#':
                        self.advance(after + 1)
                        continue
                self.advance(self.index + 1)
                continue
            self.advance(self.index + 1)


class CLikeScanner:
    def __init__(self, text, path, add, rust=False):
        self.text = text
        self.path = path
        self.add = add
        self.rust = rust
        self.length = len(text)
        self.index = 0
        self.line = 1

    def advance(self, target):
        if target > self.index:
            self.line += self.text.count("\n", self.index, target)
            self.index = target

    def report(self, line):
        self.add(self.path, line, path_text(self.text, line))

    def rust_raw_prefix(self):
        position = self.index
        if position < self.length and self.text[position] in "bc":
            position += 1
        if position >= self.length or self.text[position] != "r":
            return None
        position += 1
        hashes = 0
        while position < self.length and self.text[position] == "#":
            hashes += 1
            position += 1
        if position < self.length and self.text[position] == '"':
            return position - self.index + 1, hashes
        return None

    def scan(self):
        while self.index < self.length:
            if self.text.startswith("//", self.index):
                self.report(self.line)
                newline = self.text.find("\n", self.index)
                self.advance(self.length if newline == -1 else newline)
                continue
            if self.text.startswith("/*", self.index):
                self.report(self.line)
                self.advance(self.index + 2)
                depth = 1
                while self.index < self.length and depth > 0:
                    if self.rust and self.text.startswith("/*", self.index):
                        depth += 1
                        self.advance(self.index + 2)
                    elif self.text.startswith("*/", self.index):
                        depth -= 1
                        self.advance(self.index + 2)
                    else:
                        self.advance(self.index + 1)
                continue
            if self.rust:
                raw = self.rust_raw_prefix()
                if raw is not None:
                    prefix_length, hashes = raw
                    self.advance(self.index + prefix_length)
                    closing = '"' + "#" * hashes
                    while self.index < self.length:
                        if self.text.startswith(closing, self.index):
                            self.advance(self.index + len(closing))
                            break
                        self.advance(self.index + 1)
                    continue
            ch = self.text[self.index]
            if ch == '"':
                self.advance(self.index + 1)
                while self.index < self.length:
                    if self.text[self.index] == "\\":
                        self.advance(self.index + 2)
                        continue
                    if self.text[self.index] == '"':
                        self.advance(self.index + 1)
                        break
                    self.advance(self.index + 1)
                continue
            if ch == "'":
                if self.rust:
                    self.scan_rust_char()
                else:
                    self.advance(self.index + 1)
                    while self.index < self.length:
                        if self.text[self.index] == "\\":
                            self.advance(self.index + 2)
                            continue
                        if self.text[self.index] == "'":
                            self.advance(self.index + 1)
                            break
                        if self.text[self.index] == "\n":
                            break
                        self.advance(self.index + 1)
                continue
            self.advance(self.index + 1)

    def scan_rust_char(self):
        newline = self.text.find("\n", self.index + 1)
        limit = self.length if newline == -1 else newline
        end = self.index + 1
        if end < limit and self.text[end] == "\\":
            end += 2
        else:
            end += 1
        if end < limit and self.text[end] == "'":
            self.advance(end + 1)
            return
        self.advance(self.index + 1)


class ShellScanner:
    def __init__(self, text, path, add):
        self.text = text
        self.path = path
        self.add = add
        self.length = len(text)
        self.index = 0
        self.line = 1
        self.word_start = True
        self.pending = []

    def advance(self, target):
        if target > self.index:
            self.line += self.text.count("\n", self.index, target)
            self.index = target

    def report(self, line):
        self.add(self.path, line, path_text(self.text, line))

    def skip_line(self):
        newline = self.text.find("\n", self.index)
        self.advance(self.length if newline == -1 else newline)

    def scan(self, stop=None):
        depth = 0
        while self.index < self.length:
            ch = self.text[self.index]
            if stop is not None and ch == stop and depth == 0:
                self.advance(self.index + 1)
                self.word_start = False
                return
            if stop == ")" and ch == ")":
                depth -= 1
                self.advance(self.index + 1)
                self.word_start = True
                continue
            if stop == ")" and ch == "(":
                depth += 1
                self.advance(self.index + 1)
                self.word_start = True
                continue
            if ch == "\n":
                self.advance(self.index + 1)
                self.word_start = True
                self.consume_heredocs()
                continue
            if ch in " \t\r":
                self.advance(self.index + 1)
                self.word_start = True
                continue
            if self.text.startswith("$'", self.index):
                self.parse_ansi_c_quote()
                self.word_start = False
                continue
            if self.text.startswith("${", self.index):
                self.parse_parameter_expansion()
                self.word_start = False
                continue
            if ch == "#":
                if self.index == 0 and self.line == 1 and self.text.startswith("#!"):
                    self.skip_line()
                    continue
                if self.word_start:
                    self.report(self.line)
                    self.skip_line()
                    continue
                self.advance(self.index + 1)
                self.word_start = False
                continue
            if ch == "\\":
                if self.index + 1 < self.length and self.text[self.index + 1] == "\n":
                    self.advance(self.index + 2)
                    continue
                self.advance(self.index + 2)
                self.word_start = False
                continue
            if ch == "'":
                self.parse_single_quote()
                self.word_start = False
                continue
            if ch == '"':
                self.parse_double_quote()
                self.word_start = False
                continue
            if ch == "`":
                self.advance(self.index + 1)
                self.scan("`")
                self.word_start = False
                continue
            if self.text.startswith("<<<", self.index):
                self.advance(self.index + 3)
                self.word_start = True
                continue
            if self.text.startswith("<<", self.index):
                self.parse_heredoc_start()
                self.word_start = False
                continue
            if self.text.startswith("$((", self.index):
                self.parse_arithmetic()
                self.word_start = False
                continue
            if self.text.startswith("$(", self.index):
                self.advance(self.index + 2)
                self.word_start = True
                self.scan(")")
                self.word_start = False
                continue
            if ch in ";&|()<>":
                self.advance(self.index + 1)
                self.word_start = True
                continue
            self.advance(self.index + 1)
            self.word_start = False

    def parse_single_quote(self):
        self.advance(self.index + 1)
        while self.index < self.length:
            if self.text[self.index] == "'":
                self.advance(self.index + 1)
                return
            self.advance(self.index + 1)

    def parse_ansi_c_quote(self):
        self.advance(self.index + 2)
        while self.index < self.length:
            ch = self.text[self.index]
            if ch == "\\":
                self.advance(self.index + 2)
                continue
            if ch == "'":
                self.advance(self.index + 1)
                return
            self.advance(self.index + 1)

    def parse_parameter_expansion(self):
        self.advance(self.index + 2)
        depth = 1
        while self.index < self.length and depth > 0:
            ch = self.text[self.index]
            if ch == "\\":
                self.advance(self.index + 2)
                continue
            if ch == "'":
                self.parse_single_quote()
                continue
            if ch == '"':
                self.parse_double_quote()
                continue
            if ch == "$" and self.text.startswith("${", self.index):
                depth += 1
                self.advance(self.index + 2)
                continue
            if self.text.startswith("$((", self.index):
                self.parse_arithmetic()
                continue
            if self.text.startswith("$(", self.index):
                self.advance(self.index + 2)
                self.scan(")")
                continue
            if ch == "}":
                depth -= 1
                self.advance(self.index + 1)
                continue
            self.advance(self.index + 1)

    def parse_double_quote(self):
        self.advance(self.index + 1)
        while self.index < self.length:
            ch = self.text[self.index]
            if ch == '"':
                self.advance(self.index + 1)
                return
            if ch == "\\":
                self.advance(self.index + 2)
                continue
            if self.text.startswith("${", self.index):
                self.parse_parameter_expansion()
                continue
            if self.text.startswith("$((", self.index):
                self.parse_arithmetic()
                continue
            if self.text.startswith("$(", self.index):
                self.advance(self.index + 2)
                self.scan(")")
                continue
            if ch == "`":
                self.advance(self.index + 1)
                self.scan("`")
                continue
            self.advance(self.index + 1)

    def parse_arithmetic(self):
        self.advance(self.index + 3)
        while self.index < self.length:
            if self.text.startswith("))", self.index):
                self.advance(self.index + 2)
                return
            self.advance(self.index + 1)

    def parse_heredoc_start(self):
        self.advance(self.index + 2)
        strip_tabs = False
        if self.index < self.length and self.text[self.index] == "-":
            strip_tabs = True
            self.advance(self.index + 1)
        while self.index < self.length and self.text[self.index] in " \t":
            self.advance(self.index + 1)
        parts = []
        while self.index < self.length:
            ch = self.text[self.index]
            if ch in " \t\r\n;&|()<>":
                break
            if ch == "'":
                self.advance(self.index + 1)
                while self.index < self.length and self.text[self.index] != "'":
                    parts.append(self.text[self.index])
                    self.advance(self.index + 1)
                if self.index < self.length:
                    self.advance(self.index + 1)
                continue
            if ch == '"':
                self.advance(self.index + 1)
                while self.index < self.length and self.text[self.index] != '"':
                    if self.text[self.index] == "\\" and self.index + 1 < self.length:
                        parts.append(self.text[self.index + 1])
                        self.advance(self.index + 2)
                        continue
                    parts.append(self.text[self.index])
                    self.advance(self.index + 1)
                if self.index < self.length:
                    self.advance(self.index + 1)
                continue
            if ch == "\\":
                if self.index + 1 < self.length:
                    parts.append(self.text[self.index + 1])
                    self.advance(self.index + 2)
                else:
                    self.advance(self.index + 1)
                continue
            parts.append(ch)
            self.advance(self.index + 1)
        delimiter = "".join(parts)
        if delimiter:
            self.pending.append((delimiter, strip_tabs))

    def consume_heredocs(self):
        while self.pending:
            delimiter, strip_tabs = self.pending.pop(0)
            self.consume_heredoc_body(delimiter, strip_tabs)

    def consume_heredoc_body(self, delimiter, strip_tabs):
        while self.index <= self.length:
            newline = self.text.find("\n", self.index)
            line_end = self.length if newline == -1 else newline
            raw_line = self.text[self.index:line_end]
            candidate = raw_line.lstrip("\t") if strip_tabs else raw_line
            if newline == -1:
                self.advance(self.length)
                return
            self.advance(newline + 1)
            if candidate == delimiter:
                return
            if self.index >= self.length:
                return


def check_python(text, path, add):
    stream = io.StringIO(text)
    generator = tokenize.generate_tokens(stream.readline)
    while True:
        try:
            token = next(generator)
        except StopIteration:
            return
        except (tokenize.TokenError, IndentationError, SyntaxError):
            return
        if token.type != tokenize.COMMENT:
            continue
        line = token.start[0]
        if token.start[1] == 0 and line == 1 and token.string.startswith("#!"):
            continue
        add(path, line, path_text(text, line))


def check_file(path, display, add):
    language = classify(path)
    if language is None:
        return
    try:
        text = path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return
    if language == "swift":
        SwiftScanner(text, path, lambda p, line, content: add(display, line, content)).scan_code()
    elif language == "python":
        check_python(text, path, lambda p, line, content: add(display, line, content))
    elif language == "shell":
        ShellScanner(text, path, lambda p, line, content: add(display, line, content)).scan()
    else:
        CLikeScanner(
            text,
            path,
            lambda p, line, content: add(display, line, content),
            rust=language == "rust",
        ).scan()


def git(root, args):
    return subprocess.run(
        ["git", "-C", str(root), *args],
        capture_output=True,
    )


def decode_paths(data):
    return [os.fsdecode(item) for item in data.split(b"\0") if item]


def resolve_ref(root, ref):
    candidates = [ref]
    if "/" not in ref:
        candidates.append(f"origin/{ref}")
    for candidate in candidates:
        result = git(root, ["rev-parse", "--verify", "--quiet", f"{candidate}^{{commit}}"])
        if result.returncode == 0:
            return candidate
    return None


def collect_files(root, changed_ref):
    if changed_ref is None:
        result = git(root, ["ls-files", "-z", "--cached", "--others", "--exclude-standard"])
        if result.returncode != 0:
            return None
        files = decode_paths(result.stdout)
        cleanup = lambda relative: ignored(relative)
    else:
        resolved = resolve_ref(root, changed_ref)
        if resolved is None:
            return None
        merge = git(root, ["merge-base", resolved, "HEAD"])
        if merge.returncode != 0:
            return None
        base = merge.stdout.decode().strip()
        if not base:
            return None
        diff = git(
            root,
            [
                "diff",
                "--name-only",
                "-z",
                "--diff-filter=AMRC",
                "--find-renames",
                "--find-copies",
                "--find-copies-harder",
                base,
            ],
        )
        if diff.returncode != 0:
            return None
        untracked = git(root, ["ls-files", "-z", "--others", "--exclude-standard"])
        if untracked.returncode != 0:
            return None
        files = sorted(set(decode_paths(diff.stdout) + decode_paths(untracked.stdout)))
        cleanup = lambda relative: ignored(relative) or (Path(relative).parts and Path(relative).parts[0] in LEGACY_DIRS)
    return sorted(relative for relative in files if not cleanup(relative))


def find_root():
    result = subprocess.run(
        ["git", "rev-parse", "--show-toplevel"],
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        return None
    return Path(result.stdout.strip())


def main(argv):
    changed_ref = None
    if argv:
        if len(argv) == 2 and argv[0] == "--changed":
            changed_ref = argv[1]
        else:
            print("usage: check-no-comments.py [--changed <ref>]", file=sys.stderr)
            return 2
    root = find_root()
    if root is None:
        print("check-no-comments.py: not inside a git work tree", file=sys.stderr)
        return 2
    files = collect_files(root, changed_ref)
    if files is None:
        print("check-no-comments.py: cannot resolve changed files", file=sys.stderr)
        return 2
    violations = []

    def add(display, line, content):
        violations.append((display, line, content))

    for relative in files:
        path = root / relative
        if path.is_file():
            check_file(path, relative, add)
    violations.sort(key=lambda item: (item[0], item[1]))
    for display, line, content in violations:
        print(f"{display}:{line}: {content}")
    return 1 if violations else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
