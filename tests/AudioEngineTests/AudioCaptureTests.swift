import Foundation
import Testing
@testable import AmapoaniSpeech

@MainActor
private func emitTone(
    _ device: FakeAudioInputDevice,
    sampleRate: Double,
    seconds: Double,
    frequency: Double = 440,
    amplitude: Float = 0.5,
    tapSize: Int = 2_048
) {
    let count = Int(sampleRate * seconds)
    let samples = AudioTestSupport.tone(
        sampleRate: sampleRate, frameCount: count, frequency: frequency, amplitude: amplitude)
    var offset = 0
    while offset < count {
        let end = min(count, offset + tapSize)
        device.emit(Array(samples[offset..<end]))
        offset = end
    }
}

@MainActor
@Suite("Audio capture")
struct AudioCaptureTests {
    @Test("Capture records readable 16 kHz mono samples with level and elapsed time")
    func recordsReadableSamplesAndMetadata() async throws {
        let device = FakeAudioInputDevice(format: AudioFormat(sampleRate: 48_000, channels: 1))
        let capture = AudioCapture(device: device)
        try capture.resume()
        #expect(capture.state == .recording)
        #expect(device.startCount == 1)
        #expect(device.isRunning)

        emitTone(device, sampleRate: 48_000, seconds: 1)
        let recorded = await AudioTestSupport.waitFor { capture.frameCount >= 15_998 }
        #expect(recorded)
        try? await Task.sleep(nanoseconds: 20_000_000)
        #expect(abs(capture.frameCount - 16_000) <= 2)
        #expect(abs(capture.elapsed - 1.0) < 0.001)
        #expect(capture.level > 0.1)
        #expect(capture.state == .recording)

        let first = capture.samples(in: 0..<1_000)
        let middle = capture.samples(in: 8_000..<9_000)
        #expect(first.count == 1_000)
        #expect(middle.count == 1_000)
        #expect(AudioTestSupport.rms(first) > 0.15)
        #expect(AudioTestSupport.rms(middle) > 0.15)
        #expect(capture.samples(in: 16_000..<17_000).isEmpty)
        #expect(capture.samples(in: 500..<500).isEmpty)
        #expect(capture.data(in: 0..<100).count == 400)
        #expect(capture.data(in: 0..<400).count == 1_600)

        let countBeforePause = capture.frameCount
        capture.pause()
        #expect(capture.state == .paused)
        #expect(device.stopCount == 1)
        #expect(!device.isRunning)
        device.emit(Array(repeating: 0.5, count: 4_800))
        try? await Task.sleep(nanoseconds: 20_000_000)
        #expect(capture.frameCount == countBeforePause)
        #expect(abs(capture.elapsed - Double(countBeforePause) / 16_000) < 0.0001)

        try capture.resume()
        #expect(capture.state == .recording)
        #expect(device.startCount == 2)
        emitTone(device, sampleRate: 48_000, seconds: 0.5)
        let continued = await AudioTestSupport.waitFor { capture.frameCount >= countBeforePause + 7_998 }
        #expect(continued)
        try? await Task.sleep(nanoseconds: 20_000_000)
        #expect(abs(capture.frameCount - (countBeforePause + 8_000)) <= 2)
        #expect(AudioTestSupport.rms(capture.samples(in: countBeforePause..<(countBeforePause + 1_000))) > 0.15)

        try capture.resume()
        #expect(device.startCount == 2)
        capture.pause()
        capture.pause()
        #expect(device.stopCount == 2)

        capture.reset()
        #expect(capture.state == .idle)
        #expect(capture.frameCount == 0)
        #expect(capture.elapsed == 0)
        #expect(capture.level == 0)
        #expect(capture.samples().isEmpty)
        capture.reset()
        #expect(capture.state == .idle)
    }

