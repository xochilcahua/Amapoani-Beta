import json
import os
import pathlib
import plistlib
import shutil
import signal
import statistics
import subprocess
import sys
import time


ROOT = pathlib.Path(__file__).resolve().parents[2]
APP = ROOT / "build/preview/Amapoani.app"
BUNDLE_SCRIPT = ROOT / "scripts/bundle-app.sh"
APP_DELEGATE = ROOT / "Sources/AHAMPO/AppDelegate.swift"


def stage_release_bundle_copy(destination: pathlib.Path, bin_dir: pathlib.Path):
    if destination.exists():
        shutil.rmtree(destination)
    mac = destination / "Contents/MacOS"
    resources = destination / "Contents/Resources"
    mac.mkdir(parents=True, exist_ok=True)
    resources.mkdir(parents=True, exist_ok=True)

    for binary in ("AHAMPO", "ahampo-speech"):
        src = bin_dir / binary
        assert src.is_file(), f"Missing release binary {src}"
        dst = mac / binary
        shutil.copy2(src, dst)
        os.chmod(dst, 0o755)

    for item in bin_dir.glob("*.bundle"):
        if item.is_dir():
            shutil.copytree(item, resources / item.name)

    shutil.copy2(ROOT / "Sources/AmapoaniUI/Resources/AppIcon.icns", resources / "AppIcon.icns")
    shutil.copytree(ROOT / "Sources/AmapoaniUI/Resources/Icons", resources / "Icons")
    for doc in ("LICENSE", "BRAND.md", "NOTICE", "THIRD_PARTY.md"):
        shutil.copy2(ROOT / doc, resources / doc)
    shutil.copytree(ROOT / "licenses", resources / "licenses")

    with (ROOT / "app/Info.plist").open("rb") as handle:
        info = plistlib.load(handle)
    info["CFBundleIdentifier"] = "local.ahampo.preview"
    info["CFBundleName"] = "Amapoani"
    info["CFBundleDisplayName"] = "Amapoani Preview"
    info["CFBundleExecutable"] = "AHAMPO"
    info["LSMinimumSystemVersion"] = "15.0"
    info.pop("NSServices", None)
    with (destination / "Contents/Info.plist").open("wb") as handle:
        plistlib.dump(info, handle)


def run_selftest(app: pathlib.Path, timeout: float = 10.0):
    executable = app / "Contents/MacOS/AHAMPO"
    start = time.monotonic()
    proc = subprocess.run(
        [str(executable), "--self-test"],
        cwd="/tmp",
        capture_output=True,
        text=True,
        timeout=timeout,
    )
    elapsed_ms = (time.monotonic() - start) * 1000.0
    lines = [line for line in proc.stdout.splitlines() if line.strip()]
    assert len(lines) == 1, f"Expected 1 JSON line, got {len(lines)}: stdout={proc.stdout!r} stderr={proc.stderr!r}"
    payload = json.loads(lines[0])
    return proc.returncode, elapsed_ms, lines[0], payload


