import json
import pathlib
import shutil
import subprocess
import sys
import time


ROOT = pathlib.Path(__file__).resolve().parents[2]
PROOF_DIR = ROOT / "work/blocked-loop-proof"

PACKAGE_SWIFT = """// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "BlockedLoopProof",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "BlockedLoopProof"),
    ],
    swiftLanguageModes: [.v6]
)
"""

MAIN_SWIFT = """import AppKit
import Darwin
import Foundation
import Synchronization

@MainActor
final class ProbeDelegate: NSObject, NSApplicationDelegate {
    private final class DoneFlag: Sendable {
        private let state = Mutex(false)
        func isSet() -> Bool { state.withLock { $0 } }
        func mark() { state.withLock { $0 = true } }
    }

    nonisolated private static let mainLoopTimeoutSeconds: TimeInterval = 15.0
    private let finished = DoneFlag()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let doneFlag = finished
        let timeout = Self.mainLoopTimeoutSeconds
        let watchdog = Thread {
            let deadline = Date().addingTimeInterval(timeout)
            while Date() < deadline {
                if doneFlag.isSet() {
                    return
                }
                Thread.sleep(forTimeInterval: 0.05)
            }
            if !doneFlag.isSet() {
                let message = "{\\"ok\\":false,\\"reason\\":\\"main loop blocked\\"}\\n"
                message.withCString { pointer in
                    _ = Darwin.write(STDOUT_FILENO, pointer, strlen(pointer))
                }
                Darwin._exit(EXIT_FAILURE)
            }
        }
        watchdog.start()

        DispatchQueue.main.async { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.finished.mark()
                print("{\\"ok\\":true}")
                fflush(stdout)
                exit(EXIT_SUCCESS)
            }
        }
    }
}

await MainActor.run {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    let delegate = ProbeDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) {
        app.run()
    }
}
"""


def main():
    if PROOF_DIR.exists():
        shutil.rmtree(PROOF_DIR)
    src_dir = PROOF_DIR / "Sources/BlockedLoopProof"
    src_dir.mkdir(parents=True, exist_ok=True)
    (PROOF_DIR / "Package.swift").write_text(PACKAGE_SWIFT, encoding="utf-8")
    (src_dir / "main.swift").write_text(MAIN_SWIFT, encoding="utf-8")

    build = subprocess.run(
        ["swift", "build"],
        cwd=str(PROOF_DIR),
        capture_output=True,
        text=True,
    )
    if build.returncode != 0:
        print(build.stdout)
        print(build.stderr, file=sys.stderr)
        return 1

    bin_proc = subprocess.run(
        ["swift", "build", "--show-bin-path"],
        cwd=str(PROOF_DIR),
        capture_output=True,
        text=True,
        check=True,
    )
    exe = pathlib.Path(bin_proc.stdout.strip()) / "BlockedLoopProof"

    start = time.monotonic()
    run = subprocess.run(
        [str(exe)],
        cwd="/tmp",
        capture_output=True,
        text=True,
        timeout=25,
    )
    elapsed = time.monotonic() - start
    lines = [line for line in run.stdout.splitlines() if line.strip()]
    payload = json.loads(lines[0]) if len(lines) == 1 else {}
    ok = (
        run.returncode == 1
        and len(lines) == 1
        and payload.get("ok") is False
        and payload.get("reason") == "main loop blocked"
    )
    report = (
        f"blocked-loop-proof: {'PASS' if ok else 'FAIL'} "
        f"rc={run.returncode} elapsed_s={round(elapsed, 2)} output={run.stdout.strip()}\n"
    )
    (ROOT / "evidence/T3-3/blocked-loop-proof.txt").write_text(report, encoding="utf-8")
    print(report, end="")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
