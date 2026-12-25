import Darwin
import Foundation
import Testing
import Synchronization
import AmapoaniCore
import AmapoaniFeatures
import AmapoaniSpeech
import AmapoaniDesktop

private let threadSanitizerActive: Bool = {
    dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") != nil
}()

private func seconds(_ duration: Duration) -> Double {
    Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
}

@MainActor
private func expectFirstFrameWithinFiftyMilliseconds(
    _ elapsed: Duration,
    baseline: Duration,
    label: String
) {
    let load = systemLoadAverage()
    print(
        "METRIC \(label)_first_frame_ms=\(String(format: "%.1f", seconds(elapsed) * 1_000)) baseline_ms=\(String(format: "%.1f", seconds(baseline) * 1_000)) load=\(String(format: "%.2f", load))")
    if threadSanitizerActive {
        return
    }
    #expect(elapsed < .milliseconds(50) + baseline, "first frame after \(elapsed) with baseline \(baseline)")
}

@MainActor
private func baselineFirstFrameDelay() async -> Duration? {
    let rig = TestRig()
    return await firstFrameDelay(rig)
}

private func systemLoadAverage() -> Double {
    var info = host_load_info()
    var count = mach_msg_type_number_t(MemoryLayout<host_load_info>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
            host_statistics(mach_host_self(), HOST_LOAD_INFO, rebound, &count)
        }
    }
    guard result == KERN_SUCCESS else { return 0 }
    return Double(info.avenrun.0) / 1_000
}

@MainActor
private func firstFrameDelay(_ rig: TestRig, timeout: TimeInterval = 1) async -> Duration? {
    var resumedAt: ContinuousClock.Instant?
    rig.capture.onResume = {
        if resumedAt == nil { resumedAt = .now }
    }
    let begin = ContinuousClock.now
    _ = rig.harness.start(expanded: false, destination: .none)
    let started = await waitFor(timeout: timeout) {
        resumedAt != nil
    }
    guard started, let resumedAt else { return nil }
    rig.capture.onResume = nil
    rig.emitTone(seconds: 0.1)
    guard rig.capture.frameCount > 0 else { return nil }
    return begin.duration(to: resumedAt)
}

@MainActor
private func medianFirstFrameDelay(
    repetitions: Int = 5,
    captureDelayNanoseconds: UInt64 = 0,
    configure: @MainActor (TestRig) async -> Void = { _ in }
) async -> Duration? {
    var values: [Duration] = []
    for _ in 0..<repetitions {
        let rig = TestRig(captureDelayNanoseconds: captureDelayNanoseconds)
        await configure(rig)
        if let value = await firstFrameDelay(rig) {
            values.append(value)
        }
        rig.harness.cancel()
        await rig.deliverer.releaseCapture()
    }
    values.sort()
    return values.isEmpty ? nil : values[values.count / 2]
}

@MainActor
@Test(arguments: [UInt64(400_000_000), 3_000_000_000])
func recordingStartsWhileDestinationIsSlow(delay: UInt64) async throws {
    let baseline = try #require(await medianFirstFrameDelay())
    let elapsed = try #require(
        await medianFirstFrameDelay(captureDelayNanoseconds: delay) { rig in
            await rig.deliverer.configure(capture: FakeDestinationDeliverer.verifiedCapture(named: "Notes"))
        })
    expectFirstFrameWithinFiftyMilliseconds(elapsed, baseline: baseline, label: "slow")
}

@MainActor
@Test func recordingStartsWhileDestinationHangs() async throws {
    let baseline = try #require(await medianFirstFrameDelay())
    let elapsed = try #require(
        await medianFirstFrameDelay { rig in
            await rig.deliverer.setHoldCapture(true)
        })
    expectFirstFrameWithinFiftyMilliseconds(elapsed, baseline: baseline, label: "hangs")
}

