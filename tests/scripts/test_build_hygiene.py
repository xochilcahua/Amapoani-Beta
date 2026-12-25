import os
import re
import shutil
import signal
import stat
import subprocess
import tempfile
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
WORKFLOW = ROOT / ".github" / "workflows" / "checks.yml"
BUILD = ROOT / "scripts" / "build.sh"


def default_signals():
    signal.signal(signal.SIGINT, signal.SIG_DFL)
    signal.signal(signal.SIGTERM, signal.SIG_DFL)


class WorkflowTests(unittest.TestCase):
    def test_macos_and_linux_jobs_run_standard_gate_with_pinned_actions(self):
        text = WORKFLOW.read_text()
        self.assertIn("push:", text)
        self.assertIn("pull_request:", text)
        self.assertIn("runs-on: ubuntu-latest", text)
        self.assertIn("runs-on: macos-15", text)
        self.assertNotIn("github.event_name == 'workflow_dispatch'", text)
        self.assertIn("swift --version", text)
        self.assertIn("xcode-select", text)
        self.assertIn("Xcode", text)
        self.assertIn("swift build", text)
        self.assertIn("swift test", text)
        self.assertIn("github.event.before", text)
        self.assertIn("github.event_name", text)
        self.assertIn("HEAD~1", text)
        self.assertIn("^0+$", text)
        self.assertIn("ref=main", text)
        self.assertIn('python3 scripts/check-no-comments.py --changed "$ref"', text)
        self.assertIn("python3 -m unittest discover -s tests/scripts", text)
        self.assertIn(
            "python3 -B -m unittest discover -s tests/acceptance -p 'test_*.py'",
            text,
        )
        uses = re.findall(r"uses:\s*([^\s]+)", text)
        self.assertTrue(uses)
        for ref in uses:
            self.assertRegex(
                ref,
                r"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+@[0-9a-f]{40}$",
                ref,
            )


class RepositoryHygieneTests(unittest.TestCase):
    def test_dead_microphone_mapping_script_is_deleted(self):
        self.assertFalse((ROOT / "scripts" / "map-microphone-key.sh").exists())


class BuildTrapTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        (self.root / "scripts").mkdir()
        shutil.copy2(BUILD, self.root / "scripts" / "build.sh")
        (self.root / "scripts" / "install-build.py").write_text(
            "import sys\nsys.exit(0)\n"
        )
        for relative in (
            "app/Resources/VoiceSamples/sample.wav",
            "app/Resources/Icons/icon.png",
            "app/Resources/AppIcon.icns",
        ):
            path = self.root / relative
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(b"x")
        plist = """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
<key>CFBundleIdentifier</key><string>local.ahampo.capsule</string>
<key>CFBundleDisplayName</key><string>Amapoani</string>
<key>NSServices</key><array/>
</dict>
</plist>
"""
        (self.root / "app" / "Info.plist").write_text(plist)
        for relative in (
            "work/runtime/whisper/build/bin/libwhisper.dylib",
            "work/runtime/whisper/build/bin/libggml.dylib",
            "work/runtime/sherpa/lib/libsherpa-onnx-c-api.dylib",
            "work/runtime/sherpa/lib/libonnxruntime.dylib",
        ):
            path = self.root / relative
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(b"x")
        self.executable("cargo", "#!/bin/bash\nexit 0\n")
        self.executable("codesign", "#!/bin/bash\nexit 0\n")
        self.executable("swiftc", "#!/bin/bash\nexit 0\n")
        self.executable(
            "clang++",
            """#!/bin/bash
mode="${STUB_CLANG_MODE:-ok}"
if [[ "$mode" == "fail" ]]; then
    exit 1
fi
if [[ "$mode" == "pause" ]]; then
    touch "$STUB_READY"
    sleep 60
fi
exit 0
""",
        )
        self.env = os.environ.copy()
        self.env["PATH"] = f"{self.bin}:{self.env['PATH']}"
        self.env["AMAPOANI_OUTPUT_DIR"] = str(self.root / "build" / "out")
        self.output_path = self.root / "build-output.log"
        self.keep = self.root / "work" / "amapoani-build.keep"
        self.keep.mkdir(parents=True, exist_ok=True)
        (self.keep / "sentinel").write_text("keep")

    def tearDown(self):
        self.tmp.cleanup()

    def executable(self, name, content):
        path = self.bin / name
        path.write_text(content)
        path.chmod(path.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)

    def staging_dirs(self):
        work = self.root / "work"
        return sorted(
            path
            for path in work.glob("amapoani-build.*")
            if path.name != "amapoani-build.keep"
        )

    def staging_files(self):
        files = []
        for directory in self.staging_dirs():
            for path in sorted(directory.rglob("*")):
                files.append(str(path.relative_to(self.root)))
        return files

    def describe(self, label, elapsed, exit_code, output_path, timed_out=False):
        try:
            output = output_path.read_text(errors="replace")
        except OSError:
            output = ""
        timeout = " timeout" if timed_out else ""
        return (
            f"{label}: elapsed={elapsed:.2f}s exit={exit_code}{timeout} "
            f"staging_files={self.staging_files()}\n"
            f"--- script output ---\n{output}--- end script output ---"
        )

    def run_build(self, mode):
        env = self.env.copy()
        env["STUB_CLANG_MODE"] = mode
        started = time.monotonic()
        timed_out = False
        with self.output_path.open("w") as output:
            try:
                result = subprocess.run(
                    ["/bin/bash", str(self.root / "scripts" / "build.sh")],
                    cwd=self.root,
                    env=env,
                    stdout=output,
                    stderr=subprocess.STDOUT,
                    timeout=60,
                    preexec_fn=default_signals,
                )
                exit_code = result.returncode
            except subprocess.TimeoutExpired:
                exit_code = None
                timed_out = True
        elapsed = time.monotonic() - started
        return exit_code, elapsed, timed_out

    def assert_only_own_stage_removed(self, message):
        self.assertEqual(self.staging_dirs(), [], message)
        self.assertTrue((self.keep / "sentinel").exists(), message)

    def test_success_removes_staging_folder(self):
        exit_code, elapsed, timed_out = self.run_build("ok")
        message = self.describe(
            "success", elapsed, exit_code, self.output_path, timed_out
        )
        self.assertFalse(timed_out, message)
        self.assertEqual(exit_code, 0, message)
        self.assert_only_own_stage_removed(message)

    def test_failure_removes_staging_folder(self):
        exit_code, elapsed, timed_out = self.run_build("fail")
        message = self.describe(
            "failure", elapsed, exit_code, self.output_path, timed_out
        )
        self.assertFalse(timed_out, message)
        self.assertNotEqual(exit_code, 0, message)
        self.assert_only_own_stage_removed(message)

    def assert_interrupt_cleanup(self, sig):
        ready = self.root / f"ready-{sig.value}"
        output_path = self.root / f"build-output-{sig.value}.log"
        env = self.env.copy()
        env["STUB_CLANG_MODE"] = "pause"
        env["STUB_READY"] = str(ready)
        started = time.monotonic()
        with output_path.open("w") as output:
            proc = subprocess.Popen(
                ["/bin/bash", str(self.root / "scripts" / "build.sh")],
                cwd=self.root,
                env=env,
                stdout=output,
                stderr=subprocess.STDOUT,
                start_new_session=True,
                preexec_fn=default_signals,
            )
            deadline = time.monotonic() + 60
            while time.monotonic() < deadline and not ready.exists():
                time.sleep(0.05)
            reached = ready.exists()
            timed_out = False
            if reached:
                os.killpg(proc.pid, sig)
                try:
                    proc.wait(timeout=60)
                except subprocess.TimeoutExpired:
                    timed_out = True
                    os.killpg(proc.pid, signal.SIGKILL)
                    proc.wait()
            else:
                os.killpg(proc.pid, signal.SIGKILL)
                proc.wait()
        elapsed = time.monotonic() - started
        if not reached:
            self.fail(
                self.describe(
                    f"interrupt-ready-{sig.name}",
                    elapsed,
                    proc.returncode,
                    output_path,
                )
            )
        message = self.describe(
            f"interrupt-{sig.name}",
            elapsed,
            proc.returncode,
            output_path,
            timed_out,
        )
        self.assertFalse(timed_out, message)
        self.assertNotEqual(proc.returncode, 0, message)
        self.assert_only_own_stage_removed(message)

    def test_sigint_removes_staging_folder(self):
        self.assert_interrupt_cleanup(signal.SIGINT)

    def test_sigterm_removes_staging_folder(self):
        self.assert_interrupt_cleanup(signal.SIGTERM)

    def test_ignored_sigint_in_parent_removes_staging_folder(self):
        previous = signal.getsignal(signal.SIGINT)
        signal.signal(signal.SIGINT, signal.SIG_IGN)
        try:
            self.assert_interrupt_cleanup(signal.SIGINT)
        finally:
            signal.signal(signal.SIGINT, previous)


if __name__ == "__main__":
    unittest.main()
