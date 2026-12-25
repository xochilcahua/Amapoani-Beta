#!/usr/bin/env python3
import json
import os
import signal
import statistics
import struct
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def find_models():
    root = Path(os.environ.get("AMAPOANI_SPEECH_MODELS", ROOT / "work" / "bakeoff")).resolve()
    for candidate in (root, root / "Models", root / "home" / ".cache" / "fluidaudio" / "Models"):
        if (candidate / "kokoro-82m-coreml" / "ANE-v3").is_dir():
            return candidate
    raise SystemExit("Kokoro models not found")


def find_worker():
    override = os.environ.get("AMAPOANI_SPEECH_WORKER")
    if override:
        return Path(override)
    release = ROOT / ".build" / "release" / "ahampo-speech"
    debug = ROOT / ".build" / "debug" / "ahampo-speech"
    return release if release.is_file() else debug


def start_worker(worker, models):
    env = dict(os.environ)
    env.pop("DYLD_LIBRARY_PATH", None)
    process = subprocess.Popen(
        [str(worker), "reading", str(models)],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        env=env,
    )
    read_frame(process)
    return process


def read_exact(stream, count):
    data = bytearray()
    while len(data) < count:
        chunk = stream.read(count - len(data))
        if not chunk:
            raise RuntimeError("worker closed")
        data.extend(chunk)
    return bytes(data)


def read_frame(process):
    header = read_exact(process.stdout, 16)
    version, kind, flags, request_id, length = struct.unpack("<BBHQI", header)
    payload = read_exact(process.stdout, length) if length else b""
    return kind, request_id, payload


def send_synthesis(process, request_id, text):
    payload = json.dumps(
        {"text": text, "voices": [], "speed": 1}, separators=(",", ":")
    ).encode()
    frame = struct.pack("<BBHQI", 1, 2, 0, request_id, len(payload)) + payload
    process.stdin.write(frame)
    process.stdin.flush()


def rss_mb(pid):
    output = subprocess.check_output(["ps", "-o", "rss=", "-p", str(pid)], text=True).strip()
    return int(output) / 1024.0 if output else 0.0


def stop_worker(process):
    try:
        process.stdin.close()
    except OSError:
        pass
    try:
        process.wait(timeout=5)
    except subprocess.TimeoutExpired:
        process.kill()
        process.wait()


def timing_run(worker, models, text):
    process = start_worker(worker, models)
    started = time.perf_counter()
    send_synthesis(process, 1, text)
    first = None
    chunks = 0
    while True:
        kind, _, _ = read_frame(process)
        if kind == 4:
            if first is None:
                first = (time.perf_counter() - started) * 1000
            chunks += 1
        elif kind == 6:
            break
        elif kind == 7:
            raise RuntimeError("worker synthesis error")
    total = (time.perf_counter() - started) * 1000
    stop_worker(process)
    return first, total, chunks


def memory_run(worker, models, text, hold_seconds, chunk_count):
    env = dict(os.environ)
    env.pop("DYLD_LIBRARY_PATH", None)
    process = subprocess.Popen(
        [str(worker), "fake-reading", "--chunk-count", str(chunk_count),
         "--samples-per-chunk", "24000"],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        env=env,
    )
    baseline = rss_mb(process.pid)
    started = time.perf_counter()
    send_synthesis(process, 1, text)
    while True:
        kind, _, _ = read_frame(process)
        if kind == 4:
            break
        if kind == 7:
            raise RuntimeError("worker synthesis error before first chunk")
    first_ms = (time.perf_counter() - started) * 1000
    time.sleep(hold_seconds)
    held = rss_mb(process.pid)
    if process.poll() is None:
        process.send_signal(signal.SIGKILL)
    stop_worker(process)
    return first_ms, baseline, held, held - baseline


def main():
    label = sys.argv[1] if len(sys.argv) > 1 else "run"
    worker = find_worker()
    models = find_models()
    passage = (
        "The quick brown fox jumps over the lazy dog. She sells sea shells by the sea shore. "
        "The budget is now $2,450, about 12% more than last year. The meeting moved to March 14th at 3:30 PM. "
        "Local speech keeps working when the network is unavailable. "
    ) * 5
    rows = [timing_run(worker, models, passage) for _ in range(5)]
    first_median = statistics.median(row[0] for row in rows)
    total_median = statistics.median(row[1] for row in rows)
    long_text = ""
    unit = "The quick brown fox jumps over the lazy dog. "
    while len(long_text) < 100_000:
        long_text += unit
    small = memory_run(worker, models, long_text, 3.0, 400)
    large = memory_run(worker, models, long_text, 3.0, 4000)
    load = subprocess.check_output(["sysctl", "-n", "vm.loadavg"], text=True).strip()
    print(f"label: {label}")
    print(f"worker: {worker}")
    print(f"load_average: {load}")
    print("| Measure | Result |")
    print("| --- | ---: |")
    print(f"| First sound median (ms), 5 runs | {first_median:.1f} |")
    print(f"| Total synthesis median (ms), 5 runs | {total_median:.1f} |")
    print(f"| Chunks per passage | {rows[0][2]} |")
    print(f"| 100k held consumer first chunk (ms) | {small[0]:.1f} |")
    print(
        f"| 100k held worker RSS delta, 400 chunks (MB) | {small[3]:.1f} |")
    print(
        f"| 100k held worker RSS delta, 4000 chunks (MB) | {large[3]:.1f} |")
    return 0


if __name__ == "__main__":
    sys.exit(main())
