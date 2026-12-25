#!/usr/bin/env python3
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

MUTATIONS = [
    (
        "Frame version check is skipped",
        "Sources/AmapoaniSpeech/Workers/SpeechWorkerProtocol.swift",
        '''        let version = header[header.startIndex]
        guard version == SpeechWorkerFrame.version else {
            throw SpeechWorkerFrameError.invalidVersion(version)
        }''',
        '''        let version = header[header.startIndex]
        guard version == SpeechWorkerFrame.version || version > 0 else {
            throw SpeechWorkerFrameError.invalidVersion(version)
        }''',
        "SpeechWorkerFrameTests.frameReaderErrors",
    ),
    (
        "Truncated payload is accepted",
        "Sources/AmapoaniSpeech/Workers/SpeechWorkerProtocol.swift",
        '''            guard body.count == length else {
                throw SpeechWorkerFrameError.truncatedPayload(expected: length, actual: body.count)
            }''',
        '''            guard body.count == length || body.count < length else {
                throw SpeechWorkerFrameError.truncatedPayload(expected: length, actual: body.count)
            }''',
        "SpeechWorkerFrameTests.frameReaderErrors",
    ),
    (
        "Cancelling during start-up still spawns the worker",
        "Sources/AmapoaniSpeech/Workers/SpeechWorkerPool.swift",
        '''        do {
            try await launch.preparation()
            try Task.checkCancellation()
        } catch {''',
        '''        do {
            try await launch.preparation()
        } catch {''',
        "SpeechWorkerPoolTests.cancelDuringStartupPreventsSpawn",
    ),
    (
        "Crash circuit breaker never opens",
        "Sources/AmapoaniSpeech/Workers/SpeechWorkerPool.swift",
        '''        state.crashTimes.append(now)
        return state.crashTimes.count >= maximumCrashes''',
        '''        state.crashTimes.append(now)
        return false''',
        "SpeechWorkerPoolTests.threeCrashesFail",
    ),
    (
        "Crash window ignores the injected clock",
        "Sources/AmapoaniSpeech/Workers/SpeechWorkerPool.swift",
        '''        let now = clock.nowMilliseconds()
        state.crashTimes = state.crashTimes.filter {
            $0 <= now && now - $0 < crashWindowMilliseconds
        }
        state.crashTimes.append(now)
        return state.crashTimes.count >= maximumCrashes''',
        '''        let now = clock.nowMilliseconds()
        state.crashTimes.append(now)
        return state.crashTimes.count >= maximumCrashes''',
        "SpeechWorkerPoolTests.crashWindowClock",
    ),
    (
        "A failed worker is never retried",
        "Sources/AmapoaniSpeech/Workers/SpeechWorkerPool.swift",
        '''            case .failed:
                if state.circuitOpen {
                    throw state.failure ?? SpeechError.engineFailure("Speech worker failed")
                }''',
        '''            case .failed:
                if state.circuitOpen || state.failure != nil {
                    throw state.failure ?? SpeechError.engineFailure("Speech worker failed")
                }''',
        "SpeechWorkerPoolTests.crashReplacement",
    ),
    (
        "Stopping waits past the 500 ms limit after SIGTERM",
        "Sources/AmapoaniSpeech/Workers/SpeechWorkerPool.swift",
        '''            if !(await waitForExit(instance.process, milliseconds: 150)) {''',
        '''            if !(await waitForExit(instance.process, milliseconds: 500)) {''',
        "SpeechWorkerPoolTests.hungWorkerStop",
    ),
    (
        "Writing to a dead worker can raise SIGPIPE",
        "Sources/AmapoaniSpeech/Workers/SpeechWorkerProtocol.swift",
        '''        let descriptor = handle.fileDescriptor
        if descriptor >= 0, fcntl(descriptor, F_SETNOSIGPIPE, 1) == -1 {
            throw SpeechWorkerFrameError.writeFailed(String(cString: strerror(errno)))
        }''',
        '''        let descriptor = handle.fileDescriptor
        if descriptor < -100, fcntl(descriptor, F_SETNOSIGPIPE, 1) == -1 {
            throw SpeechWorkerFrameError.writeFailed(String(cString: strerror(errno)))
        }''',
        "ReviewRegressionTests.writeFrameToClosedPipeThrows",
    ),
    (
        "Worker output descriptor is never closed",
        "Sources/AmapoaniSpeech/Workers/SpeechWorkerPool.swift",
        '''            try? handle.close()
            done.finish()''',
        '''            done.finish()''',
        "ReviewRegressionTests.fiftyWorkerCyclesCloseDescriptors",
    ),
    (
        "Synthesis stream buffers without a limit",
        "Sources/AmapoaniSpeech/Workers/SpeechWorkerPool.swift",
        '''        AsyncThrowingStream(
            bufferingPolicy: .bufferingOldest(1)
        ) { continuation in''',
        '''        AsyncThrowingStream(
            bufferingPolicy: .unbounded
        ) { continuation in''',
        "ReviewRegressionTests.backpressureBoundsBufferedAudio",
    ),
    (
        "Loading worker ignores closed input and dead parent",
        "Sources/ahampo-speech/main.swift",
        '''        ParentWatch.start()
        let arguments = Array(CommandLine.arguments.dropFirst())''',
        '''        let arguments = Array(CommandLine.arguments.dropFirst())''',
        "ReviewRegressionTests.loadingWorkerExitsOnInputClose",
    ),
    (
        "Dictation sends all audio in one oversized frame",
        "Sources/AmapoaniSpeech/Workers/SpeechWorkerPool.swift",
        '''            let chunkSize = SpeechWorkerFrame.maximumAudioFrameSampleCount''',
        '''            let chunkSize = max(1, samples.count)''',
        "ReviewRegressionTests.sixtyMinuteFakeDictation",
    ),
    (
        "Blocking pipe writes run on cooperative tasks",
        "Sources/AmapoaniSpeech/Workers/SpeechWorkerPipeIO.swift",
        '''    public func start() {
        Thread { [self] in
            self.run()
        }.start()
    }''',
        '''    public func start() {
        Task { [self] in
            self.run()
        }
    }''',
        "ReviewRegressionTests.blockingIOLeavesCooperativeThreadsFree",
    ),
    (
        "Normal-run timing limit is doubled",
        "tests/SpeechWorkerTests/SpeechWorkerTestSupport.swift",
        '''    static func timingLimit(_ normalSeconds: Double) -> Double {
        normalSeconds * timeoutScale
    }''',
        '''    static func timingLimit(_ normalSeconds: Double) -> Double {
        normalSeconds * timeoutScale * 2
    }''',
        "ReviewRegressionTests.timingLimitsStayNormal",
    ),
    (
        "Engine synthesizer buffers without a limit",
        "Sources/AmapoaniSpeech/Contracts/SpeechFakes.swift",
        '''            let channel = SpeechWorkerSynthesisChannel(continuation: continuation, limitSeconds: 9)''',
        '''            let channel = SpeechWorkerSynthesisChannel(continuation: continuation, limitSeconds: 1_000_000_000)''',
        "ReviewRound2Tests.fakeSynthesizerWaitsForConsumer",
    ),
    (
        "Reset during loading leaves the worker loading",
        "Sources/AmapoaniSpeech/Workers/SpeechWorkerPool.swift",
        '''            state.statusWaiters.removeAll()
            state.startupID = nil
            state.failure = nil
            state.circuitOpen = false
            state.crashTimes.removeAll()
            state.status = .unloaded''',
        '''            state.statusWaiters.removeAll()
            state.startupID = nil
            state.failure = nil
            state.circuitOpen = false
            state.crashTimes.removeAll()
            state.status = .loading''',
        "ReviewRound2Tests.resetFailureLoadingPreflight",
    ),
    (
        "Circuit reset no longer clears the failure",
        "Sources/AmapoaniSpeech/Workers/SpeechWorkerPool.swift",
        '''    public func resetFailure(for role: SpeechWorkerRole) async {
        await core.resetFailure(for: role)
    }''',
        '''    public func resetFailure(for role: SpeechWorkerRole) async {
    }''',
        "ReviewRegressionTests.resetFailureAllowsNextTry",
    ),
]


