"""Both worker systems must give the same verdict for every listed command.

The two matchers below model the documented behaviour of OpenCode (last matching
glob wins) and agy (deny, then ask, then allow; token prefix or per-token regex).
"""
import contextlib
import importlib.util
import io
import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from importlib.machinery import SourceFileLoader
from unittest import mock

sys.dont_write_bytecode = True
SCRIPTS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "scripts")
SCRIPTS = os.path.abspath(SCRIPTS)


def load_script(name):
    loader = SourceFileLoader(name.replace("-", "_"), os.path.join(SCRIPTS, name))
    module = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
    with mock.patch.object(sys, "argv", [name, "nothing"]):
        loader.exec_module(module)
    return module


def segments(line):
    inner = [m[0] or m[1] for m in re.findall(r"\$\(([^()]*)\)|`([^`]*)`", line)]
    parts = [s.strip() for s in re.split(r"&&|\|\||;|\||&|\n", line) if s.strip()]
    return parts + [s for chunk in inner for s in segments(chunk)]


def strictest(verdicts):
    return min(verdicts, key=["deny", "ask", "allow"].index)


def glob(pattern, text):
    return re.fullmatch(".*".join(map(re.escape, pattern.split("*"))), text, re.S) is not None


def opencode_verdict(rules, action, resource):
    verdict = "ask"
    for rule in rules:
        if rule["action"] in (action, "*") and glob(rule["resource"], resource):
            verdict = rule["effect"]
    return verdict


def agy_matches(rule, command):
    kind, target = re.fullmatch(r"(\w+)\((.*)\)", rule, re.S).groups()
    if kind != "command":
        return False
    words = command.split()
    if target.startswith("regex:"):
        parts = target[len("regex:"):].split()
        return len(words) >= len(parts) and all(re.fullmatch(p, w) for p, w in zip(parts, words))
    parts = target.split()
    return words[:len(parts)] == parts


def agy_verdict(settings, command):
    for effect in ("deny", "ask", "allow"):
        if any(agy_matches(r, command) for r in settings["permissions"].get(effect, [])):
            return effect
    return "ask"


SAMPLES = {
    "git status": "allow",
    "git diff --stat HEAD": "allow",
    "python3 -m unittest discover -s tests/scripts": "allow",
    "swift test --filter ReadingTests": "allow",
    "codesign --verify --deep App.app": "allow",
    "find . -name x.py": "allow",
    "git commit -m message": "allow",
    "git push": "deny",
    "git push origin main": "deny",
    "gh pr create": "deny",
    "sudo ls": "deny",
    "security find-identity": "deny",
    "open .": "deny",
    "osascript -e beep": "deny",
    "opencode api GET /x": "deny",
    "codesign --sign - App.app": "deny",
    "codesign -s - App.app": "deny",
    "codesign --force --sign - App.app": "deny",
    "find . -delete": "deny",
    "find a b -type f -name x -delete": "deny",
    "find . -exec rm {} +": "deny",
    "find . -name x -execdir rm x +": "deny",
    "find . -ok rm x +": "deny",
    "git status && git push": "deny",
    "ls & git push": "deny",
    "ls $(git push)": "deny",
    "ls `git push`": "deny",
    "ls | sudo tee x": "deny",
    "git status; gh auth status": "deny",
    "git status && git diff": "allow",
    "curl https://example.com": "ask",
    "git reset --hard": "ask",
    "git status && rm -rf build": "ask",
    "openssl version": "ask",
}

ALLOWED = ("ls", "pwd", "cat", "head", "tail", "wc", "grep", "rg", "sort", "uniq", "cut", "diff", "mkdir", "cp", "echo",
           "true", "cd", "find", "sed", "file", "stat", "test", "[", "sleep", "which", "basename", "dirname", "tr", "cmp",
           "jq", "du", "df", "printf", "touch", "date", "git status", "git diff", "git log", "git show", "git add",
           "git commit", "git rev-parse", "git ls-files", "git blame", "git merge-base", "git branch --show-current",
           "git restore --staged", "git revert", "swift build", "swift test", "swift package", "swiftc", "python3",
           "bash scripts/build.sh", "bash scripts/package-dmg.sh", "codesign --verify", "afconvert", "shasum",
           f"python3 {SCRIPTS}/jobs.py", "python3 scripts/jobs.py")
DENIED = ("git push", "gh", "sudo", "opencode", "security", "osascript", "open", "find * -delete", "find * -exec",
          "find * -execdir", "find * -ok")
