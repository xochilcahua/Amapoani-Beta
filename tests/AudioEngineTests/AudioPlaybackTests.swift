import Foundation
import Testing
@testable import AmapoaniSpeech

private func makeWord(_ text: String, start: Double, end: Double, location: Int) -> SpeechWord {
    SpeechWord(
        text: text,
        range: UTF16Range(location: location, length: text.utf16.count),
        startTime: start,
        endTime: end)
}

private func frequencyEstimate(_ samples: [Float], sampleRate: Double) -> Double {
    guard samples.count > 2 else { return 0 }
    var crossings = 0
    for index in 1..<samples.count where (samples[index - 1] < 0) != (samples[index] < 0) {
        crossings += 1
    }
    return Double(crossings) / 2 / (Double(samples.count) / sampleRate)
}

@MainActor
@Suite("Audio playback")
struct AudioPlaybackTests {
    @Test("Playback stores 16-bit audio and refuses mismatched sample rates")
    func stores16BitAndValidatesRate() throws {
        let device = FakeAudioOutputDevice()
        let playback = AudioPlayback(device: device)
        let words = [makeWord("hello", start: 0, end: 6.0 / 24_000, location: 0)]
        let samples: [Float] = [0, 0.5, -0.5, 1.2, -1.2, 0.25]
        let chunk = SpeechAudioChunk(
            samples: samples, sampleRate: 24_000, startTime: 0, words: words)
        try playback.append(chunk)
        #expect(abs(playback.duration - 6.0 / 24_000) < 1e-9)
        #expect(playback.words.count == 1)
        #expect(playback.word(at: 0.0001)?.text == "hello")
        #expect(playback.word(at: 0.001) == nil)
        #expect(playback.word(at: -1) == nil)

        try playback.play()
        #expect(device.playCount == 1)
        #expect(device.scheduledSlices.count == 1)
        let scheduled = try #require(device.scheduledSlices.first)
        #expect(scheduled.samples.count == 6)
        #expect(scheduled.sampleRate == 24_000)
        #expect(scheduled.samples[0] == 0)
        #expect(abs(Int(scheduled.samples[1]) - 16_384) <= 1)
        #expect(scheduled.samples[3] == 32_767)
        #expect(scheduled.samples[4] == -32_767)
        let restored = scheduled.samples.map { Float($0) / 32_767 }
        for (original, converted) in zip(samples, restored) {
            let clamped = min(max(original, -1), 1)
            #expect(abs(clamped - converted) < 0.0002)
        }

        let mismatched = SpeechAudioChunk(
            samples: [0.1, 0.2], sampleRate: 48_000, startTime: 0, words: [])
        #expect(throws: AudioError.sampleRateMismatch(expected: 24_000, actual: 48_000)) {
            try playback.append(mismatched)
        }
        #expect(throws: AudioError.unsupportedSampleRate(7_000)) {
            try playback.append(
                SpeechAudioChunk(samples: [0.1], sampleRate: 7_000, startTime: 0, words: []))
        }
        #expect(throws: AudioError.unsupportedSampleRate(120_000)) {
            try playback.append(
                SpeechAudioChunk(samples: [0.1], sampleRate: 120_000, startTime: 0, words: []))
        }
        #expect(abs(playback.duration - 6.0 / 24_000) < 1e-9)
        #expect(device.scheduledSlices.count == 1)

        playback.finish()
        #expect(throws: AudioError.playbackFinished) {
            try playback.append(
                SpeechAudioChunk(samples: [0.1], sampleRate: 24_000, startTime: 0, words: []))
        }
        playback.stop()
        #expect(playback.duration == 0)
        #expect(playback.position == 0)
        #expect(playback.words.isEmpty)
    }

    @Test("Playback queues at most three chunks and plays while more arrive")
    func boundedQueueAndStreaming() throws {
        let device = FakeAudioOutputDevice()
        let playback = AudioPlayback(device: device)
        for index in 0..<6 {
            let chunk = AudioTestSupport.chunk(
                frameCount: 2_400, startTime: Double(index) * 0.1)
            try playback.append(chunk)
        }
        #expect(playback.duration > 0.599 || abs(playback.duration - 0.6) < 1e-9)
        try playback.play()
        try playback.play()
        #expect(device.playCount == 1)
        #expect(playback.isPlaying)
        #expect(device.scheduledSlices.count == 3)
        #expect(device.queuedCount == 3)
        #expect(device.peakQueuedCount == 3)
        #expect(playback.position == 0)

        device.advance(frames: 2_400)
        #expect(abs(playback.position - 0.1) < 1e-6)
        #expect(device.scheduledSlices.count == 4)
        #expect(device.queuedCount == 3)
        #expect(device.peakQueuedCount == 3)

        try playback.append(AudioTestSupport.chunk(frameCount: 2_400, startTime: 0.6))
        #expect(device.queuedCount == 3)
        #expect(device.peakQueuedCount == 3)
        playback.finish()

        var endCount = 0
        playback.onEnd = { endCount += 1 }
        for _ in 0..<20 {
            device.advance(frames: 2_400)
        }
        #expect(endCount == 1)
        #expect(!playback.isPlaying)
        #expect(abs(playback.position - 0.7) < 1e-6)
        #expect(abs(playback.duration - 0.7) < 1e-9)
        #expect(device.peakQueuedCount <= 3)
        #expect(device.queuedCount == 0)
        device.advance(frames: 2_400)
        #expect(endCount == 1)
    }

    @Test("Playback reports audio-time position and clamps speed to 50-200 percent")
    func positionAndSpeed() throws {
        let device = FakeAudioOutputDevice()
        let playback = AudioPlayback(device: device)
        try playback.append(
            SpeechAudioChunk(
                samples: AudioTestSupport.tone(sampleRate: 24_000, frameCount: 48_000),
                sampleRate: 24_000,
                startTime: 0,
                words: []))
        #expect(abs(playback.duration - 2.0) < 1e-9)
        playback.speed = 1.25
        try playback.play()
        #expect(device.speed == 1.25)
        device.advance(frames: 12_000)
        #expect(abs(playback.position - 0.5) < 1e-6)

        playback.speed = 0.5
        #expect(playback.speed == 0.5)
        #expect(device.speed == 0.5)
        #expect(abs(playback.position - 0.5) < 1e-6)
        device.advance(frames: 12_000)
        #expect(abs(playback.position - 1.0) < 1e-6)

        playback.speed = 2.0
        #expect(playback.speed == 2.0)
        #expect(device.speed == 2.0)
        #expect(abs(playback.position - 1.0) < 1e-6)
        device.advance(frames: 6_000)
        #expect(abs(playback.position - 1.25) < 1e-6)

        playback.speed = 0.1
        #expect(playback.speed == 0.5)
        #expect(device.speed == 0.5)
        playback.speed = 5
        #expect(playback.speed == 2.0)
        #expect(device.speed == 2.0)
        playback.pause()
        playback.pause()
        #expect(device.pauseCount == 1)
        #expect(!playback.isPlaying)
        #expect(abs(playback.position - 1.25) < 1e-6)
        try playback.play()
        #expect(device.playCount == 2)
        playback.stop()
    }

    @Test("Playback seeks within received audio and waits beyond it")
    func seekWithinAndBeyondReceivedAudio() throws {
        let device = FakeAudioOutputDevice()
        let playback = AudioPlayback(device: device)
        try playback.append(
            SpeechAudioChunk(
                samples: AudioTestSupport.tone(sampleRate: 24_000, frameCount: 48_000),
                sampleRate: 24_000,
                startTime: 0,
                words: []))
        try playback.play()
        device.advance(frames: 12_000)
        try playback.seek(to: 1.5, resume: true)
        #expect(abs(playback.position - 1.5) < 1e-6)
        #expect(device.resetFrames.last == 36_000)
        #expect(playback.isPlaying)
        #expect(device.isRunning)
        let resumed = try #require(device.scheduledSlices.last)
        #expect(resumed.startFrame == 36_000)
        #expect(resumed.offset == 36_000)
        #expect(resumed.count == 12_000)

        try playback.seek(to: -2, resume: false)
        #expect(playback.position == 0)
        #expect(!playback.isPlaying)
        #expect(!device.isRunning)
        #expect(device.resetFrames.last == 0)

        do {
            try playback.seek(to: .nan, resume: true)
            Issue.record("NaN seek should throw")
        } catch let error as AudioError {
            guard case .invalidSeek = error else {
                Issue.record("unexpected error \(error)")
                return
            }
        }
        do {
            try playback.seek(to: .infinity, resume: true)
            Issue.record("Infinite seek should throw")
        } catch let error as AudioError {
            guard case .invalidSeek = error else {
                Issue.record("unexpected error \(error)")
                return
            }
        }

        try playback.seek(to: 5, resume: true)
        #expect(abs(playback.position - 2.0) < 1e-6)
        #expect(!device.isRunning)
        #expect(device.queuedCount == 0)
        #expect(abs(playback.duration - 2.0) < 1e-9)

        try playback.append(
            SpeechAudioChunk(
                samples: AudioTestSupport.tone(sampleRate: 24_000, frameCount: 48_000),
                sampleRate: 24_000,
                startTime: 2,
                words: []))
        #expect(abs(playback.position - 2.0) < 1e-6)
        #expect(!device.isRunning)

        try playback.append(
            SpeechAudioChunk(
                samples: AudioTestSupport.tone(sampleRate: 24_000, frameCount: 48_000),
                sampleRate: 24_000,
                startTime: 4,
                words: []))
        #expect(abs(playback.position - 5.0) < 1e-6)
        #expect(playback.isPlaying)
        #expect(device.isRunning)
        #expect(device.resetFrames.last == 120_000)
        let waitingSlice = try #require(device.scheduledSlices.last)
        #expect(waitingSlice.startFrame == 120_000)
        #expect(waitingSlice.offset == 24_000)
        #expect(waitingSlice.count == 24_000)
        device.advance(frames: 6_000)
        #expect(abs(playback.position - 5.25) < 1e-6)
        playback.stop()
    }

    @Test("Playback honors only the latest pending seek and survives stop or pause while waiting")
    func pendingSeekAndInterruptions() throws {
        let device = FakeAudioOutputDevice()
        let playback = AudioPlayback(device: device)
        try playback.append(AudioTestSupport.chunk(frameCount: 48_000, startTime: 0))
        playback.finish()
        try playback.seek(to: 5, resume: true)
        #expect(abs(playback.position - 2.0) < 1e-6)
        playback.stop()

        try playback.append(AudioTestSupport.chunk(frameCount: 24_000, startTime: 0))
        try playback.play()
        device.advance(frames: 6_000)
        #expect(abs(playback.position - 0.25) < 1e-6)
        playback.stop()
        #expect(playback.position == 0)
        #expect(playback.duration == 0)
        try playback.append(AudioTestSupport.chunk(frameCount: 24_000, startTime: 0))
        try playback.play()
        device.advance(frames: 12_000)
        #expect(abs(playback.position - 0.5) < 1e-6)
        playback.stop()

        try playback.append(AudioTestSupport.chunk(frameCount: 48_000, startTime: 0))
        try playback.seek(to: 5, resume: true)
        try playback.seek(to: 6, resume: false)
        try playback.append(AudioTestSupport.chunk(frameCount: 48_000, startTime: 2))
        #expect(abs(playback.position - 2.0) < 1e-6)
        try playback.append(AudioTestSupport.chunk(frameCount: 48_000, startTime: 4))
        #expect(abs(playback.position - 6.0) < 1e-6)
        #expect(!playback.isPlaying)
        #expect(!device.isRunning)
        #expect(device.resetFrames.last == 144_000)
        playback.stop()

        try playback.append(AudioTestSupport.chunk(frameCount: 48_000, startTime: 0))
        try playback.seek(to: 5, resume: true)
        playback.pause()
        try playback.append(AudioTestSupport.chunk(frameCount: 48_000, startTime: 2))
        try playback.append(AudioTestSupport.chunk(frameCount: 48_000, startTime: 4))
        #expect(abs(playback.position - 5.0) < 1e-6)
        #expect(!playback.isPlaying)
        #expect(!device.isRunning)
        try playback.play()
        #expect(playback.isPlaying)
        device.advance(frames: 6_000)
        #expect(abs(playback.position - 5.25) < 1e-6)
        playback.stop()
    }

    @Test("Playback recovers from device changes without losing position or audio")
    func deviceChangeRecovery() throws {
        let device = FakeAudioOutputDevice()
        let playback = AudioPlayback(device: device)
        for index in 0..<3 {
            try playback.append(
                AudioTestSupport.chunk(
                    frameCount: 24_000, startTime: Double(index)))
        }
        try playback.play()
        device.advance(frames: 24_000)
        #expect(abs(playback.position - 1.0) < 1e-6)
        let playsBefore = device.playCount
        device.simulateConfigurationChange()
        #expect(device.configureCount >= 2)
        #expect(abs(playback.position - 1.0) < 1e-6)
        #expect(abs(playback.duration - 3.0) < 1e-9)
        #expect(playback.isPlaying)
        #expect(device.isRunning)
        #expect(device.resetFrames.last == 24_000)
        #expect(device.playCount == playsBefore + 1)
        #expect(device.queuedCount <= 3)
        #expect(device.peakQueuedCount <= 3)
        let slice = try #require(device.scheduledSlices.last)
        #expect(slice.endFrame <= 72_000)
        device.advance(frames: 24_000)
        #expect(abs(playback.position - 2.0) < 1e-6)
        playback.stop()

        let failedDevice = FakeAudioOutputDevice()
        let failedPlayback = AudioPlayback(device: failedDevice)
        for index in 0..<3 {
            try failedPlayback.append(
                AudioTestSupport.chunk(
                    frameCount: 24_000, startTime: Double(index)))
        }
        try failedPlayback.play()
        failedDevice.advance(frames: 24_000)
        var errors: [AudioError] = []
        failedPlayback.onError = { errors.append($0) }
        failedDevice.configureError = .deviceFailure("device gone")
        failedDevice.simulateConfigurationChange()
        #expect(errors == [.deviceFailure("device gone")])
        #expect(abs(failedPlayback.position - 1.0) < 1e-6)
        #expect(abs(failedPlayback.duration - 3.0) < 1e-9)
        #expect(!failedPlayback.isPlaying)
        #expect(!failedDevice.isRunning)
        failedDevice.configureError = nil
        try failedPlayback.play()
        #expect(failedPlayback.isPlaying)
        #expect(failedDevice.isRunning)
        #expect(failedDevice.resetFrames.last == 24_000)
        failedDevice.advance(frames: 24_000)
        #expect(abs(failedPlayback.position - 2.0) < 1e-6)
        failedPlayback.stop()

        let pausedDevice = FakeAudioOutputDevice()
        let pausedPlayback = AudioPlayback(device: pausedDevice)
        for index in 0..<3 {
            try pausedPlayback.append(
                AudioTestSupport.chunk(
                    frameCount: 24_000, startTime: Double(index)))
        }
        try pausedPlayback.play()
        pausedDevice.advance(frames: 24_000)
        pausedPlayback.pause()
        let playsBeforePauseChange = pausedDevice.playCount
        pausedDevice.simulateConfigurationChange()
        #expect(abs(pausedPlayback.position - 1.0) < 1e-6)
        #expect(!pausedPlayback.isPlaying)
        #expect(!pausedDevice.isRunning)
        #expect(pausedDevice.playCount == playsBeforePauseChange)
        #expect(pausedDevice.resetFrames.last == 24_000)
        try pausedPlayback.play()
        #expect(pausedDevice.playCount == playsBeforePauseChange + 1)
        pausedDevice.advance(frames: 24_000)
        #expect(abs(pausedPlayback.position - 2.0) < 1e-6)
        pausedPlayback.stop()
    }

    @Test("Two hundred rapid seeks stay bounded and end within 50 ms of the target")
    func rapidSeeks() throws {
        let device = FakeAudioOutputDevice()
        let playback = AudioPlayback(device: device)
        for index in 0..<20 {
            try playback.append(
                AudioTestSupport.chunk(
                    frameCount: 72_000, startTime: Double(index) * 3))
        }
        try playback.play()
        var lastTarget = 0.0
        let start = DispatchTime.now().uptimeNanoseconds
        for index in 0..<200 {
            lastTarget = Double((index * 37 + 11) % 5_900) / 100
            try playback.seek(to: lastTarget, resume: true)
        }
        let elapsedMilliseconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        print("METRIC rapid_seeks_200_ms=\(String(format: "%.2f", elapsedMilliseconds))")
        #expect(abs(playback.position - lastTarget) <= 0.05)
        #expect(abs(Double(device.position) / 24_000 - lastTarget) <= 0.05)
        #expect(device.peakQueuedCount <= 3)
        #expect(device.queuedCount <= 3)
        #expect(device.scheduledSlices.count <= 3 + 200 * 3)
        playback.stop()
    }

    @Test("After finish, seeking to or beyond the end ends once")
    func finishSeekToEnd() throws {
        let device = FakeAudioOutputDevice()
        let playback = AudioPlayback(device: device)
        try playback.append(AudioTestSupport.chunk(frameCount: 24_000, startTime: 0))
        var ends = 0
        playback.onEnd = { ends += 1 }
        try playback.play()
        device.advance(frames: 12_000)
        playback.finish()
        try playback.seek(to: 1.0, resume: true)
        #expect(abs(playback.position - 1.0) < 1e-6)
        #expect(!playback.isPlaying)
        #expect(!device.isRunning)
        #expect(ends == 1)
        try playback.seek(to: 1.0, resume: true)
        #expect(ends == 1)
        try playback.seek(to: 3.0, resume: true)
        #expect(abs(playback.position - 1.0) < 1e-6)
        #expect(!playback.isPlaying)
        #expect(ends == 1)
        try playback.seek(to: 0, resume: true)
        #expect(playback.isPlaying)
        device.advance(frames: 24_000)
        #expect(ends == 2)
        #expect(abs(playback.position - 1.0) < 1e-6)
        #expect(!playback.isPlaying)
        playback.stop()
    }

    @Test("Finish while waiting beyond received audio ends once at the end")
    func finishWhileWaitingBeyondAudio() throws {
        let device = FakeAudioOutputDevice()
        let playback = AudioPlayback(device: device)
        try playback.append(AudioTestSupport.chunk(frameCount: 24_000, startTime: 0))
        var ends = 0
        playback.onEnd = { ends += 1 }
        try playback.seek(to: 2, resume: true)
        #expect(abs(playback.position - 1.0) < 1e-6)
        playback.finish()
        #expect(ends == 1)
        #expect(abs(playback.position - 1.0) < 1e-6)
        #expect(!playback.isPlaying)
        try playback.seek(to: 2, resume: true)
        #expect(ends == 1)
        #expect(abs(playback.position - 1.0) < 1e-6)
        try playback.seek(to: 0, resume: true)
        #expect(playback.isPlaying)
        device.advance(frames: 24_000)
        #expect(ends == 2)
        #expect(!playback.isPlaying)
        playback.stop()
    }

    @Test("Playback handles a configuration change while configure or play is starting")
    func configurationChangeDuringOutputStart() throws {
        let configureDevice = FakeAudioOutputDevice()
        configureDevice.onConfigure = {
            configureDevice.onConfigure = nil
            configureDevice.simulateConfigurationChange()
        }
        let configurePlayback = AudioPlayback(device: configureDevice)
        try configurePlayback.append(AudioTestSupport.chunk(frameCount: 24_000, startTime: 0))
        try configurePlayback.play()
        #expect(configureDevice.configureCount == 2)
        #expect(configureDevice.isRunning)
        #expect(configurePlayback.isPlaying)
        configureDevice.advance(frames: 12_000)
        #expect(abs(configurePlayback.position - 0.5) < 1e-6)
        configurePlayback.stop()

        let playDevice = FakeAudioOutputDevice()
        playDevice.onPlay = {
            playDevice.onPlay = nil
            playDevice.simulateConfigurationChange()
        }
        let playPlayback = AudioPlayback(device: playDevice)
        try playPlayback.append(AudioTestSupport.chunk(frameCount: 24_000, startTime: 0))
        try playPlayback.play()
        #expect(playDevice.playCount == 2)
        #expect(playDevice.isRunning)
        #expect(playPlayback.isPlaying)
        playDevice.advance(frames: 12_000)
        #expect(abs(playPlayback.position - 0.5) < 1e-6)
        playPlayback.stop()

        let configureFailDevice = FakeAudioOutputDevice()
        configureFailDevice.onConfigure = {
            configureFailDevice.onConfigure = nil
            configureFailDevice.configureError = .deviceFailure("starting conflict")
            configureFailDevice.simulateConfigurationChange()
        }
        let configureFailPlayback = AudioPlayback(device: configureFailDevice)
        var configureErrors: [AudioError] = []
        configureFailPlayback.onError = { configureErrors.append($0) }
        try configureFailPlayback.append(AudioTestSupport.chunk(frameCount: 24_000, startTime: 0))
        try configureFailPlayback.play()
        #expect(configureErrors == [.deviceFailure("starting conflict")])
        #expect(!configureFailPlayback.isPlaying)
        #expect(!configureFailDevice.isRunning)
        #expect(abs(configureFailPlayback.duration - 1.0) < 1e-9)
        ensurePlaybackRecovers(configureFailPlayback, configureFailDevice)
        configureFailPlayback.stop()

        let playFailDevice = FakeAudioOutputDevice()
        playFailDevice.onPlay = {
            playFailDevice.onPlay = nil
            playFailDevice.configureError = .deviceFailure("playing conflict")
            playFailDevice.simulateConfigurationChange()
        }
        let playFailPlayback = AudioPlayback(device: playFailDevice)
        var playErrors: [AudioError] = []
        playFailPlayback.onError = { playErrors.append($0) }
        try playFailPlayback.append(AudioTestSupport.chunk(frameCount: 24_000, startTime: 0))
        try playFailPlayback.play()
        #expect(playErrors == [.deviceFailure("playing conflict")])
        #expect(!playFailPlayback.isPlaying)
        #expect(!playFailDevice.isRunning)
        #expect(abs(playFailPlayback.duration - 1.0) < 1e-9)
        ensurePlaybackRecovers(playFailPlayback, playFailDevice)
        playFailPlayback.stop()
    }

    private func ensurePlaybackRecovers(
        _ playback: AudioPlayback,
        _ device: FakeAudioOutputDevice
    ) {
        device.configureError = nil
        do {
            try playback.play()
        } catch {
            Issue.record("recovery play failed: \(error)")
            return
        }
        #expect(playback.isPlaying)
        #expect(device.isRunning)
        device.advance(frames: 12_000)
        #expect(playback.position > 0.4)
    }

    @Test("Play before the first audio is remembered and pause takes it back")
    func playBeforeAudio() throws {
        let device = FakeAudioOutputDevice()
        let playback = AudioPlayback(device: device)
        try playback.play()
        #expect(!playback.isPlaying)
        #expect(device.playCount == 0)
        try playback.append(AudioTestSupport.chunk(frameCount: 24_000, startTime: 0))
        #expect(playback.isPlaying)
        #expect(device.isRunning)
        #expect(device.playCount == 1)
        #expect(device.queuedCount == 1)
        device.advance(frames: 12_000)
        #expect(abs(playback.position - 0.5) < 1e-6)
        playback.stop()

        try playback.play()
        playback.pause()
        try playback.append(AudioTestSupport.chunk(frameCount: 24_000, startTime: 0))
        #expect(!playback.isPlaying)
        #expect(!device.isRunning)
        #expect(device.playCount == 1)
        playback.stop()
    }

    @Test("Seeking before audio waits and a zero seek clears the wait")
    func seekBeforeAudio() throws {
        let device = FakeAudioOutputDevice()
        let playback = AudioPlayback(device: device)
        try playback.seek(to: 1, resume: true)
        #expect(playback.position == 0)
        #expect(playback.duration == 0)
        try playback.seek(to: 0, resume: false)
        try playback.append(AudioTestSupport.chunk(frameCount: 48_000, startTime: 0))
        #expect(playback.position == 0)
        #expect(!playback.isPlaying)
        playback.stop()

        try playback.seek(to: 1, resume: false)
        try playback.append(AudioTestSupport.chunk(frameCount: 48_000, startTime: 0))
        #expect(abs(playback.position - 1.0) < 1e-6)
        #expect(!playback.isPlaying)
        #expect(device.resetFrames.last == 24_000)
        playback.stop()
    }

    @Test("Stale queued configuration change is ignored after a new start")
    func staleConfigurationChangeAfterNewStart() async throws {
        let device = FakeAudioOutputDevice()
        let playback = AudioPlayback(device: device)
        try playback.append(AudioTestSupport.chunk(frameCount: 24_000, startTime: 0))
        try playback.play()
        let stale = try #require(device.onConfigurationChange)
        Task { @MainActor in stale() }
        playback.stop()
        try playback.append(AudioTestSupport.chunk(frameCount: 24_000, startTime: 0))
        try playback.play()
        let configureBefore = device.configureCount
        let playBefore = device.playCount
        let scheduledBefore = device.scheduledSlices.count
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(playback.isPlaying)
        #expect(device.isRunning)
        #expect(device.configureCount == configureBefore)
        #expect(device.playCount == playBefore)
        #expect(device.scheduledSlices.count == scheduledBefore)
        #expect(abs(playback.position) < 1e-6)
        playback.stop()
    }

    @Test("Stale queued completion and end signals do not affect a new start")
    func staleCompletionAndEndAfterNewStart() async throws {
        let device = FakeAudioOutputDevice()
        let playback = AudioPlayback(device: device)
        try playback.append(AudioTestSupport.chunk(frameCount: 24_000, startTime: 0))
        try playback.play()
        let staleCompletion = try #require(device.lastCompletion)
        Task { @MainActor in staleCompletion() }
        playback.stop()
        for index in 0..<4 {
            try playback.append(
                AudioTestSupport.chunk(frameCount: 2_400, startTime: Double(index) * 0.1))
        }
        var ends = 0
        playback.onEnd = { ends += 1 }
        try playback.play()
        let scheduledBefore = device.scheduledSlices.count
        #expect(device.queuedCount == 3)
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(playback.isPlaying)
        #expect(device.queuedCount == 3)
        #expect(device.scheduledSlices.count == scheduledBefore)
        #expect(ends == 0)
        #expect(abs(playback.position) < 1e-6)
        playback.finish()
        for _ in 0..<4 {
            device.advance(frames: 2_400)
        }
        #expect(ends == 1)
        #expect(!playback.isPlaying)
        #expect(abs(playback.position - 0.4) < 1e-6)
        try playback.seek(to: 0, resume: true)
        #expect(playback.isPlaying)
        for _ in 0..<4 {
            device.advance(frames: 2_400)
        }
        #expect(ends == 2)
        #expect(!playback.isPlaying)
        playback.stop()
        #expect(playback.position == 0)
    }

    @Test("Position resets after stop, seek, and a new start")
    func positionAfterStopSeekAndNewStart() throws {
        let device = FakeAudioOutputDevice()
        let playback = AudioPlayback(device: device)
        try playback.append(AudioTestSupport.chunk(frameCount: 24_000, startTime: 0))
        try playback.play()
        device.advance(frames: 12_000)
        #expect(abs(playback.position - 0.5) < 1e-6)
        playback.stop()
        #expect(playback.position == 0)
        try playback.append(AudioTestSupport.chunk(frameCount: 24_000, startTime: 0))
        try playback.play()
        #expect(playback.position == 0)
        try playback.seek(to: 0.5, resume: true)
        #expect(abs(playback.position - 0.5) < 1e-6)
        device.advance(frames: 6_000)
        #expect(abs(playback.position - 0.75) < 1e-6)
        playback.stop()
        try playback.append(AudioTestSupport.chunk(frameCount: 24_000, startTime: 0))
        try playback.play()
        #expect(playback.position == 0)
        playback.stop()
    }

    @Test("Playback reports device failures and ignores stale completions")
    func failurePathsAndStaleCompletions() throws {
        let device = FakeAudioOutputDevice()
        let playback = AudioPlayback(device: device)
        playback.pause()
        playback.stop()
        playback.finish()
        #expect(throws: AudioError.playbackFinished) {
            try playback.append(AudioTestSupport.chunk(frameCount: 100, startTime: 0))
        }
        playback.stop()

        device.configureError = .deviceFailure("no output")
        try playback.append(AudioTestSupport.chunk(frameCount: 24_000, startTime: 0))
        #expect(throws: AudioError.deviceFailure("no output")) {
            try playback.play()
        }
        #expect(abs(playback.duration - 1.0) < 1e-9)
        #expect(!playback.isPlaying)
        #expect(device.playCount == 0)
        device.configureError = nil
        try playback.play()
        #expect(playback.isPlaying)
        #expect(device.playCount == 1)
        playback.stop()

        device.playError = .deviceFailure("cannot play")
        try playback.append(AudioTestSupport.chunk(frameCount: 24_000, startTime: 0))
        #expect(throws: AudioError.deviceFailure("cannot play")) {
            try playback.play()
        }
        #expect(abs(playback.duration - 1.0) < 1e-9)
        #expect(!playback.isPlaying)
        device.playError = nil
        try playback.play()
        #expect(device.playCount == 2)
        let stale = try #require(device.lastCompletion)
        try playback.seek(to: 0.5, resume: true)
        let scheduledAfterSeek = device.scheduledSlices.count
        stale()
        #expect(device.scheduledSlices.count == scheduledAfterSeek)
        #expect(device.peakQueuedCount <= 3)
        playback.stop()
    }
}

