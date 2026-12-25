#!/usr/bin/env python3
import os
import statistics
import struct
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def find_worker():
    candidates = []
    override = os.environ.get("AMAPOANI_SPEECH_WORKER")
    if override:
        candidates.append(Path(override))
    for configuration, product in (("release", "Release"), ("debug", "Debug")):
        candidates.append(ROOT / ".build" / configuration / "ahampo-speech")
        candidates.append(ROOT / ".build" / "out" / "Products" / product / "ahampo-speech")
    seen = set()
    for candidate in candidates:
        if candidate in seen:
            continue
        seen.add(candidate)
        if candidate.is_file() and os.access(candidate, os.X_OK):
            return candidate
    raise SystemExit("no ahampo-speech executable found")


def find_models():
    root = Path(os.environ.get("AMAPOANI_SPEECH_MODELS", ROOT / "work" / "bakeoff")).resolve()
    kokoro = None
    for candidate in (root, root / "Models", root / "home" / ".cache" / "fluidaudio" / "Models"):
        if (candidate / "kokoro-82m-coreml" / "ANE-v3").is_dir():
            kokoro = candidate
            break
    parakeet = None
    for candidate in (root, root / "parakeet-ultra", root / "models" / "parakeet-ultra"):
        if (candidate / "Encoder.mlmodelc").is_dir():
            parakeet = candidate
            break
    if kokoro is None or parakeet is None:
        raise SystemExit("model folders are not available")
    return kokoro, parakeet


def environment():
    env = dict(os.environ)
    env.pop("DYLD_LIBRARY_PATH", None)
    return env


def start_worker(worker, mode, folder, timeout=120):
    started = time.perf_counter()
    process = subprocess.Popen(
        [str(worker), mode, str(folder)],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        env=environment(),
    )
    header = process.stdout.read(16)
    if len(header) != 16:
        process.kill()
        raise RuntimeError(f"{mode} worker closed during startup")
    version, kind, flags, request_id, length = struct.unpack("<BBHQI", header)
    payload = process.stdout.read(length) if length else b""
    elapsed_ms = (time.perf_counter() - started) * 1000
    if version != 1 or kind != 1 or flags != 0 or request_id != 0 or payload:
        process.kill()
        raise RuntimeError(f"{mode} worker sent an unexpected startup frame")
    if elapsed_ms > timeout * 1000:
        process.kill()
        raise RuntimeError(f"{mode} worker startup exceeded timeout")
    return process, elapsed_ms


def rss_mb(pid):
    output = subprocess.check_output(["ps", "-o", "rss=", "-p", str(pid)], text=True).strip()
    return int(output) / 1024.0 if output else 0.0


def process_alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True


def stop_worker(process):
    try:
        process.stdin.close()
    except OSError:
        pass
    try:
        return process.wait(timeout=5)
    except subprocess.TimeoutExpired:
        process.kill()
        return process.wait()


def reload_runs(worker, mode, folder, runs=5):
    warm, _ = start_worker(worker, mode, folder)
    stop_worker(warm)
    timings = []
    for _ in range(runs):
        process, elapsed_ms = start_worker(worker, mode, folder)
        stop_worker(process)
        timings.append(elapsed_ms)
    return timings


def main():
    worker = find_worker()
    kokoro, parakeet = find_models()
    reading, reading_first_ms = start_worker(worker, "reading", kokoro)
    dictation, dictation_first_ms = start_worker(worker, "dictation", parakeet)
    reading_pid = reading.pid
    dictation_pid = dictation.pid
    reading_rss = rss_mb(reading_pid)
    dictation_rss = rss_mb(dictation_pid)
    total_rss = reading_rss + dictation_rss
    reading_status = stop_worker(reading)
    dictation_status = stop_worker(dictation)
    time.sleep(0.05)
    reading_alive = process_alive(reading_pid)
    dictation_alive = process_alive(dictation_pid)
    reading_reloads = reload_runs(worker, "reading", kokoro)
    dictation_reloads = reload_runs(worker, "dictation", parakeet)
    load = subprocess.check_output(["sysctl", "-n", "vm.loadavg"], text=True).strip()
    print(f"worker: {worker}")
    print(f"load_average: {load}")
    print("| Engine | Memory while ready (MB) | Memory after unload (MB) | First load (ms) | Reload median (ms) | Reload runs (ms) | Exit status | Pid alive after unload |")
    print("| --- | ---: | ---: | ---: | ---: | --- | ---: | --- |")
    print(
        f"| reading | {reading_rss:.1f} | 0.0 | {reading_first_ms:.1f} | "
        f"{statistics.median(reading_reloads):.1f} | "
        f"{', '.join(f'{value:.1f}' for value in reading_reloads)} | {reading_status} | {reading_alive} |"
    )
    print(
        f"| dictation | {dictation_rss:.1f} | 0.0 | {dictation_first_ms:.1f} | "
        f"{statistics.median(dictation_reloads):.1f} | "
        f"{', '.join(f'{value:.1f}' for value in dictation_reloads)} | {dictation_status} | {dictation_alive} |"
    )
    print(f"| both | {total_rss:.1f} | 0.0 | | | | | |")
    if reading_alive or dictation_alive:
        return 1
    if reading_status != 0 or dictation_status != 0:
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