ADDED = ("codesign --sign", "codesign -s", "codesign --force")


def expected_today():
    r = [("*", "*", "deny")]
    r += [(a, "*", "allow") for a in ("read", "edit", "write", "patch", "glob", "grep", "list", "todowrite")]
    r += [("read", p, "deny") for p in ("*.env", "*.env.*")]
    r += [("shell", "*", "ask")]
    for effect, commands in (("allow", ALLOWED), ("deny", DENIED)):
        for c in commands:
            r += [("shell", c, effect), ("shell", c + " *", effect)]
    return [dict(action=a, resource=p, effect=e) for a, p, e in r]


class Translations(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.oc = load_script_quietly("oc-task")
        cls.agy = load_script_quietly("agy-task")
        cls.tree = tempfile.TemporaryDirectory()
        cls.addClassCleanup(cls.tree.cleanup)

    def test_same_verdict_for_samples(self):
        rules, settings = self.oc.rules(), self.agy.settings(self.tree.name)
        for line, expected in SAMPLES.items():
            with self.subTest(line):
                self.assertEqual(strictest(opencode_verdict(rules, "shell", s) for s in segments(line)), expected)
                self.assertEqual(strictest(agy_verdict(settings, s) for s in segments(line)), expected)

    def test_every_listed_command_agrees(self):
        rules, settings = self.oc.rules(), self.agy.settings(self.tree.name)
        for effect, commands in (("allow", ALLOWED), ("deny", DENIED + ADDED)):
            for command in commands:
                line = command.replace("*", "some/dir")
                with self.subTest(line):
                    self.assertEqual(opencode_verdict(rules, "shell", line), effect)
                    self.assertEqual(agy_verdict(settings, line), effect)

    def test_long_find_command_is_denied_by_both(self):
        rules, settings = self.oc.rules(), self.agy.settings(self.tree.name)
        command = "find . " + " ".join(f"x{i}" for i in range(30)) + " -delete"
        self.assertEqual(opencode_verdict(rules, "shell", command), "deny")
        self.assertEqual(agy_verdict(settings, command), "deny")

    def test_opencode_rules_are_todays_plus_signing_denials(self):
        rules = self.oc.rules()
        added = [dict(action="shell", resource=r, effect="deny") for c in ADDED for r in (c, c + " *")]
        for rule in added:
            self.assertIn(rule, rules)
        self.assertEqual([r for r in rules if r not in added], expected_today())
        first_denial = next(i for i, r in enumerate(rules) if r["action"] == "shell" and r["effect"] == "deny")
        self.assertTrue(all(r["effect"] == "deny" for r in rules[first_denial:]))

    def test_shared_file_is_the_only_source(self):
        with open(os.path.join(SCRIPTS, "agent-rules.json")) as f:
            shared = json.load(f)
        with open(os.path.join(SCRIPTS, "oc-task.json")) as f:
            self.assertNotIn("allow_commands", json.load(f))
        changed = dict(shared, allow_commands=["only-this"], deny_commands=["not-this"])
        for module, verdict in ((self.oc, lambda c: opencode_verdict(self.oc.rules(), "shell", c)),
                                (self.agy, lambda c: agy_verdict(self.agy.settings(self.tree.name), c))):
            with mock.patch.object(module, "shared_rules", lambda: changed):
                self.assertEqual([verdict(c) for c in ("only-this", "not-this", "ls")], ["allow", "deny", "ask"])

    def test_env_files_cannot_be_read(self):
        with tempfile.TemporaryDirectory() as tree:
            os.makedirs(os.path.join(tree, "sub"))
            for name in (".env", "sub/prod.env", "sub/.env.local", "sub/environment.py"):
                open(os.path.join(tree, name), "w").close()
            denied = self.agy.settings(tree)["permissions"]["deny"]
            real = os.path.realpath(tree)
            reads = sorted(r for r in denied if r.startswith("read_file("))
            self.assertEqual(reads, sorted(f"read_file({real}/{n})" for n in (".env", "sub/prod.env", "sub/.env.local")))
        for path in (".env", "a/prod.env", "a/.env.local"):
            self.assertEqual(opencode_verdict(self.oc.rules(), "read", path), "deny")


def load_script_quietly(name):
    with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
        try:
            return load_script(name)
        except SystemExit:
            raise AssertionError(f"{name} runs its command line when imported")


class AgyRun(unittest.TestCase):
    def setUp(self):
        self.agy = load_script_quietly("agy-task")
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.tree = directory.name
        self.brief = os.path.join(self.tree, "brief.md")
        with open(self.brief, "w") as f:
            f.write("Say hello.")

    def run_task(self, reply, returncode=0, model="gemini-helium-medium", extra=()):
        done = subprocess.CompletedProcess([], returncode, stdout=reply, stderr="notice\n")
        out = io.StringIO()
        with mock.patch.object(self.agy.subprocess, "run", return_value=done) as run, \
                contextlib.redirect_stdout(out), contextlib.redirect_stderr(out):
            try:
                code = self.agy.main(["run", model, self.tree, self.brief, *extra])
            except SystemExit as e:
                code = e.code
        return code, out.getvalue(), run

    def reply(self, steps=(), **extra):
        result = dict(conversation_id="c-1", status="SUCCESS", response="hello", **extra)
        events = [dict(event="init", conversation_id="c-1", init={})]
        events += [dict(event="step_update", step_update=s) for s in steps]
        return "\n".join(map(json.dumps, events + [dict(event="result", result=result)])) + "\n"

    def test_call_is_safe(self):
        code, out, run = self.run_task(self.reply(), extra=("--conversation", "c-0", "--timeout", "3m"))
        self.assertEqual(code, 0)
        argv, kwargs = run.call_args.args[0], run.call_args.kwargs
        self.assertEqual(argv[0], os.path.expanduser("~/.gemini/bin/agy"))
        self.assertNotIn("--dangerously-skip-permissions", argv)
        for flag, value in (("-p", "Say hello."), ("--model", "gemini-helium-medium"), ("--output-format", "stream-json"),
                            ("--print-timeout", "3m"), ("--conversation", "c-0"), ("--mode", "accept-edits")):
            self.assertEqual(argv[argv.index(flag) + 1], value)
        self.assertEqual(kwargs["stdin"], subprocess.DEVNULL)
        self.assertEqual(kwargs["cwd"], os.path.realpath(self.tree))
        settings = json.loads(argv[argv.index("--settings") + 1])
        self.assertEqual(settings["toolPermission"], "request-review")
        self.assertFalse(settings["allowNonWorkspaceAccess"])
        self.assertIn("hello", out)
        self.assertIn("c-1", out)

    def test_denied_action_fails_and_is_printed(self):
        code, out, _ = self.run_task(self.reply(denied_actions=[{"action": "command", "target": "git push"}]))
        self.assertNotEqual(code, 0)
        self.assertIn("git push", out)

    def test_deny_rule_refusal_fails_although_agy_does_not_list_it(self):
        refused = dict(step_index=2, state="ERROR", step_type="tool", tool_name="run_command", tool_info=dict(
            parameters=dict(CommandLine="git push nowhere main"),
            error=dict(type="TOOL_ERROR", message="permission check failed: Matches user-configured deny rule.")))
        code, out, _ = self.run_task(self.reply(steps=[refused]))
        self.assertEqual(code, 2)
        self.assertIn("denied_actions: 1", out)
        self.assertIn("git push nowhere main", out)

    def test_ordinary_tool_error_is_not_a_denial(self):
        failed = dict(step_index=2, state="ERROR", step_type="tool", tool_name="read_file",
                      tool_info=dict(error=dict(type="TOOL_ERROR", message="file not found")))
        self.assertEqual(self.run_task(self.reply(steps=[failed]))[0], 0)

    def test_failed_calls_fail(self):
        for reply, returncode in ((self.reply(), 1), ("", 0), ("not json", 0),
                                  (self.reply().replace("SUCCESS", "ERROR"), 0),
                                  (self.reply().replace("SUCCESS", "TIMEOUT"), 0),
                                  (self.reply() + "not json\n", 0)):
            with self.subTest(reply=reply, returncode=returncode):
                self.assertNotEqual(self.run_task(reply, returncode)[0], 0)

    def test_only_three_models(self):
        for model in ("gemini-helium-medium", "gemini-helium-high", "gemini-4-neon-medium"):
            self.assertEqual(self.run_task(self.reply(), model=model)[0], 0)
        for model in ("gemini-helium-xhigh", "gemini-4-neon-high", "claude-opus-5-5-high"):
            code, _, run = self.run_task(self.reply(), model=model)
            self.assertNotEqual(code, 0)
            run.assert_not_called()


if __name__ == "__main__":
    unittest.main()