@MainActor
@Suite("Offline audio playback")
struct OfflineAudioPlaybackTests {
    @Test("Offline playback preserves pitch at 200 percent and reports audio time")
    func offlinePlaybackSpeedAndPitch() throws {
        let device = AVAudioOutputDevice(offline: true)
        let playback = AudioPlayback(device: device)
        try playback.append(
            SpeechAudioChunk(
                samples: AudioTestSupport.tone(
                    sampleRate: 24_000, frameCount: 12_000, frequency: 440, amplitude: 0.5),
                sampleRate: 24_000,
                startTime: 0,
                words: []))
        try playback.append(
            SpeechAudioChunk(
                samples: AudioTestSupport.tone(
                    sampleRate: 24_000, frameCount: 12_000, frequency: 440, amplitude: 0.5,
                    startFrame: 12_000),
                sampleRate: 24_000,
                startTime: 0.5,
                words: []))
        playback.speed = 2.0
        try playback.play()
        let output = try device.renderOffline(frames: 12_000)
        #expect(output.count == 12_000)
        #expect(AudioTestSupport.maxAbs(output) > 0.2)
        let frequency = frequencyEstimate(output, sampleRate: 24_000)
        #expect(abs(frequency - 440) < 25)
        #expect(playback.position > 0.8)
        #expect(playback.position <= 1.15)
        try playback.seek(to: 0.25, resume: true)
        #expect(abs(playback.position - 0.25) <= 0.05)
        let afterSeek = try device.renderOffline(frames: 6_000)
        #expect(afterSeek.count == 6_000)
        #expect(AudioTestSupport.maxAbs(afterSeek) > 0.2)
        let seekFrequency = frequencyEstimate(afterSeek, sampleRate: 24_000)
        #expect(abs(seekFrequency - 440) < 25)
        #expect(playback.position > 0.6)
        playback.stop()
    }

