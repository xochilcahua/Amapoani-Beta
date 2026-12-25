import Foundation

public struct ObservationToken: Hashable, Sendable {
    public let rawValue: UInt64

    public init(rawValue: UInt64) {
        self.rawValue = rawValue
    }
}

@MainActor
public final class InteractionStore {
    public private(set) var state: InteractionState
    private var observers: [ObservationToken: @MainActor @Sendable (InteractionState) -> Void] = [:]
    private var nextObserverNumber: UInt64 = 0

    public init(state: InteractionState = InteractionState()) {
        self.state = state
    }

    public var viewState: CapsuleViewState {
        state.viewState
    }

    @discardableResult
    public func apply(_ event: InteractionEvent) -> [InteractionEffect] {
        let before = state
        let result = reduce(state, event)
        state = result.state
        if result.state.differsForObservers(from: before) {
            for observer in observers.values {
                observer(state)
            }
        }
        return result.effects
    }

    @discardableResult
    public func addObserver(
        _ observer: @escaping @MainActor @Sendable (InteractionState) -> Void
    ) -> ObservationToken {
        nextObserverNumber += 1
        let token = ObservationToken(rawValue: nextObserverNumber)
        observers[token] = observer
        return token
    }

    public func removeObserver(_ token: ObservationToken) {
        observers.removeValue(forKey: token)
    }
}
