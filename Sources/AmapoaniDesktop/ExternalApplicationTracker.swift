import Foundation
import Synchronization

final class ExternalApplicationTracker: Sendable {
    private let current = Mutex<DesktopApplication?>(nil)

    func update(_ application: DesktopApplication) {
        current.withLock { existing in
            if existing == application { return }
            existing = application
        }
    }

    func value() -> DesktopApplication? {
        current.withLock { $0 }
    }

    func matches(processIdentifier: pid_t, launchDate: Date?) -> Bool {
        current.withLock {
            $0?.processIdentifier == processIdentifier && $0?.launchDate == launchDate
        }
    }
}
