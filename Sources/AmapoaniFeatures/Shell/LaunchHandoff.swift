import Foundation
import Synchronization

public final class LaunchHandoff {
    public enum Result: Equatable, Sendable {
        case primary
        case forwarded
        case unavailable
    }

    private final class CallbackBox: Sendable {
        private let handler = Mutex<(@Sendable () -> Void)?>(nil)

        var value: (@Sendable () -> Void)? {
            get { handler.withLock { $0 } }
            set { handler.withLock { $0 = newValue } }
        }
    }

    private let backend: any LaunchHandoffBackend
    private var claimedPrimary = false
    private let callbackBox = CallbackBox()

    public var showCapsule: (@Sendable () -> Void)? {
        get { callbackBox.value }
        set { callbackBox.value = newValue }
    }

    public init(backend: any LaunchHandoffBackend) {
        self.backend = backend
    }

    deinit {
        invalidate()
    }

    public func claim() -> Result {
        if claimedPrimary {
            return .primary
        }
        if backend.hasLegacyInstance() {
            return backend.openLegacyInstance() ? .forwarded : .unavailable
        }
        let box = callbackBox
        for attempt in 0..<3 {
            let created = backend.createLocalPort { [weak box] in
                box?.value?()
            }
            if created {
                claimedPrimary = true
                return .primary
            }
            if backend.sendReopenToRemote() {
                return .forwarded
            }
            if attempt < 2 {
                backend.sleep(forMilliseconds: 50)
            }
        }
        return .unavailable
    }

    public func invalidate() {
        claimedPrimary = false
        backend.invalidateLocalPort()
    }
}