@MainActor
@Test func destinationCallStartsBeforePermissionPrompt() async throws {
    let seen = Mutex(-1)
    let rig = TestRig(permissionProbe: { deliverer in
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        var count = 0
        while ContinuousClock.now < deadline {
            count = await deliverer.captureCount
            if count >= 1 { break }
            await Task.yield()
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        seen.withLock { $0 = count }
    })
    _ = rig.harness.start(expanded: false, destination: .none)
    let probed = await waitFor(timeout: 1) {
        seen.withLock { $0 >= 0 }
    }
    #expect(probed)
    #expect(seen.withLock { $0 } >= 1)
    rig.harness.cancel()
}

@MainActor
@Test func finishAfterAnswerDeliversNormally() async throws {
    let rig = TestRig(captureDelayNanoseconds: 100_000_000)
    await rig.deliverer.configure(
        capture: FakeDestinationDeliverer.verifiedCapture(named: "Notes"),
        check: .verified,
        delivery: .delivered)
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    let resolved = await waitFor(timeout: 2) {
        rig.log.destinations.count == 1
    }
    #expect(resolved)
    rig.emitTone(seconds: 0.6)
    rig.harness.finish()
    let delivered = await waitFor(timeout: 2) {
        rig.log.deliveries.count == 1
    }
    #expect(delivered)
    #expect(rig.log.deliveries.first?.outcome == .confirmed)
    let texts = await rig.deliverer.deliveredTexts
    #expect(texts == ["Hello world"])
}

@MainActor
@Test func finishBeforeAnswerDeliversWhenItArrivesWithinOneSecond() async throws {
    let rig = TestRig(captureDelayNanoseconds: 400_000_000)
    await rig.deliverer.configure(
        capture: FakeDestinationDeliverer.verifiedCapture(named: "Notes"),
        check: .verified,
        delivery: .delivered)
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    #expect(rig.log.destinations.isEmpty)
    rig.emitTone(seconds: 0.6)
    rig.harness.finish()
    let delivered = await waitFor(timeout: 3) {
        rig.log.deliveries.count == 1
    }
    #expect(delivered)
    #expect(rig.log.deliveries.first?.outcome == .confirmed)
    #expect(rig.log.destinations.first?.destination == .verified(label: "Into Notes"))
    let texts = await rig.deliverer.deliveredTexts
    #expect(texts == ["Hello world"])
}

@MainActor
@Test func finishWithoutAnswerGoesToDraftAfterOneSecond() async throws {
    let rig = TestRig()
    await rig.deliverer.setHoldCapture(true)
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    rig.emitTone(seconds: 0.6)
    let begin = ContinuousClock.now
    rig.harness.finish()
    let ended = await waitFor(timeout: 3) {
        rig.store.state.activity == .none
    }
    let elapsed = begin.duration(to: .now)
    #expect(ended)
    #expect(elapsed >= .milliseconds(950), "waited \(elapsed)")
    if threadSanitizerActive {
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        print("METRIC tsan_finish_wait_ms=\(String(format: "%.1f", seconds * 1_000))")
    } else {
        #expect(elapsed < .milliseconds(1_600), "waited \(elapsed)")
    }
    #expect(rig.store.state.draft == "Hello world")
    #expect(rig.store.state.isExpanded)
    #expect(rig.log.destinations.last?.destination == .draft)
    let deliveries = await rig.deliverer.deliverCount
    #expect(deliveries == 0)
    await rig.deliverer.releaseCapture()
    try? await Task.sleep(nanoseconds: 50_000_000)
    #expect(rig.log.destinations.count == 1)
}

@MainActor
@Test func cancelDoesNotWaitForDestination() async throws {
    let rig = TestRig()
    await rig.deliverer.setHoldCapture(true)
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    let begin = ContinuousClock.now
    rig.harness.cancel()
    let elapsed = begin.duration(to: .now)
    #expect(elapsed < .milliseconds(50), "cancel took \(elapsed)")
    #expect(rig.store.state.activity == .none)
    await rig.deliverer.releaseCapture()
    try? await Task.sleep(nanoseconds: 50_000_000)
    #expect(rig.log.destinations.isEmpty)
    #expect(rig.log.finishes.isEmpty)
    #expect(rig.log.failures.isEmpty)
}

@MainActor
@Test func secondDictationIgnoresTheHangingOldCapture() async throws {
    let rig = TestRig()
    await rig.deliverer.setHoldCapture(true)
    let first = rig.harness.start(expanded: false, destination: .none)
    let firstStarted = await waitFor(timeout: 1) { rig.capture.resumeCount == 1 }
    #expect(firstStarted)
    rig.harness.cancel()
    let second = rig.harness.start(expanded: false, destination: .none)
    let secondStarted = await waitFor(timeout: 1) {
        rig.capture.resumeCount == 2 && rig.store.state.activeTaskID == second
    }
    #expect(secondStarted)
    await rig.deliverer.releaseCapture()
    let resolved = await waitFor(timeout: 1) {
        rig.log.destinations.count == 1
    }
    #expect(resolved)
    #expect(rig.log.destinations.first?.taskID == second)
    #expect(rig.log.destinations.first?.taskID != first)
    rig.harness.cancel()
}
