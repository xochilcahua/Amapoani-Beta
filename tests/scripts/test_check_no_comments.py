import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CHECKER = ROOT / "scripts" / "check-no-comments.py"


class CheckerCase(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.repo = Path(self.tmp.name)
        self.git("init", "-b", "main")
        self.git("config", "user.email", "checker@example.invalid")
        self.git("config", "user.name", "Checker Tests")

    def tearDown(self):
        self.tmp.cleanup()

    def git(self, *args):
        return subprocess.run(
            ["git", "-C", str(self.repo), *args],
            check=True,
            capture_output=True,
            text=True,
        )

    def write(self, relative, content):
        path = self.repo / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content)
        return path

    def commit(self, message):
        self.git("add", "-A")
        self.git("commit", "-m", message)

    def run_checker(self, *args):
        return subprocess.run(
            [sys.executable, str(CHECKER), *args],
            cwd=self.repo,
            capture_output=True,
            text=True,
        )

    def parse(self, result):
        entries = []
        for line in result.stdout.splitlines():
            match = re.match(r"^(.+):(\d+): (.*)$", line)
            self.assertIsNotNone(match, line)
            entries.append((match.group(1), int(match.group(2)), match.group(3)))
        return entries


class SwiftCommentTests(CheckerCase):
    def test_ignores_strings_attributes_and_preprocessor_directives(self):
        self.write(
            "Sources/Example.swift",
            '''@MainActor
final class Example {
    let url = "https://example.com/path"
    let raw = #"// not a comment /* nor this */"#
    let rawMulti = #"""
    // raw multiline text
    """#
    let multi = """
    // still a string
    /* still a string */
    """
    let interpolated = "value: \\(name) // literal"
    #if DEBUG
    #selector(Example.run)
    #endif
}
''',
        )
        result = self.run_checker()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(result.stdout, "")

    def test_flags_line_doc_and_block_comments_with_locations(self):
        self.write(
            "Sources/Bad.swift",
            """let a = 1 // line comment
/// doc comment
let b = 2 /* block comment */
let c = 3
""",
        )
        result = self.run_checker()
        self.assertEqual(result.returncode, 1)
        entries = self.parse(result)
        self.assertEqual([(path, line) for path, line, _ in entries], [
            ("Sources/Bad.swift", 1),
            ("Sources/Bad.swift", 2),
            ("Sources/Bad.swift", 3),
        ])
        self.assertIn("// line comment", entries[0][2])
        self.assertIn("/// doc comment", entries[1][2])
        self.assertIn("/* block comment */", entries[2][2])

    def test_nested_block_comments_end_only_at_matching_close(self):
        self.write(
            "Sources/Nested.swift",
            """let a = 1 /* outer /* inner */ // still outer */
let b = 2 // second
""",
        )
        result = self.run_checker()
        self.assertEqual(result.returncode, 1)
        entries = self.parse(result)
        self.assertEqual([(path, line) for path, line, _ in entries], [
            ("Sources/Nested.swift", 1),
            ("Sources/Nested.swift", 2),
        ])

    def test_extended_regex_literals_ignore_comment_markers(self):
        self.write(
            "Sources/Regex.swift",
            """let u = #/https://example.com/#
let r = #/[/*]/#
let deep = ##/https://example.com/##
let multi = #/
// inside regex
/* inside regex
https://example.com/
/#
let end = 1 // real comment
""",
        )
        result = self.run_checker()
        self.assertEqual(result.returncode, 1)
        entries = self.parse(result)
        self.assertEqual([(path, line) for path, line, _ in entries], [
            ("Sources/Regex.swift", 9),
        ])

    def test_bare_regex_literals_in_expression_positions_ignore_quotes_and_comment_markers(self):
        self.write(
            "Sources/BareRegex.swift",
            r'''let openQuote = /"/
let escapedMarker = /\/*/
let grouped = (/open/)
let list = [/open/]
let chosen = flag ? /yes/ : /no/
/atStart/
func check() -> Bool { return /x/ != nil }
let end = 1 // real comment
''',
        )
        result = self.run_checker()
        self.assertEqual(result.returncode, 1)
        entries = self.parse(result)
        self.assertEqual([(path, line) for path, line, _ in entries], [
            ("Sources/BareRegex.swift", 8),
        ])

    def test_division_is_not_a_bare_regex(self):
        self.write(
            "Sources/Division.swift",
            """let first = a / b / c
let second = (a + b)/c
let third = x/2 // real comment
""",
        )
        result = self.run_checker()
        self.assertEqual(result.returncode, 1)
        entries = self.parse(result)
        self.assertEqual([(path, line) for path, line, _ in entries], [
            ("Sources/Division.swift", 3),
        ])

    def test_unterminated_single_line_strings_and_regex_do_not_hide_comments(self):
        self.write(
            "Sources/Open.swift",
            '''let text = "open
let a = 1 // after string
let pattern = /open
let b = 2 // after regex
''',
        )
        result = self.run_checker()
        self.assertEqual(result.returncode, 1)
        entries = self.parse(result)
        self.assertEqual([(path, line) for path, line, _ in entries], [
            ("Sources/Open.swift", 2),
            ("Sources/Open.swift", 4),
        ])

    def test_string_interpolation_scans_nested_strings_and_comments(self):
        self.write(
            "Sources/Interpolation.swift",
            '''let ok = "\\(flag ? "//" : "/*")"
let ok2 = "\\(call("http://example.com"))"
let bad = "\\(value /* planted in interpolation */)"
''',
        )
        result = self.run_checker()
        self.assertEqual(result.returncode, 1)
        entries = self.parse(result)
        self.assertEqual([(path, line) for path, line, _ in entries], [
            ("Sources/Interpolation.swift", 3),
        ])


