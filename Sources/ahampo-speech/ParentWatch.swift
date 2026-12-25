import Darwin
import Foundation
import Synchronization

enum ParentWatch {
    private struct State: Sendable {
        var serverStarted = false
        var handling = false
    }

    private static let state = Mutex(State())

    static func serverStarted() {
        state.withLock { $0.serverStarted = true }
    }

    static func setHandling(_ handling: Bool) {
        state.withLock { $0.handling = handling }
    }

    static func start() {
        let originalParent = getppid()
        Thread {
            var hangupSince: ContinuousClock.Instant?
            while true {
                let currentParent = getppid()
                if currentParent != originalParent || currentParent == 1 {
                    exit(0)
                }
                var descriptor = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
                let result = poll(&descriptor, 1, 25)
                let hungUp =
                    result > 0
                    && (descriptor.revents & Int16(POLLHUP | POLLERR | POLLNVAL)) != 0
                let snapshot = state.withLock { $0 }
                let shouldExitOnHangup = hungUp && (!snapshot.serverStarted || snapshot.handling)
                if shouldExitOnHangup {
                    let now = ContinuousClock.now
                    if let since = hangupSince {
                        if now - since >= .milliseconds(100) {
                            exit(0)
                        }
                    } else {
                        hangupSince = now
                    }
                } else {
                    hangupSince = nil
                }
                usleep(20_000)
            }
        }.start()
    }
}
