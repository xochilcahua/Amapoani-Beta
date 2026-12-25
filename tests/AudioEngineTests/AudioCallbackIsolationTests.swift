import AVFoundation
import AmapoaniSpeech
import Foundation
import Synchronization
import Testing

private struct Delivery: Equatable, Sendable {
    let count: Int
    let format: AudioFormat
    let first: Float
    let onMainThread: Bool
}

@MainActor
@Test func theInputTapBlockRunsOnABackgroundQueue() async throws {
    let received = Mutex<[Delivery]>([])
    let format = AudioFormat(sampleRate: 48_000, channels: 1)
    let block: @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void = AVAudioInputDevice.tapBlock(format: format) { samples, count, format in
        let delivery = Delivery(
            count: count, format: format, first: samples[0], onMainThread: Thread.isMainThread)
        received.withLock { $0.append(delivery) }
    }
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        DispatchQueue.global(qos: .userInteractive).async { @Sendable in
            let avFormat = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
            let buffer = AVAudioPCMBuffer(pcmFormat: avFormat, frameCapacity: 512)!
            buffer.frameLength = 480
            buffer.floatChannelData![0][0] = 0.25
            block(buffer, AVAudioTime(sampleTime: 0, atRate: 48_000))
            buffer.frameLength = 0
            block(buffer, AVAudioTime(sampleTime: 480, atRate: 48_000))
            continuation.resume()
        }
    }
    #expect(received.withLock { $0 } == [
        Delivery(count: 480, format: format, first: 0.25, onMainThread: false)
    ])
}

@MainActor
@Test func thePlaybackFinishedBlockRunsOnABackgroundQueueAndCompletesOnTheMainActor() async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        let block: @Sendable (AVAudioPlayerNodeCompletionCallbackType) -> Void = AVAudioOutputDevice.playedBlock {
            MainActor.assertIsolated()
            continuation.resume()
        }
        DispatchQueue.global(qos: .userInteractive).async { @Sendable in
            block(.dataPlayedBack)
        }
    }
}