def main():
    env = dict(os.environ)
    env.pop("AMAPOANI_SPEECH_MODELS", None)
    env.pop("AMAPOANI_SPEECH_MEASURE", None)
    rows = []
    for name, relative, old, new, test_filter in MUTATIONS:
        path = ROOT / relative
        original = path.read_text()
        if original.count(old) != 1:
            print(f"mutation pattern not unique for: {name}", file=sys.stderr)
            return 2
        try:
            path.write_text(original.replace(old, new, 1))
            timed_out = False
            try:
                result = subprocess.run(
                    ["swift", "test", "--filter", test_filter],
                    cwd=ROOT,
                    env=env,
                    capture_output=True,
                    text=True,
                    timeout=25,
                )
                returncode = result.returncode
                output = result.stdout + "\n" + result.stderr
            except subprocess.TimeoutExpired as error:
                timed_out = True
                returncode = 124
                output = (error.stdout or b"").decode(errors="replace") if isinstance(error.stdout, bytes) else (error.stdout or "")
            failures = re.findall(r'✘ Test "([^"]+)"', output)
            if not failures:
                match = re.search(r"unexpected signal code (\d+)", output)
                if match:
                    failures = [f"test process terminated by signal {match.group(1)}"]
            if not failures and timed_out:
                failures = ["test run timed out while cooperative threads were blocked"]
            if not failures and returncode != 0:
                failures = re.findall(r"error: .+", output)
            unique = []
            for failure in failures:
                if failure not in unique:
                    unique.append(failure)
            if returncode == 0 or not unique:
                print(f"fault not caught: {name} rc={returncode}", file=sys.stderr)
                return 1
            for failure in unique:
                rows.append((name, failure, returncode))
        finally:
            path.write_text(original)
    subprocess.run(["swift", "build", "--build-tests"], cwd=ROOT, env=env, capture_output=True, text=True)
    print("| Fault | Failing test | Exit |")
    print("| --- | --- | ---: |")
    for name, failure, code in rows:
        print(f"| {name} | {failure} | {code} |")
    return 0


if __name__ == "__main__":
    sys.exit(main())