    @Test("Capture keeps quiet audio without an energy threshold")
    func keepsQuietAudio() async throws {
        let device = FakeAudioInputDevice(format: AudioFormat(sampleRate: 16_000, channels: 1))
        let capture = AudioCapture(device: device)
        try capture.resume()
        let quiet = AudioTestSupport.tone(
            sampleRate: 16_000, frameCount: 6_400, frequency: 440, amplitude: 0.00001)
        device.emit(quiet, format: AudioFormat(sampleRate: 16_000, channels: 1))
        let recorded = await AudioTestSupport.waitFor { capture.frameCount >= 6_398 }
        #expect(recorded)
        try? await Task.sleep(nanoseconds: 20_000_000)
        #expect(capture.frameCount == 6_400)
        let saved = capture.samples()
        #expect(saved.count == 6_400)
        #expect(AudioTestSupport.maxAbs(saved) > 0.000005)
        #expect(SpeechAudioGate.shouldTranscribe(samples: saved))
    }

    @Test("Capture survives device changes and pauses with a clear state when input is gone")
    func deviceChangePreservesAudio() async throws {
        let device = FakeAudioInputDevice(format: AudioFormat(sampleRate: 48_000, channels: 1))
        let capture = AudioCapture(device: device)
        try capture.resume()
        emitTone(device, sampleRate: 48_000, seconds: 1, amplitude: 0.5)
        #expect(await AudioTestSupport.waitFor { capture.frameCount >= 15_998 })
        try? await Task.sleep(nanoseconds: 20_000_000)
        #expect(abs(capture.frameCount - 16_000) <= 2)

        device.changeFormat(AudioFormat(sampleRate: 44_100, channels: 1))
        #expect(capture.state == .recording)
        #expect(device.startCount == 2)
        #expect(device.isRunning)
        emitTone(device, sampleRate: 44_100, seconds: 1, amplitude: 0.25)
        #expect(await AudioTestSupport.waitFor { capture.frameCount >= 31_998 })
        try? await Task.sleep(nanoseconds: 20_000_000)
        #expect(abs(capture.frameCount - 32_000) <= 2)
        #expect(AudioTestSupport.rms(capture.samples(in: 0..<1_000)) > 0.15)
        #expect(AudioTestSupport.rms(capture.samples(in: 31_000..<32_000)) > 0.08)

        device.changeFormat(nil)
        #expect(capture.state == .inputUnavailable)
        #expect(!device.isRunning)
        #expect(abs(capture.frameCount - 32_000) <= 2)
        #expect(AudioTestSupport.rms(capture.samples(in: 0..<1_000)) > 0.15)

        device.format = AudioFormat(sampleRate: 44_100, channels: 1)
        try capture.resume()
        #expect(capture.state == .recording)
        #expect(device.startCount == 3)
        emitTone(device, sampleRate: 44_100, seconds: 0.5)
        #expect(await AudioTestSupport.waitFor { capture.frameCount >= 39_998 })
        try? await Task.sleep(nanoseconds: 20_000_000)
        #expect(abs(capture.frameCount - 40_000) <= 2)
        capture.pause()
    }

    @Test("Capture reports failed restarts and keeps captured audio")
    func failedRestartKeepsAudio() async throws {
        let device = FakeAudioInputDevice(format: AudioFormat(sampleRate: 48_000, channels: 1))
        let capture = AudioCapture(device: device)
        try capture.resume()
        emitTone(device, sampleRate: 48_000, seconds: 0.5)
        #expect(await AudioTestSupport.waitFor { capture.frameCount >= 7_998 })
        try? await Task.sleep(nanoseconds: 20_000_000)
        let before = capture.frameCount

        device.startError = .deviceFailure("microphone busy")
        device.changeFormat(AudioFormat(sampleRate: 48_000, channels: 1))
        #expect(capture.state == .inputUnavailable)
        #expect(capture.frameCount == before)
        #expect(!device.isRunning)
        #expect(AudioTestSupport.rms(capture.samples(in: 0..<1_000)) > 0.15)

        device.startError = nil
        try capture.resume()
        #expect(capture.state == .recording)
        emitTone(device, sampleRate: 48_000, seconds: 0.5)
        #expect(await AudioTestSupport.waitFor { capture.frameCount >= before + 7_998 })
        try? await Task.sleep(nanoseconds: 20_000_000)
        #expect(abs(capture.frameCount - before - 8_000) <= 2)
        capture.pause()
    }

