#!/usr/bin/env python3
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

FAULTS = [
    (
        "Protected clipboard is overwritten instead of reported",
        "Sources/AmapoaniDesktop/Clipboard.swift",
        '''        case .protected(let protection):
            return .protected(protection)
        case .restricted, .timedOut, .failed:''',
        '''        case .protected:
            return .snapshot(ClipboardSnapshot(items: []), 0)
        case .restricted, .timedOut, .failed:''',
    ),
    (
        "Chromium wake retry repeats for an already-woken process",
        "Sources/AmapoaniDesktop/SelectionReading.swift",
        '''            if wokenProcesses.contains(launch) {
                return .unavailable
            }''',
        '''            if false && wokenProcesses.contains(launch) {
                return .unavailable
            }''',
    ),
    (
        "Collapsed text field stops before page selection",
        "Sources/AmapoaniDesktop/SelectionReading.swift",
        "                   range.length > 0 {",
        "                   range.length >= 0 {",
    ),
    (
        "Removing the microphone mapping drops unrelated mappings",
        "Sources/AmapoaniDesktop/MicrophoneKey.swift",
        "        return existing.filter { $0 != own }",
        "        return existing.filter { _ in false }",
    ),
    (
        "Parent search stops at the old 16 level limit",
        "Sources/AmapoaniDesktop/DesktopAX.swift",
        "        for _ in 0..<DesktopLimits.maximumParentDepth {",
        "        for _ in 0..<16 {",
    ),
    (
        "Gecko activation warm-up is skipped",
        "Sources/AmapoaniDesktop/SelectionReading.swift",
        "        guard Self.geckoBundleIdentifiers.contains(app.bundleIdentifier ?? \"\") else { return }",
        "        guard !Self.geckoBundleIdentifiers.contains(app.bundleIdentifier ?? \"\") else { return }",
    ),
    (
        "Delivery skips focus recheck after Edit menu search",
        "Sources/AmapoaniDesktop/Delivery.swift",
        '''                    let finalCheck = await operations.verify(destination, scope: scope)
                    if finalCheck != .verified {
                        return .failed(operations.failure(for: finalCheck) ?? .unavailable)
                    }
                    guard await operations.focusMatches(destination, scope: scope) else {
                        return .failed(.focusChanged)
                    }''',
        '''                    let finalCheck = DestinationCheck.verified
                    if finalCheck != .verified {
                        return .failed(operations.failure(for: finalCheck) ?? .unavailable)
                    }
                    let finalFocus = true
                    guard finalFocus else {
                        return .failed(.focusChanged)
                    }''',
    ),
    (
        "Capture skips original clipboard restore on lost focus",
        "Sources/AmapoaniDesktop/Clipboard.swift",
        "        guard await whileFocused() else { return failAfterChange() }",
        "        guard await whileFocused() else { return .failed }",
    ),
    (
        "Startup Gecko warm-up is skipped",
        "Sources/AmapoaniDesktop/SelectionReading.swift",
        "            Task { [weak self] in await self?.handleActivation(frontmost) }",
        "            _ = frontmost",
    ),
    (
        "Gecko warm-up is marked prepared before AXRole is confirmed",
        "Sources/AmapoaniDesktop/SelectionReading.swift",
        '''        warmingGecko.remove(identity)
        if case .value(.string(let value)) = role, value == "AXApplication" {
            preparedGecko.insert(identity)
        }''',
        '''        warmingGecko.remove(identity)
        preparedGecko.insert(identity)
        _ = role''',
    ),
    (
        "Failed replacement does not restore owner clipboard snapshot",
        "Sources/AmapoaniDesktop/SystemBackends.swift",
        '''                guard writeObjectsHandler(pasteboard, items) else {
                    _ = pasteboard.clearContents()
                    if !originalItems.isEmpty {
                        _ = pasteboard.writeObjects(originalItems)
                    }
                    return .failed
                }''',
        '''                guard writeObjectsHandler(pasteboard, items) else {
                    _ = pasteboard.clearContents()
                    if false && !originalItems.isEmpty {
                        _ = pasteboard.writeObjects(originalItems)
                    }
                    return .failed
                }''',
    ),
]


def failing_tests(output):
    names = re.findall(r"✘ Test ([^\s(]+)", output)
    if not names:
        names = re.findall(r"Test ([^\s]+) failed", output)
    seen = []
    for name in names:
        if name != "run" and name not in seen:
            seen.append(name)
    return seen


def main():
    rows = []
    failures = 0
    for name, relative, old, new in FAULTS:
        path = ROOT / relative
        original = path.read_text()
        if original.count(old) != 1:
            print(f"mutation pattern not unique for: {name}", file=sys.stderr)
            return 2
        try:
            path.write_text(original.replace(old, new, 1))
            result = subprocess.run(
                ["swift", "test", "--filter", "AmapoaniDesktopTests"],
                cwd=ROOT,
                capture_output=True,
                text=True,
            )
        finally:
            path.write_text(original)
        output = result.stdout + "\n" + result.stderr
        tests = failing_tests(output)
        if result.returncode == 0 or not tests:
            print(f"fault not caught: {name}", file=sys.stderr)
            failures += 1
            continue
        for test in tests:
            rows.append((name, test, result.returncode))
    if failures:
        return 1
    print("| Fault | Failing test | Exit |")
    print("| --- | --- | ---: |")
    for name, test, code in rows:
        print(f"| {name} | {test} | {code} |")
    return 0


if __name__ == "__main__":
    sys.exit(main())
