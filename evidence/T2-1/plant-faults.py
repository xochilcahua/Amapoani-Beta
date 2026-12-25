import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

MUTATIONS = [
    (
        "Resampler drops to minimum converter quality",
        "Sources/AmapoaniSpeech/Audio/AudioResampler.swift",
        '''        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue''',
        '''        converter.sampleRateConverterQuality = AVAudioQuality.min.rawValue''',
        "AudioResamplerTests/attenuatesHighFrequencyAt48k",
    ),
    (
        "Pre-engine gate reintroduces an energy threshold",
        "Sources/AmapoaniSpeech/Audio/AudioContracts.swift",
        '''        return samples.contains { $0 != 0 }''',
        '''        return samples.contains { abs($0) > 0.0001 }''',
        "AudioNoiseAndClipsTests/gateRules",
    ),
    (
        "Playback accepts a mismatched sample rate",
        "Sources/AmapoaniSpeech/Audio/AudioPlayback.swift",
        '''        } else if rate != sampleRate {''',
        '''        } else if rate != sampleRate && false {''',
        "AudioPlaybackTests/stores16BitAndValidatesRate",
    ),
    (
        "Playback queues more than three chunks",
        "Sources/AmapoaniSpeech/Audio/AudioPlayback.swift",
        '''        while inFlight < 3, nextScheduleFrame < endFrame {''',
        '''        while inFlight < 6, nextScheduleFrame < endFrame {''',
        "AudioPlaybackTests/boundedQueueAndStreaming",
    ),
    (
        "Capture clears recorded audio on a device change",
        "Sources/AmapoaniSpeech/Audio/AudioCapture.swift",
        '''        device.stop()
        _ = pipeline.deactivate()
        guard let format = device.format, format.isValid else {''',
        '''        device.stop()
        _ = pipeline.reset()
        guard let format = device.format, format.isValid else {''',
        "AudioCaptureTests/deviceChangePreservesAudio",
    ),
    (
        "Capture time limit is not clamped to 1-60 minutes",
        "Sources/AmapoaniSpeech/Audio/AudioCapture.swift",
        '''        let clamped = min(
            max(timeLimitMinutes, Self.timeLimitMinutesRange.lowerBound),
            Self.timeLimitMinutesRange.upperBound)''',
        '''        let clamped = timeLimitMinutes''',
        "AudioCaptureTests/timeLimitMinutesAndCallback",
    ),
    (
        "Output configuration change during start is handled reentrantly",
        "Sources/AmapoaniSpeech/Audio/AudioPlayback.swift",
        '''        if deviceTransitionDepth > 0 {
            configurationChangePending = true
            return
        }''',
        '''        if deviceTransitionDepth > 100 {
            configurationChangePending = true
            return
        }''',
        "AudioPlaybackTests/configurationChangeDuringOutputStart",
    ),
    (
        "Seeking to the end after finish waits instead of ending",
        "Sources/AmapoaniSpeech/Audio/AudioPlayback.swift",
        '''        if isFinishedAppending && clampedTime >= total - 1e-9 {''',
        '''        if false && isFinishedAppending && clampedTime >= total - 1e-9 {''',
        "AudioPlaybackTests/finishSeekToEnd",
    ),
    (
        "Loss callback ignores the recording number",
        "Sources/AmapoaniSpeech/Audio/AudioCapture.swift",
        '''    private func framesLost(_ count: Int, recordingID: UInt64) {
        guard recordingID == self.recordingID else { return }''',
        '''    private func framesLost(_ count: Int, recordingID: UInt64) {
        guard true else { return }''',
        "AudioCaptureTests/queuedLossNotReportedInNewRecording",
    ),
    (
        "Stale output configuration epoch is accepted",
        "Sources/AmapoaniSpeech/Audio/AudioPlayback.swift",
        '''    private func handleConfigurationChange(epoch: UInt64) {
        guard epoch == configurationEpoch else { return }''',
        '''    private func handleConfigurationChange(epoch: UInt64) {
        guard true else { return }''',
        "AudioPlaybackTests/staleConfigurationChangeAfterNewStart",
    ),
]


def main():
    env = dict(os.environ)
    env.pop("AMAPOANI_SPEECH_MODELS", None)
    rows = []
    for name, relative, old, new, test_filter in MUTATIONS:
        path = ROOT / relative
        original = path.read_text()
        if original.count(old) != 1:
            print(f"mutation pattern not unique for: {name}", file=sys.stderr)
            return 2
        try:
            path.write_text(original.replace(old, new, 1))
            result = subprocess.run(
                ["swift", "test", "--filter", test_filter],
                cwd=ROOT,
                env=env,
                capture_output=True,
                text=True,
            )
            output = result.stdout + "\n" + result.stderr
            failures = re.findall(r'✘ Test "([^"]+)"', output)
            if not failures and result.returncode != 0:
                failures = re.findall(r"error: .+", output)
            unique = []
            for failure in failures:
                if failure not in unique:
                    unique.append(failure)
            if result.returncode == 0 or not unique:
                print(f"fault not caught: {name}", file=sys.stderr)
                return 1
            for failure in unique:
                rows.append((name, failure, result.returncode))
        finally:
            path.write_text(original)
    subprocess.run(
        ["swift", "build", "--build-tests"],
        cwd=ROOT,
        env=env,
        capture_output=True,
        text=True,
    )
    print("| Fault | Failing test | Exit |")
    print("| --- | --- | ---: |")
    for name, failure, code in rows:
        print(f"| {name} | {failure} | {code} |")
    return 0


if __name__ == "__main__":
    sys.exit(main())