class PythonCommentTests(CheckerCase):
    def test_docstrings_and_hash_strings_are_allowed(self):
        self.write(
            "tools/clean.py",
            '''#!/usr/bin/env python3
"""Docstring with # and // and /* markers."""
text = "# not a comment\\n/* still a string */"
url = "https://example.com/#fragment"
value = 2
''',
        )
        result = self.run_checker()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(result.stdout, "")

    def test_flags_python_comment_and_not_shebang(self):
        self.write(
            "tools/dirty.py",
            """#!/usr/bin/env python3
""" + '''value = 1
value += 1  # planted comment
''',
        )
        result = self.run_checker()
        self.assertEqual(result.returncode, 1)
        entries = self.parse(result)
        self.assertEqual([(path, line) for path, line, _ in entries], [
            ("tools/dirty.py", 3),
        ])

    def test_shebang_not_on_first_line_is_a_comment(self):
        self.write(
            "tools/late.py",
            """value = 1
#!/usr/bin/env python3
""",
        )
        result = self.run_checker()
        self.assertEqual(result.returncode, 1)
        entries = self.parse(result)
        self.assertEqual([(path, line) for path, line, _ in entries], [
            ("tools/late.py", 2),
        ])


class ShellCommentTests(CheckerCase):
    def test_ignores_quotes_heredocs_parameters_and_embedded_hashes(self):
        content = """#!/bin/bash
url="https://example.com/#anchor"
single='# not a comment'
double="x # y"
n=$#
stripped=${x#prefix}
trimmed=${x##*/}
alternate=${y:-"#"}
param_space=${y# #}
word=foo#bar
escaped=\\#word
cat <<'EOF'
# not a comment in heredoc
" # still heredoc
EOF
cat <<-INDENT
\t# not a comment in tab heredoc
\tINDENT
cat <<OTHER
# not a comment in unquoted heredoc
OTHER
cat <<< "# here string"
printf '%s\\n' "$(printf '%s' '#')"
"""
        self.write("scripts/clean.sh", content)
        result = self.run_checker()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(result.stdout, "")

    def test_flags_shell_comments_but_not_shebang(self):
        content = """#!/bin/bash
set -euo pipefail
echo ok # first real comment
true; # second real comment
printf '%s\\n' "$x" # third real comment
"""
        self.write("scripts/dirty.sh", content)
        result = self.run_checker()
        self.assertEqual(result.returncode, 1)
        entries = self.parse(result)
        self.assertEqual([(path, line) for path, line, _ in entries], [
            ("scripts/dirty.sh", 3),
            ("scripts/dirty.sh", 4),
            ("scripts/dirty.sh", 5),
        ])

    def test_shebang_not_on_first_line_is_a_comment(self):
        self.write(
            "scripts/late.sh",
            """echo before
#!/bin/bash
""",
        )
        result = self.run_checker()
        self.assertEqual(result.returncode, 1)
        entries = self.parse(result)
        self.assertEqual([(path, line) for path, line, _ in entries], [
            ("scripts/late.sh", 2),
        ])

    def test_extensionless_script_uses_its_shebang(self):
        self.write(
            "scripts/tool",
            """#!/usr/bin/env python3
value = 1  # planted
""",
        )
        result = self.run_checker()
        self.assertEqual(result.returncode, 1)
        entries = self.parse(result)
        self.assertEqual([(path, line) for path, line, _ in entries], [
            ("scripts/tool", 2),
        ])

    def test_ansi_c_quotes_handle_backslash_escapes(self):
        self.write(
            "scripts/ansi.sh",
            r"""x=$'it\'s'
# real comment
y=$'it\'s # text'
""",
        )
        result = self.run_checker()
        self.assertEqual(result.returncode, 1)
        entries = self.parse(result)
        self.assertEqual([(path, line) for path, line, _ in entries], [
            ("scripts/ansi.sh", 2),
        ])

    def test_double_quoted_parameter_expansion_handles_inner_quotes(self):
        self.write(
            "scripts/param.sh",
            '''#!/bin/bash
echo "${x:-" # not "}"
echo "${x:-" # not "}" # real comment
''',
        )
        result = self.run_checker()
        self.assertEqual(result.returncode, 1)
        entries = self.parse(result)
        self.assertEqual([(path, line) for path, line, _ in entries], [
            ("scripts/param.sh", 3),
        ])


