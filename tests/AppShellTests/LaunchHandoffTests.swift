import Foundation
import Synchronization
import Testing
@testable import AmapoaniFeatures

@Suite("LaunchHandoff")
struct LaunchHandoffTests {
    @Test func primaryClaimCreatesPortAndForwardsReopen() {
        let backend = FakeLaunchHandoffBackend()
        let handoff = LaunchHandoff(backend: backend)
        let reopened = Mutex(0)
        handoff.showCapsule = { reopened.withLock { $0 += 1 } }

        #expect(handoff.claim() == .primary)
        #expect(backend.createPortCount == 1)
        #expect(backend.sendRemoteCount == 0)

        backend.reopenCallback?()
        #expect(reopened.withLock { $0 } == 1)
    }

    @Test func secondInstanceForwardsToExistingPrimary() {
        let backend = FakeLaunchHandoffBackend()
        backend.createPortResults = [false]
        backend.sendRemoteResults = [true]
        let handoff = LaunchHandoff(backend: backend)

        #expect(handoff.claim() == .forwarded)
        #expect(backend.sendRemoteCount == 1)
        #expect(backend.sleeps.isEmpty)
    }

    @Test func transientPortRaceRetriesAndSucceeds() {
        let backend = FakeLaunchHandoffBackend()
        backend.createPortResults = [false, true]
        backend.sendRemoteResults = [false]
        let handoff = LaunchHandoff(backend: backend)

        #expect(handoff.claim() == .primary)
        #expect(backend.createPortCount == 2)
        #expect(backend.sleeps == [50])
    }

    @Test func exhaustedRetriesReturnsUnavailable() {
        let backend = FakeLaunchHandoffBackend()
        backend.createPortResults = [false, false, false]
        backend.sendRemoteResults = [false, false, false]
        let handoff = LaunchHandoff(backend: backend)

        #expect(handoff.claim() == .unavailable)
        #expect(backend.createPortCount == 3)
        #expect(backend.sendRemoteCount == 3)
        #expect(backend.sleeps == [50, 50])
    }

    @Test func legacyInstanceIsOpenedAndForwarded() {
        let backend = FakeLaunchHandoffBackend()
        backend.legacyPresent = true
        backend.legacyOpenSucceeds = true
        let handoff = LaunchHandoff(backend: backend)

        #expect(handoff.claim() == .forwarded)
        #expect(backend.openLegacyCount == 1)
        #expect(backend.createPortCount == 0)
    }

    @Test func legacyInstanceOpenFailureReturnsUnavailable() {
        let backend = FakeLaunchHandoffBackend()
        backend.legacyPresent = true
        backend.legacyOpenSucceeds = false
        let handoff = LaunchHandoff(backend: backend)

        #expect(handoff.claim() == .unavailable)
        #expect(backend.openLegacyCount == 1)
        #expect(backend.createPortCount == 0)
    }

    @Test func claimTwiceAndInvalidateAreSafe() {
        let backend = FakeLaunchHandoffBackend()
        let handoff = LaunchHandoff(backend: backend)

        #expect(handoff.claim() == .primary)
        #expect(handoff.claim() == .primary)
        #expect(backend.createPortCount == 1)

        handoff.invalidate()
        handoff.invalidate()
        #expect(backend.invalidateCount >= 1)
    }
}
