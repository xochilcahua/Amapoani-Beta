import Foundation
import AmapoaniCore
import AmapoaniDesktop

@MainActor
public protocol SignalSourceControlling: AnyObject {
    func start(onSignal: @escaping @MainActor @Sendable () -> Void)
    func cancel()
}

@MainActor
public final class TerminationSignalHandler {
    private let source: any SignalSourceControlling
    private let onTerminate: @MainActor @Sendable () -> Void
    private var handled = false

    public init(
        source: any SignalSourceControlling,
        onTerminate: @escaping @MainActor @Sendable () -> Void
    ) {
        self.source = source
        self.onTerminate = onTerminate
    }

    public func start() {
        source.start { [weak self] in
            guard let self, !self.handled else { return }
            self.handled = true
            self.onTerminate()
        }
    }

    public func stop() {
        source.cancel()
    }
}