class ManifestAndLanguageTests(CheckerCase):
    def test_tools_version_is_allowed_only_on_first_line_of_package_manifest(self):
        self.write(
            "Package.swift",
            """// swift-tools-version: 6.2
import PackageDescription
let package = Package(name: "Example")
""",
        )
        result = self.run_checker()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(result.stdout, "")

    def test_tools_version_rule_is_narrow(self):
        self.write(
            "Package.swift",
            """import PackageDescription
// swift-tools-version: 6.2
""",
        )
        result = self.run_checker()
        self.assertEqual(result.returncode, 1)
        self.assertEqual([line for _, line, _ in self.parse(result)], [2])

    def test_tools_version_marker_in_other_files_is_a_comment(self):
        self.write(
            "Sources/NotManifest.swift",
            """// swift-tools-version: 6.2
let value = 1
""",
        )
        result = self.run_checker()
        self.assertEqual(result.returncode, 1)
        self.assertEqual([line for _, line, _ in self.parse(result)], [1])

    def test_c_and_rust_comment_kinds(self):
        self.write(
            "legacy/example.cpp",
            """#include <stdio.h>
const char *url = "https://example.com";
// planted line
int x = 1; /* planted block */
""",
        )
        self.write(
            "legacy/example.rs",
            '''let raw = r#"// not a comment"#;
// planted rust line
/* outer /* inner */ still */ let y = 2;
''',
        )
        result = self.run_checker()
        self.assertEqual(result.returncode, 1)
        entries = self.parse(result)
        lines = [(path, line) for path, line, _ in entries]
        self.assertIn(("legacy/example.cpp", 3), lines)
        self.assertIn(("legacy/example.cpp", 4), lines)
        self.assertIn(("legacy/example.rs", 2), lines)
        self.assertIn(("legacy/example.rs", 3), lines)
        self.assertNotIn(("legacy/example.rs", 1), lines)


