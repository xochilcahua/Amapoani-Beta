import Foundation
import Testing
@testable import AmapoaniSpeech

@Suite("Audio sample snapshots")
struct AudioSampleStoreTests {
    @Test("Snapshot lock time stays tiny for a 60 minute recording")
    func snapshotLockTime() throws {
        let store = AudioSampleStore()
        let rate = 16_000
        let limit = 60 * 60 * rate
        store.setLimit(limit)
        let chunk = [Float](repeating: 0.25, count: AudioSampleStore.chunkSize)
        let chunkCount = limit / AudioSampleStore.chunkSize
        for _ in 0..<chunkCount {
            #expect(store.append(chunk) == AudioSampleStore.chunkSize)
        }
        let result = store.samplesWithTiming(in: nil)
        #expect(result.samples.count == limit)
        #expect(result.samples.first == 0.25)
        #expect(result.samples.last == 0.25)
        print("METRIC sample_snapshot_lock_ns=\(result.lockNanoseconds)")
        #expect(result.lockNanoseconds < 50_000)
    }

    @Test("Snapshots stay correct while audio is appended concurrently")
    func snapshotWhileAppending() async throws {
        let store = AudioSampleStore()
        store.setLimit(2_000_000)
        let chunk = [Float](repeating: 1, count: 1_000)
        let writer = Task.detached {
            for _ in 0..<200 {
                _ = store.append(chunk)
            }
        }
        var lastCount = 0
        for _ in 0..<100 {
            let snapshot = store.samples(in: nil)
            #expect(snapshot.count >= lastCount)
            #expect(snapshot.allSatisfy { $0 == 1 })
            lastCount = snapshot.count
            try? await Task.sleep(nanoseconds: 100_000)
        }
        await writer.value
        let final = store.samples(in: nil)
        #expect(final.count == 200_000)
        #expect(final.allSatisfy { $0 == 1 })
    }

    @Test("A long snapshot copy does not hold the lock against an append")
    func snapshotCopyDoesNotBlockAppend() async throws {
        let store = AudioSampleStore()
        let limit = 60 * 60 * 16_000
        store.setLimit(limit)
        let chunk = [Float](repeating: 0.25, count: AudioSampleStore.chunkSize)
        for _ in 0..<(limit / AudioSampleStore.chunkSize) {
            _ = store.append(chunk)
        }
        let copyTask = Task.detached {
            store.samples(in: nil).count
        }
        try await Task.sleep(nanoseconds: 5_000_000)
        let start = DispatchTime.now().uptimeNanoseconds
        _ = store.append(chunk)
        let waitMilliseconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        print("METRIC append_lock_wait_during_copy_ms=\(String(format: "%.3f", waitMilliseconds))")
        #expect(waitMilliseconds < 2.0)
        #expect(await copyTask.value == limit)
    }
}