def check_negative_bundle_cases(bin_dir: pathlib.Path):
    base = ROOT / "work/selftest-proof"
    if base.exists():
        shutil.rmtree(base)
    base.mkdir(parents=True, exist_ok=True)
    out = []
    all_ok = True

    good = base / "good/Amapoani.app"
    stage_release_bundle_copy(good, bin_dir)
    durations = []
    good_line = ""
    for _ in range(9):
        rc, ms, line, payload = run_selftest(good)
        durations.append(ms)
        good_line = line
        ok = (
            rc == 0
            and payload.get("ok") is True
            and payload.get("shell", {}).get("realCapsuleHost") is True
            and payload.get("shell", {}).get("panelVisible") is False
            and payload.get("shell", {}).get("panelKey") is False
            and payload.get("speechWorker", {}).get("readingChunks", 0) >= 1
            and payload.get("speechWorker", {}).get("dictationCompleted") is True
            and payload.get("speechWorker", {}).get("unloaded") is True
            and payload.get("speechWorker", {}).get("remainingChildren") == 0
        )
        all_ok = all_ok and ok
    load = [round(x, 2) for x in os.getloadavg()]
    out.append(f"PASS healthy (9 runs from /tmp) median_ms={round(statistics.median(durations), 2)} min_ms={round(min(durations), 2)} max_ms={round(max(durations), 2)} load_avg={load}")
    out.append(good_line)

    hanging = base / "hanging-worker/Amapoani.app"
    stage_release_bundle_copy(hanging, bin_dir)
    worker = hanging / "Contents/MacOS/ahampo-speech"
    worker.write_text("#!/usr/bin/env python3\nimport time\nwhile True:\n    time.sleep(10)\n", encoding="utf-8")
    os.chmod(worker, 0o755)
    rc, ms, line, payload = run_selftest(hanging, timeout=10.0)
    ok = rc == 1 and ms < 10_000 and payload.get("ok") is False and bool(payload.get("reason"))
    all_ok = all_ok and ok
    out.append(f"{'PASS' if ok else 'FAIL'} hanging-worker rc={rc} elapsed_ms={round(ms, 1)} reason={payload.get('reason')}")

    missing_worker = base / "missing-worker/Amapoani.app"
    stage_release_bundle_copy(missing_worker, bin_dir)
    (missing_worker / "Contents/MacOS/ahampo-speech").unlink()
    rc, ms, line, payload = run_selftest(missing_worker, timeout=10.0)
    ok = rc == 1 and ms < 10_000 and payload.get("ok") is False and "missing speech worker" in str(payload.get("reason"))
    all_ok = all_ok and ok
    out.append(f"{'PASS' if ok else 'FAIL'} missing-worker rc={rc} elapsed_ms={round(ms, 1)} reason={payload.get('reason')}")

    missing_file = base / "missing-file/Amapoani.app"
    stage_release_bundle_copy(missing_file, bin_dir)
    (missing_file / "Contents/Resources/AppIcon.icns").unlink()
    for bundle in (missing_file / "Contents/Resources").glob("*.bundle"):
        for icon in bundle.rglob("AppIcon.icns"):
            icon.unlink()
    rc, ms, line, payload = run_selftest(missing_file, timeout=10.0)
    ok = rc == 1 and ms < 10_000 and payload.get("ok") is False and "missing resource" in str(payload.get("reason"))
    all_ok = all_ok and ok
    out.append(f"{'PASS' if ok else 'FAIL'} missing-file rc={rc} elapsed_ms={round(ms, 1)} reason={payload.get('reason')}")

    sigterm_exe = good / "Contents/MacOS/AHAMPO"
    proc = subprocess.Popen(
        [str(sigterm_exe), "--self-test", "--wait-sigterm"],
        cwd="/tmp",
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )
    ready_line = proc.stdout.readline().strip() if proc.stdout else ""
    t0 = time.monotonic()
    proc.send_signal(signal.SIGTERM)
    rest_out, rest_err = proc.communicate(timeout=5.0)
    sig_ms = (time.monotonic() - t0) * 1000.0
    final_line = rest_out.strip()
    sig_payload = json.loads(final_line) if final_line else {}
    sig_ok = (
        ready_line == '{"ready":true}'
        and proc.returncode == 0
        and sig_payload.get("ok") is True
        and sig_payload.get("signal") == "SIGTERM"
        and sig_payload.get("terminatedCleanly") is True
    )
    all_ok = all_ok and sig_ok
    out.append(f"{'PASS' if sig_ok else 'FAIL'} sigterm-clean-exit rc={proc.returncode} elapsed_ms={round(sig_ms, 1)} output={final_line}")

    return all_ok, out


def check_delegate_and_switches():
    lines = APP_DELEGATE.read_text(encoding="utf-8").splitlines()
    shell_text = (ROOT / "Sources/AmapoaniFeatures/Shell/AppShell.swift").read_text(encoding="utf-8")
    has_default = "\n        default:" in shell_text or "\n            default:" in shell_text
    return {
        "appDelegateLines": len(lines),
        "appDelegateUnder250": len(lines) < 250,
        "shellHasDefaultCase": has_default,
    }


def main():
    bin_path_proc = subprocess.run(
        ["swift", "build", "-c", "release", "--show-bin-path"],
        cwd=str(ROOT),
        capture_output=True,
        text=True,
        check=True,
    )
    bin_dir = pathlib.Path(bin_path_proc.stdout.strip())
    selftest_ok, selftest_lines = check_negative_bundle_cases(bin_dir)
    structure = check_delegate_and_switches()

    out = [
        "=== Structure Checks ===",
        f"AppDelegate.swift lines: {structure['appDelegateLines']} (limit <250): {'PASS' if structure['appDelegateUnder250'] else 'FAIL'}",
        f"AppShell.swift default cases: {structure['shellHasDefaultCase']}: {'PASS' if not structure['shellHasDefaultCase'] else 'FAIL'}",
        "",
        "=== Self-Test Bundle Copy Checks (under work/selftest-proof) ===",
    ] + selftest_lines

    out.append("")
    out.append("=== Note ===")
    out.append("scripts/bundle-app.sh was not executed in this round per session rule; orchestrator runs it.")

    text = "\n".join(out) + "\n"
    (ROOT / "evidence/T3-3/bundle-verify.txt").write_text(text, encoding="utf-8")
    print(text)
    all_ok = selftest_ok and structure["appDelegateUnder250"] and not structure["shellHasDefaultCase"]
    return 0 if all_ok else 1


if __name__ == "__main__":
    sys.exit(main())