    @Test("Offline position resets after stop, seek, and a new start")
    func offlinePositionAfterStopAndNewStart() throws {
        let device = AVAudioOutputDevice(offline: true)
        let playback = AudioPlayback(device: device)
        try playback.append(AudioTestSupport.chunk(frameCount: 24_000, startTime: 0))
        try playback.play()
        let first = try device.renderOffline(frames: 4_800)
        #expect(first.count == 4_800)
        #expect(playback.position > 0.05)
        playback.stop()
        #expect(playback.position == 0)

        try playback.append(AudioTestSupport.chunk(frameCount: 24_000, startTime: 0))
        try playback.play()
        #expect(abs(playback.position) < 0.001)
        let second = try device.renderOffline(frames: 4_800)
        #expect(second.count == 4_800)
        #expect(playback.position > 0.05)
        #expect(playback.position < 0.35)

        try playback.seek(to: 0.5, resume: true)
        #expect(abs(playback.position - 0.5) <= 0.05)
        let third = try device.renderOffline(frames: 4_800)
        #expect(third.count == 4_800)
        #expect(playback.position > 0.6)
        #expect(playback.position < 0.85)
        playback.stop()
        #expect(playback.position == 0)
    }

    @Test("Offline playback slows to 50 percent without changing pitch")
    func offlineSlowPitch() throws {
        let device = AVAudioOutputDevice(offline: true)
        let playback = AudioPlayback(device: device)
        try playback.append(
            SpeechAudioChunk(
                samples: AudioTestSupport.tone(
                    sampleRate: 24_000, frameCount: 24_000, frequency: 440, amplitude: 0.5),
                sampleRate: 24_000,
                startTime: 0,
                words: []))
        playback.speed = 0.5
        try playback.play()
        let output = try device.renderOffline(frames: 6_000)
        #expect(output.count == 6_000)
        #expect(AudioTestSupport.maxAbs(output) > 0.2)
        let frequency = frequencyEstimate(output, sampleRate: 24_000)
        #expect(abs(frequency - 440) < 25)
        #expect(playback.position > 0.1)
        #expect(playback.position < 0.4)
        playback.stop()
    }
}
