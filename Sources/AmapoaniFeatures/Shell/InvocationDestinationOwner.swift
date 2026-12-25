import Foundation
import Synchronization
import AmapoaniCore
import AmapoaniDesktop

public struct CapsuleKeyboardFocus: Equatable, Sendable {
    public let isKey: Bool
    public let focusLossCount: UInt64

    public init(isKey: Bool, focusLossCount: UInt64) {
        self.isKey = isKey
        self.focusLossCount = focusLossCount
    }
}

private final class OnceResumeGate: Sendable {
    private let resumed = Mutex(false)

    func claim() -> Bool {
        resumed.withLock { state in
            guard !state else { return false }
            state = true
            return true
        }
    }
}

public actor InvocationDestinationOwner: Delivering {
    public static let defaultTimeoutNanoseconds = UInt64(
        (DesktopTimeouts.retryTotal + DesktopTimeouts.captureDestination) * 1_000_000_000
    )

    private let deliverer: any Delivering
    private let keyboardFocus: @MainActor @Sendable () -> CapsuleKeyboardFocus
    private let timeoutNanoseconds: UInt64
    private var currentInvocationID: UInt64 = 0
    private var captureSequence: UInt64 = 0
    private var highestEndedID: UInt64 = 0
    private var currentCapture: DestinationCapture?
    private var capturedFocusLossCount: UInt64?

    public init(
        deliverer: any Delivering,
        capsuleHoldsKeyboard: @escaping @MainActor @Sendable () -> Bool = { false },
        timeoutNanoseconds: UInt64 = InvocationDestinationOwner.defaultTimeoutNanoseconds
    ) {
        self.deliverer = deliverer
        self.keyboardFocus = {
            CapsuleKeyboardFocus(isKey: capsuleHoldsKeyboard(), focusLossCount: 0)
        }
        self.timeoutNanoseconds = timeoutNanoseconds
    }

    public init(
        deliverer: any Delivering,
        keyboardFocus: @escaping @MainActor @Sendable () -> CapsuleKeyboardFocus,
        timeoutNanoseconds: UInt64 = InvocationDestinationOwner.defaultTimeoutNanoseconds
    ) {
        self.deliverer = deliverer
        self.keyboardFocus = keyboardFocus
        self.timeoutNanoseconds = timeoutNanoseconds
    }

    public func beginInvocation(_ id: UInt64) {
        guard id > highestEndedID, id > currentInvocationID else { return }
        currentInvocationID = id
        captureSequence &+= 1
        currentCapture = nil
        capturedFocusLossCount = nil
    }

    public func beginInvocation() {
        currentInvocationID = max(currentInvocationID, highestEndedID) &+ 1
        captureSequence &+= 1
        currentCapture = nil
        capturedFocusLossCount = nil
    }

    public func endInvocation(_ id: UInt64) {
        if id > highestEndedID {
            highestEndedID = id
        }
        if id >= currentInvocationID {
            captureSequence &+= 1
            currentCapture = nil
            capturedFocusLossCount = nil
        }
    }

    public func endInvocation() {
        let id = max(currentInvocationID, highestEndedID &+ 1)
        endInvocation(id)
    }

    public func captureDestination(for id: UInt64) async -> DestinationCapture {
        guard id > highestEndedID else {
            return .none
        }
        if id > currentInvocationID {
            currentInvocationID = id
            captureSequence &+= 1
            currentCapture = nil
            capturedFocusLossCount = nil
        }
        guard id == currentInvocationID else {
            return .none
        }
        let focus = await keyboardFocus()
        if focus.isKey,
           let currentCapture,
           capturedFocusLossCount == focus.focusLossCount {
            return currentCapture
        }
        captureSequence &+= 1
        let startedSeq = captureSequence
        let startedFocusLossCount = focus.focusLossCount
        currentCapture = nil
        capturedFocusLossCount = nil

        let (capture, timedOut) = await captureWithTimeout()
        guard !timedOut else {
            return .unavailable
        }
        guard id > highestEndedID,
              currentInvocationID == id,
              captureSequence == startedSeq else {
            return .none
        }
        currentCapture = capture
        capturedFocusLossCount = startedFocusLossCount
        return capture
    }

    public func captureDestination() async -> DestinationCapture {
        let id = currentInvocationID > highestEndedID ? currentInvocationID : (highestEndedID &+ 1)
        return await captureDestination(for: id)
    }

    public func checkDestination(_ destination: Destination) async -> DestinationCheck {
        await deliverer.checkDestination(destination)
    }

    public func deliver(_ text: String, to destination: Destination) async -> DeliveryResult {
        await deliverer.deliver(text, to: destination)
    }

    public func deliver(
        _ text: String,
        to destination: Destination,
        committed: @escaping @Sendable () -> Void
    ) async -> DeliveryResult {
        await deliverer.deliver(text, to: destination, committed: committed)
    }

    private func captureWithTimeout() async -> (DestinationCapture, Bool) {
        let deliverer = self.deliverer
        let limit = self.timeoutNanoseconds
        return await withCheckedContinuation { continuation in
            let gate = OnceResumeGate()
            Task.detached {
                let result = await deliverer.captureDestination()
                if gate.claim() {
                    continuation.resume(returning: (result, false))
                }
            }
            Task.detached {
                try? await Task.sleep(nanoseconds: limit)
                if gate.claim() {
                    continuation.resume(returning: (.unavailable, true))
                }
            }
        }
    }
}