    @Test("Capture reports unavailable input and device start failures")
    func resumeFailurePaths() throws {
        let device = FakeAudioInputDevice(format: nil)
        let capture = AudioCapture(device: device)
        #expect(throws: AudioError.noInputDevice) {
            try capture.resume()
        }
        #expect(capture.state == .inputUnavailable)
        #expect(device.startCount == 0)

        device.format = AudioFormat(sampleRate: 48_000, channels: 1)
        device.startError = .deviceFailure("cannot start")
        #expect(throws: AudioError.deviceFailure("cannot start")) {
            try capture.resume()
        }
        #expect(capture.state == .inputUnavailable)
        #expect(device.startCount == 1)
        device.startError = nil
        try capture.resume()
        #expect(capture.state == .recording)
        #expect(device.startCount == 2)
        capture.pause()
        capture.reset()
    }

    @Test("Queued loss callback survives reset before main actor delivery")
    func queuedLossSurvivesReset() async throws {
        let device = FakeAudioInputDevice(format: AudioFormat(sampleRate: 16_000, channels: 1))
        let capture = AudioCapture(
            device: device, timeLimitMinutes: 10, ringCapacity: 4_096)
        var reported: [Int] = []
        capture.onFramesLost = { reported.append($0) }
        try capture.resume()
        let overflow = [Float](repeating: 0.25, count: 4_196)
        device.emit(overflow, format: AudioFormat(sampleRate: 16_000, channels: 1))
        blockCurrentThread(milliseconds: 50)
        #expect(capture.droppedFrames == 100)
        capture.reset()
        #expect(capture.droppedFrames == 0)
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(reported == [100])
    }

    @Test("Queued limit from an old recording does not stop a new recording")
    func queuedLimitDoesNotStopNewRecording() async throws {
        let device = FakeAudioInputDevice(format: AudioFormat(sampleRate: 16_000, channels: 1))
        let capture = AudioCapture(
            device: device, maximumFrames: 8_000, ringCapacity: 16_000)
        var limits = 0
        capture.onTimeLimitReached = { limits += 1 }
        try capture.resume()
        device.emit(
            [Float](repeating: 0.25, count: 8_000),
            format: AudioFormat(sampleRate: 16_000, channels: 1))
        blockCurrentThread(milliseconds: 50)
        #expect(capture.frameCount == 8_000)
        capture.reset()
        try capture.resume()
        let startsAfterNewResume = device.startCount
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(capture.state == .recording)
        #expect(device.isRunning)
        #expect(device.startCount == startsAfterNewResume)
        #expect(limits == 0)
        capture.reset()
    }

    @Test("Queued loss from an old recording is not reported in a new recording")
    func queuedLossNotReportedInNewRecording() async throws {
        let device = FakeAudioInputDevice(format: AudioFormat(sampleRate: 16_000, channels: 1))
        let capture = AudioCapture(
            device: device, timeLimitMinutes: 10, ringCapacity: 4_096)
        var reported: [Int] = []
        capture.onFramesLost = { reported.append($0) }
        try capture.resume()
        device.emit(
            [Float](repeating: 0.25, count: 4_196),
            format: AudioFormat(sampleRate: 16_000, channels: 1))
        blockCurrentThread(milliseconds: 50)
        capture.reset()
        try capture.resume()
        device.emit(
            [Float](repeating: 0.25, count: 4_133),
            format: AudioFormat(sampleRate: 16_000, channels: 1))
        try await Task.sleep(nanoseconds: 80_000_000)
        #expect(capture.droppedFrames == 37)
        #expect(reported == [37])
        capture.reset()
    }

    @Test("Stale configuration-change callback from an old recording is ignored")
    func staleConfigurationChangeIgnored() async throws {
        let device = FakeAudioInputDevice(format: AudioFormat(sampleRate: 48_000, channels: 1))
        let capture = AudioCapture(device: device)
        try capture.resume()
        let stale = try #require(device.onConfigurationChange)
        Task { @MainActor in stale() }
        capture.reset()
        try capture.resume()
        let startsAfterResume = device.startCount
        let epochsBefore = device.startCount
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(capture.state == .recording)
        #expect(device.isRunning)
        #expect(device.startCount == startsAfterResume)
        #expect(device.startCount == epochsBefore)
        capture.reset()
    }

    @Test("Capture stops at its frame limit")
    func stopsAtFrameLimit() async throws {
        let device = FakeAudioInputDevice(format: AudioFormat(sampleRate: 16_000, channels: 1))
        let capture = AudioCapture(device: device, maximumFrames: 8_000)
        try capture.resume()
        let input = AudioTestSupport.tone(
            sampleRate: 16_000, frameCount: 16_000, frequency: 440, amplitude: 0.5)
        device.emit(Array(input[0..<8_000]))
        device.emit(Array(input[8_000..<16_000]))
        #expect(await AudioTestSupport.waitFor { capture.frameCount >= 8_000 })
        try? await Task.sleep(nanoseconds: 30_000_000)
        #expect(capture.frameCount == 8_000)
        #expect(capture.samples().count == 8_000)
        capture.reset()
    }

    @Test("Capture drops are counted, reported once on main, and reset clears them")
    func droppedFramesAreCountedAndReportedOnce() async throws {
        let device = FakeAudioInputDevice(format: AudioFormat(sampleRate: 16_000, channels: 1))
        let capture = AudioCapture(
            device: device, timeLimitMinutes: 10, ringCapacity: 4_096)
        var reported: [Int] = []
        var reportedOnMain: [Bool] = []
        capture.onFramesLost = { count in
            reported.append(count)
            reportedOnMain.append(Thread.isMainThread)
        }
        try capture.resume()
        let overflow = [Float](repeating: 0.25, count: 4_196)
        device.emit(overflow, format: AudioFormat(sampleRate: 16_000, channels: 1))
        #expect(capture.droppedFrames == 100)
        #expect(await AudioTestSupport.waitFor { reported.count == 1 })
        #expect(reported.first == 100)
        #expect(reportedOnMain.first == true)
        #expect(capture.state == .recording)
        #expect(await AudioTestSupport.waitFor { capture.frameCount >= 4_096 })
        let firstKept = capture.frameCount

        device.emit(overflow, format: AudioFormat(sampleRate: 16_000, channels: 1))
        #expect(await AudioTestSupport.waitFor { capture.frameCount >= firstKept + 4_096 })
        try? await Task.sleep(nanoseconds: 30_000_000)
        #expect(capture.droppedFrames >= 200)
        #expect(reported.count == 1)
        #expect(capture.state == .recording)
        #expect(capture.frameCount > firstKept)

        capture.reset()
        #expect(capture.droppedFrames == 0)
        #expect(capture.state == .idle)
        #expect(capture.samples().isEmpty)

        try capture.resume()
        device.emit(overflow, format: AudioFormat(sampleRate: 16_000, channels: 1))
        #expect(await AudioTestSupport.waitFor { reported.count == 2 })
        #expect(reported.last == 100)
        capture.reset()
        #expect(capture.droppedFrames == 0)
    }

    @Test("Default ring holds at least two seconds at 96 kHz stereo without loss")
    func defaultRingCapacity() async throws {
        #expect(CapturePipeline.defaultRingCapacity >= 2 * 96_000 * 2)
        let device = FakeAudioInputDevice(format: AudioFormat(sampleRate: 96_000, channels: 2))
        let capture = AudioCapture(device: device, timeLimitMinutes: 10)
        try capture.resume()
        let chunk = AudioTestSupport.tone(
            sampleRate: 96_000, frameCount: 2_048, frequency: 440, amplitude: 0.5)
        let chunks = Int((2.0 * 96_000) / 2_048)
        for _ in 0..<chunks {
            device.emit(chunk, format: AudioFormat(sampleRate: 96_000, channels: 2))
        }
        let expected = Int(floor(Double(chunks * 2_048) * 16_000 / 96_000))
        #expect(await AudioTestSupport.waitFor(timeout: 3) { capture.frameCount >= expected - 2 })
        #expect(capture.droppedFrames == 0)
        #expect(abs(capture.frameCount - expected) <= 2)
        capture.reset()
    }

    @Test("Time limit is 1 to 60 minutes and reports once without clearing audio")
    func timeLimitMinutesAndCallback() async throws {
        let lowDevice = FakeAudioInputDevice(format: AudioFormat(sampleRate: 16_000, channels: 1))
        let low = AudioCapture(device: lowDevice, timeLimitMinutes: 0)
        #expect(low.timeLimitMinutes == 1)
        low.reset()
        let highDevice = FakeAudioInputDevice(format: AudioFormat(sampleRate: 16_000, channels: 1))
        let high = AudioCapture(device: highDevice, timeLimitMinutes: 999)
        #expect(high.timeLimitMinutes == 60)
        high.reset()

        let device = FakeAudioInputDevice(format: AudioFormat(sampleRate: 16_000, channels: 1))
        let capture = AudioCapture(device: device, timeLimitMinutes: 1)
        var callbacks = 0
        var onMain = false
        capture.onTimeLimitReached = {
            callbacks += 1
            onMain = Thread.isMainThread
        }
        try capture.resume()
        let total = 60 * 16_000
        let chunk = [Float](repeating: 0.25, count: 16_000)
        var emitted = 0
        while emitted < total {
            device.emit(chunk, format: AudioFormat(sampleRate: 16_000, channels: 1))
            emitted += chunk.count
            let target = emitted
            #expect(await AudioTestSupport.waitFor(timeout: 3) {
                capture.frameCount >= target || capture.state == .paused
            })
        }
        #expect(await AudioTestSupport.waitFor { callbacks == 1 })
        #expect(onMain)
        #expect(capture.state == .paused)
        #expect(capture.frameCount == total)
        let saved = capture.samples()
        #expect(saved.count == total)
        #expect(saved.first == 0.25)
        #expect(saved.last == 0.25)
        device.emit(chunk, format: AudioFormat(sampleRate: 16_000, channels: 1))
        try? await Task.sleep(nanoseconds: 30_000_000)
        #expect(capture.frameCount == total)
        #expect(callbacks == 1)
        capture.reset()
        #expect(capture.state == .idle)
        #expect(capture.frameCount == 0)
        #expect(capture.droppedFrames == 0)
    }

    @Test("A configuration change during resume start is handled")
    func configurationChangeDuringResumeStart() async throws {
        let device = FakeAudioInputDevice(format: AudioFormat(sampleRate: 48_000, channels: 1))
        device.onStart = {
            device.onStart = nil
            device.changeFormat(AudioFormat(sampleRate: 44_100, channels: 1))
        }
        let capture = AudioCapture(device: device)
        try capture.resume()
        #expect(capture.state == .recording)
        #expect(device.startCount == 2)
        #expect(device.isRunning)
        emitTone(device, sampleRate: 44_100, seconds: 0.5)
        #expect(await AudioTestSupport.waitFor { capture.frameCount >= 7_998 })
        try? await Task.sleep(nanoseconds: 20_000_000)
        #expect(abs(capture.frameCount - 8_000) <= 2)
        capture.reset()

        let pausedDevice = FakeAudioInputDevice(format: AudioFormat(sampleRate: 48_000, channels: 1))
        let pausedCapture = AudioCapture(device: pausedDevice)
        try pausedCapture.resume()
        emitTone(pausedDevice, sampleRate: 48_000, seconds: 0.5)
        #expect(await AudioTestSupport.waitFor { pausedCapture.frameCount >= 7_998 })
        try? await Task.sleep(nanoseconds: 20_000_000)
        let before = pausedCapture.frameCount
        pausedCapture.pause()
        pausedDevice.onStart = {
            pausedDevice.onStart = nil
            pausedDevice.changeFormat(AudioFormat(sampleRate: 44_100, channels: 1))
        }
        try pausedCapture.resume()
        #expect(pausedCapture.state == .recording)
        #expect(pausedDevice.startCount == 3)
        #expect(pausedDevice.isRunning)
        #expect(pausedCapture.frameCount == before)
        emitTone(pausedDevice, sampleRate: 44_100, seconds: 0.5)
        #expect(await AudioTestSupport.waitFor { pausedCapture.frameCount >= before + 7_998 })
        try? await Task.sleep(nanoseconds: 20_000_000)
        #expect(abs(pausedCapture.frameCount - before - 8_000) <= 2)
        pausedCapture.reset()
    }

    @Test("Input disappearing during start leaves a clear non-recording state")
    func inputDisappearsDuringStart() throws {
        let device = FakeAudioInputDevice(format: AudioFormat(sampleRate: 48_000, channels: 1))
        device.onStart = {
            device.onStart = nil
            device.changeFormat(nil)
        }
        let capture = AudioCapture(device: device)
        try capture.resume()
        #expect(capture.state == .inputUnavailable)
        #expect(!device.isRunning)
        #expect(capture.frameCount == 0)
        capture.reset()
        #expect(capture.state == .idle)
    }

    @Test("Capture stops the device when released while recording")
    func deinitStopsDevice() throws {
        let device = FakeAudioInputDevice(format: AudioFormat(sampleRate: 48_000, channels: 1))
        var capture: AudioCapture? = AudioCapture(device: device)
        try capture?.resume()
        #expect(device.isRunning)
        capture = nil
        #expect(!device.isRunning)
        #expect(device.stopCount == 1)
    }

    @Test("Audio callback allocates no memory and holds its lock under 50 microseconds")
    func realtimeCallbackBudget() async throws {
        let device = FakeAudioInputDevice(format: AudioFormat(sampleRate: 48_000, channels: 1))
        let capture = AudioCapture(device: device)
        try capture.resume()
        #expect(device.isRunning)
        #expect(capture.state == .recording)

        let count = 2_048
        let source = UnsafeMutablePointer<Float>.allocate(capacity: count)
        fillTone(source, count: count, sampleRate: 48_000)
        defer { source.deallocate() }
        let format = AudioFormat(sampleRate: 48_000, channels: 1)

        let sampleRate = format.sampleRate
        let baseline = AudioTestSupport.countAllocationsDuring {
            for _ in 0..<50 {
                _ = sampleRate
            }
        }
        let measured = AudioTestSupport.countAllocationsDuring {
            for _ in 0..<50 {
                device.emitUnsafe(source, count: count, format: format)
            }
        }
        let extraAllocations = measured - baseline
        print("METRIC capture_callback_allocations_extra=\(extraAllocations)")
        #expect(extraAllocations == 0)
        try? await Task.sleep(nanoseconds: 20_000_000)

        var p99s: [Double] = []
        for _ in 0..<9 {
            var durations = [UInt64](repeating: 0, count: 100)
            for index in 0..<100 {
                let start = DispatchTime.now().uptimeNanoseconds
                device.emitUnsafe(source, count: count, format: format)
                durations[index] = DispatchTime.now().uptimeNanoseconds - start
            }
            let sorted = durations.sorted()
            let percentileIndex = Int((Double(sorted.count) * 0.99).rounded(.up)) - 1
            let p99 = Double(sorted[percentileIndex]) / 1_000
            p99s.append(p99)
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
        let median = p99s.sorted()[p99s.count / 2]
        print("METRIC capture_callback_p99_us_trials=\(p99s.map { String(format: "%.2f", $0) }.joined(separator: ","))")
        print("METRIC capture_callback_p99_us_median=\(String(format: "%.2f", median))")
        #expect(p99s.allSatisfy { $0 < 50 })
        #expect(median < 50)
        capture.pause()
        capture.reset()
    }
}

private func fillTone(_ pointer: UnsafeMutablePointer<Float>, count: Int, sampleRate: Double) {
    for index in 0..<count {
        let phase = 2 * Double.pi * 440 * Double(index) / sampleRate
        pointer[index] = 0.5 * Float(sin(phase))
    }
}