class ModeAndExitCodeTests(CheckerCase):
    def test_full_mode_ignores_build_folders_and_checks_legacy_sources(self):
        self.write("app/Legacy.swift", "let value = 1 // old comment\n")
        for path in (
            "work/scratch.swift",
            "build/generated.py",
            ".build/checkout.sh",
            ".worktrees/copy/Code.swift",
        ):
            self.write(path, "x = 1 # ignored comment\n")
        self.write(".gitignore", "")
        result = self.run_checker()
        self.assertEqual(result.returncode, 1)
        entries = self.parse(result)
        self.assertEqual([(path, line) for path, line, _ in entries], [
            ("app/Legacy.swift", 1),
        ])

    def test_changed_mode_uses_merge_base_and_skips_legacy_directories(self):
        self.write("Sources/old.swift", "let old = 1 // preexisting comment\n")
        self.write("Sources/stable.swift", "let stable = 1\n")
        self.write("app/Legacy.swift", "let legacy = 1 // preexisting\n")
        self.commit("base")
        self.git("checkout", "-b", "feature")
        self.write("Sources/stable.swift", "let stable = 1 // changed comment\n")
        self.write("app/Legacy.swift", "let legacy = 1 // changed legacy\n")
        self.commit("feature change")
        self.git("checkout", "main")
        self.write("Sources/mainOnly.swift", "let mainOnly = 1 // only on main\n")
        self.commit("main change")
        self.git("checkout", "feature")
        self.write("Sources/untracked.py", "value = 1  # untracked comment\n")
        self.write("app/NewLegacy.swift", "let newLegacy = 1 // skipped\n")
        result = self.run_checker("--changed", "main")
        self.assertEqual(result.returncode, 1)
        entries = self.parse(result)
        self.assertEqual([(path, line) for path, line, _ in entries], [
            ("Sources/stable.swift", 1),
            ("Sources/untracked.py", 1),
        ])

    def test_changed_mode_checks_renamed_file_new_path(self):
        original = "".join(f"let value{n} = {n}\n" for n in range(1, 6))
        self.write("Sources/old.swift", original)
        self.commit("base")
        self.git("checkout", "-b", "feature")
        self.git("mv", "Sources/old.swift", "Sources/new.swift")
        self.write("Sources/new.swift", original + "// renamed comment\n")
        self.commit("rename")
        result = self.run_checker("--changed", "main")
        self.assertEqual(result.returncode, 1)
        entries = self.parse(result)
        self.assertEqual([(path, line) for path, line, _ in entries], [
            ("Sources/new.swift", 6),
        ])

    def test_changed_mode_checks_copied_file_new_path(self):
        original = "".join(f"let value{n} = {n}\n" for n in range(1, 6))
        self.write("Sources/source.swift", original)
        self.commit("base")
        self.git("checkout", "-b", "feature")
        self.write("Sources/copy.swift", original + "// copied comment\n")
        self.commit("copy")
        result = self.run_checker("--changed", "main")
        self.assertEqual(result.returncode, 1)
        entries = self.parse(result)
        self.assertEqual([(path, line) for path, line, _ in entries], [
            ("Sources/copy.swift", 6),
        ])

    def test_changed_mode_is_clean_when_only_clean_or_legacy_files_change(self):
        self.write("Sources/stable.swift", "let stable = 1\n")
        self.write("app/Legacy.swift", "let legacy = 1\n")
        self.commit("base")
        self.git("checkout", "-b", "feature")
        self.write("Sources/stable.swift", "let stable = 2\n")
        self.write("app/Legacy.swift", "let legacy = 2 // ignored legacy\n")
        self.write("core/lib.rs", "// ignored core\n")
        self.write("speech/worker.cpp", "// ignored speech\n")
        result = self.run_checker("--changed", "main")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(result.stdout, "")

    def test_usage_errors_exit_two(self):
        self.write("Sources/clean.swift", "let value = 1\n")
        self.commit("base")
        for args in (
            ("--unknown",),
            ("--changed",),
            ("--changed", "missing-ref"),
        ):
            with self.subTest(args=args):
                result = self.run_checker(*args)
                self.assertEqual(result.returncode, 2, result.stdout + result.stderr)

    def test_clean_full_mode_exits_zero(self):
        self.write("Sources/clean.swift", "let value = 1\n")
        self.write("notes.md", "// markdown is documentation\n# heading\n")
        result = self.run_checker()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(result.stdout, "")


if __name__ == "__main__":
    unittest.main()
