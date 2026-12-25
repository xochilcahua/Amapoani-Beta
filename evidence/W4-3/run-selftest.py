import json
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
APP_BIN = os.path.join(ROOT, "build", "preview", "Amapoani.app", "Contents", "MacOS", "AHAMPO")
KOKORO_DIR = "/Users/owner/Amapoani_2_0/Amapoani-Beta-main/work/bakeoff/home/.cache/fluidaudio/Models"
PARAKEET_DIR = "/Users/owner/Amapoani_2_0/Amapoani-Beta-main/work/bakeoff/models"
AUDIO_CLIP = "/Users/owner/Amapoani_2_0/Amapoani-Beta-main/work/bakeoff/fleurs/en_us/test/1003119935936341070.wav"
OUT_DIR = os.path.join(ROOT, "evidence", "W4-3")


def run_and_record(name, cmd, out_name, timeout=300):
    proc = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    lines = [line.strip() for line in proc.stdout.splitlines() if line.strip()]
    payload = lines[-1] if lines else ""
    out_path = os.path.join(OUT_DIR, out_name)
    with open(out_path, "w", encoding="utf-8") as handle:
        handle.write(payload + "\n")
    print(f"=== {name} (exit {proc.returncode}) ===")
    print(payload)
    if proc.stderr.strip():
        print("STDERR:", proc.stderr.strip()[:500])
    if proc.returncode != 0:
        sys.exit(proc.returncode)
    parsed = json.loads(payload)
    if not parsed.get("ok"):
        sys.exit(1)


def main():
    app_bin = APP_BIN
    if "--debug" in sys.argv:
        app_bin = os.path.join(ROOT, ".build", "debug", "AHAMPO")
    if not os.path.isfile(app_bin):
        print("Missing app binary:", app_bin, file=sys.stderr)
        sys.exit(1)
    if "--soak" in sys.argv:
        idx = sys.argv.index("--soak")
        minutes = sys.argv[idx + 1] if idx + 1 < len(sys.argv) else "5"
        run_and_record(
            f"self-test (soak {minutes}m)",
            [
                app_bin,
                "--self-test",
                "--models",
                KOKORO_DIR,
                "--models",
                PARAKEET_DIR,
                "--audio",
                AUDIO_CLIP,
                "--soak",
                minutes,
            ],
            "selftest-soak.json",
            timeout=int(float(minutes) * 60 + 240),
        )
        return
    run_and_record("self-test (default)", [app_bin, "--self-test"], "selftest-fake.json")
    run_and_record(
        "self-test (real models)",
        [
            app_bin,
            "--self-test",
            "--models",
            KOKORO_DIR,
            "--models",
            PARAKEET_DIR,
            "--audio",
            AUDIO_CLIP,
        ],
        "selftest-real.json",
    )


if __name__ == "__main__":
    main()
