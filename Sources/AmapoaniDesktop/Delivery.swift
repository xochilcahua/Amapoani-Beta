import Foundation
import AmapoaniCore

final class DestinationLease: Sendable {
    private let tree: any AccessibilityTree
    private let retention: AccessibilityRetention

    init(tree: any AccessibilityTree, retention: AccessibilityRetention) {
        self.tree = tree
        self.retention = retention
    }

    deinit {
        tree.releaseHandles(retention)
    }
}

public struct Destination: Equatable, Sendable {
    public enum Insertion: Equatable, Sendable {
        case accessibility
        case paste
    }

    public let application: DesktopApplication
    public let window: AccessibilityElement
    public let field: AccessibilityElement
    public let contents: String
    public let range: AmapoaniCore.TextRange
    public let insertion: Insertion
    private let lease: DestinationLease?

    public init(
        application: DesktopApplication,
        window: AccessibilityElement,
        field: AccessibilityElement,
        contents: String,
        range: AmapoaniCore.TextRange,
        insertion: Insertion
    ) {
        self.application = application
        self.window = window
        self.field = field
        self.contents = contents
        self.range = range
        self.insertion = insertion
        self.lease = nil
    }

    init(
        application: DesktopApplication,
        window: AccessibilityElement,
        field: AccessibilityElement,
        contents: String,
        range: AmapoaniCore.TextRange,
        insertion: Insertion,
        lease: DestinationLease?
    ) {
        self.application = application
        self.window = window
        self.field = field
        self.contents = contents
        self.range = range
        self.insertion = insertion
        self.lease = lease
    }

    public var processIdentifier: pid_t { application.processIdentifier }

    public static func == (lhs: Destination, rhs: Destination) -> Bool {
        lhs.application == rhs.application
            && lhs.window == rhs.window
            && lhs.field == rhs.field
            && lhs.contents == rhs.contents
            && lhs.range == rhs.range
            && lhs.insertion == rhs.insertion
    }
}

public enum DestinationCapture: Equatable, Sendable {
    case destination(Destination)
    case none
    case permissionMissing
    case protectedField
    case secureInput
    case unavailable
}

public enum DestinationCheck: Equatable, Sendable {
    case verified
    case focusChanged
    case destinationChanged
    case none
    case permissionMissing
    case protectedField
    case secureInput
    case unavailable
}

public enum DeliveryFailure: Equatable, Sendable {
    case clipboardProtected(ClipboardProtection)
    case clipboardSnapshotFailed
    case clipboardUnavailable
    case permissionMissing
    case protectedField
    case secureInput
    case focusChanged
    case destinationChanged
    case cancelled
    case unavailable
}

public enum DeliveryResult: Equatable, Sendable {
    case delivered
    case unverified
    case failed(DeliveryFailure)
}

public protocol Delivering: Sendable {
    func captureDestination() async -> DestinationCapture
    func checkDestination(_ destination: Destination) async -> DestinationCheck
    func deliver(_ text: String, to destination: Destination) async -> DeliveryResult
    func deliver(
        _ text: String,
        to destination: Destination,
        committed: @escaping @Sendable () -> Void
    ) async -> DeliveryResult
}

extension Delivering {
    public func deliver(
        _ text: String,
        to destination: Destination,
        committed: @escaping @Sendable () -> Void
    ) async -> DeliveryResult {
        await deliver(text, to: destination)
    }
}

private struct DestinationOperations: Sendable {
    let access: DesktopAccess
    let clipboard: ClipboardOwner
    let tracker: ExternalApplicationTracker

    func capture() async -> DestinationCapture {
        if access.secureInput.isEnabled { return .secureInput }
        let currentPID = await access.currentProcessIdentifier()
        guard let frontmost = await access.frontmostApplication() else { return .none }
        let app: DesktopApplication
        if frontmost.processIdentifier == currentPID {
            guard let remembered = tracker.value(),
                  remembered.processIdentifier != currentPID,
                  !remembered.isTerminated else { return .none }
            app = remembered
        } else {
            guard frontmost.processIdentifier != currentPID else { return .none }
            if !frontmost.isTerminated { tracker.update(frontmost) }
            app = frontmost
        }
        if app.processIdentifier == currentPID { return .none }
        if app.isTerminated { return .unavailable }
        let captureAccess = access.withCallTimeout(DesktopTimeouts.captureDestination)
        guard await captureAccess.isTrusted() else { return .permissionMissing }
        let scope = await captureAccess.beginScope()
        let result = await captureInScope(app: app, scope: scope, access: captureAccess)
        await captureAccess.endScope(scope)
        return result
    }

    private func captureInScope(
        app: DesktopApplication,
        scope: AccessibilityScope,
        access: DesktopAccess
    ) async -> DestinationCapture {
        let root = await access.applicationElement(processIdentifier: app.processIdentifier, in: scope)
        let windowResult = await access.attribute("AXFocusedWindow", of: root, in: scope)
        if case .permissionDenied = windowResult { return .permissionMissing }
        let fieldResult = await access.attribute("AXFocusedUIElement", of: root, in: scope)
        if case .permissionDenied = fieldResult { return .permissionMissing }
        guard case .value(.element(let window)) = windowResult,
              case .value(.element(let field)) = fieldResult else {
            return .none
        }
        if await access.isProtectedField(field, in: scope) { return .protectedField }
        guard await access.isTextField(field, in: scope) else { return .none }
        let contentsResult = await access.attribute("AXValue", of: field, in: scope)
        if case .permissionDenied = contentsResult { return .permissionMissing }
        guard case .value(.string(let contents)) = contentsResult else { return .unavailable }
        let explicitRange = await access.selectedRange(field, in: scope)
        let range: AmapoaniCore.TextRange
        if let explicitRange {
            range = explicitRange
        } else if contents.isEmpty {
            range = AmapoaniCore.TextRange(location: 0, length: 0)
        } else {
            return .unavailable
        }
        let length = contents.utf16.count
        guard range.location >= 0, range.length >= 0,
              range.location <= length, range.length <= length - range.location else {
            return .unavailable
        }
        let insertion: Destination.Insertion
        if await access.containingWebArea(field, in: window, scope: scope) != nil {
            guard await access.isAttributeSettable("AXValue", of: field, in: scope) else {
                return .unavailable
            }
            if clipboard.pasteboard.isAccessRestricted { return .unavailable }
            insertion = .paste
        } else {
            guard await access.isAttributeSettable("AXSelectedText", of: field, in: scope) else {
                return .unavailable
            }
            insertion = .accessibility
        }
        let retention = await access.retainHandles([window, field])
        let lease = DestinationLease(tree: access.tree, retention: retention)
        let destination = Destination(
            application: app,
            window: window,
            field: field,
            contents: contents,
            range: range,
            insertion: insertion,
            lease: lease
        )
        return .destination(destination)
    }

    func check(_ destination: Destination) async -> DestinationCheck {
        if access.secureInput.isEnabled { return .secureInput }
        let scope = await access.beginScope()
        let result = await verify(destination, scope: scope)
        await access.endScope(scope)
        return result
    }

    func verify(_ destination: Destination, scope: AccessibilityScope) async -> DestinationCheck {
        if access.secureInput.isEnabled { return .secureInput }
        let running = await access.runningApplications()
        guard let active = running.first(where: { $0.processIdentifier == destination.processIdentifier }) else {
            return .unavailable
        }
        if active.isTerminated { return .unavailable }
        if active.launchDate != destination.application.launchDate { return .unavailable }
        guard await frontmostMatches(destination) else { return .focusChanged }
        let root = await access.applicationElement(processIdentifier: destination.processIdentifier, in: scope)
        let windowResult = await access.attribute("AXFocusedWindow", of: root, in: scope)
        if case .permissionDenied = windowResult { return .permissionMissing }
        guard case .value(.element(let window)) = windowResult else { return .focusChanged }
        guard window == destination.window else { return .focusChanged }
        let fieldResult = await access.attribute("AXFocusedUIElement", of: root, in: scope)
        if case .permissionDenied = fieldResult { return .permissionMissing }
        guard case .value(.element(let field)) = fieldResult else { return .focusChanged }
        guard field == destination.field else { return .focusChanged }
        if await access.isProtectedField(field, in: scope) { return .protectedField }
        guard await access.isTextField(field, in: scope) else { return .destinationChanged }
        let contentsResult = await access.attribute("AXValue", of: field, in: scope)
        if case .permissionDenied = contentsResult { return .permissionMissing }
        guard case .value(.string(let contents)) = contentsResult else { return .destinationChanged }
        let explicitRange = await access.selectedRange(field, in: scope)
        let range = explicitRange ?? (contents.isEmpty ? AmapoaniCore.TextRange(location: 0, length: 0) : nil)
        guard let range else { return .destinationChanged }
        guard contents == destination.contents, range == destination.range else {
            return .destinationChanged
        }
        let insertion: Destination.Insertion
        if await access.containingWebArea(field, in: window, scope: scope) != nil {
            guard await access.isAttributeSettable("AXValue", of: field, in: scope) else {
                return .destinationChanged
            }
            if clipboard.pasteboard.isAccessRestricted { return .destinationChanged }
            insertion = .paste
        } else {
            guard await access.isAttributeSettable("AXSelectedText", of: field, in: scope) else {
                return .destinationChanged
            }
            insertion = .accessibility
        }
        guard insertion == destination.insertion else { return .destinationChanged }
        return .verified
    }

    func failure(for check: DestinationCheck) -> DeliveryFailure? {
        switch check {
        case .verified:
            return nil
        case .focusChanged:
            return .focusChanged
        case .destinationChanged:
            return .destinationChanged
        case .none:
            return .unavailable
        case .permissionMissing:
            return .permissionMissing
        case .protectedField:
            return .protectedField
        case .secureInput:
            return .secureInput
        case .unavailable:
            return .unavailable
        }
    }

    func deliver(_ transcript: String, to destination: Destination) async -> DeliveryResult {
        await deliver(transcript, to: destination, committed: {})
    }

    func deliver(
        _ transcript: String,
        to destination: Destination,
        committed: @escaping @Sendable () -> Void
    ) async -> DeliveryResult {
        if Task.isCancelled { return .failed(.cancelled) }
        if access.secureInput.isEnabled { return .failed(.secureInput) }
        let check = await self.check(destination)
        if check != .verified {
            return .failed(failure(for: check) ?? .unavailable)
        }
        let scope = await access.beginScope()
        let result = await deliverInScope(
            transcript,
            to: destination,
            scope: scope,
            committed: committed)
        await access.endScope(scope)
        return result
    }

    private func deliverInScope(
        _ transcript: String,
        to destination: Destination,
        scope: AccessibilityScope,
        committed: @escaping @Sendable () -> Void
    ) async -> DeliveryResult {
        let check = await verify(destination, scope: scope)
        if check != .verified {
            return .failed(failure(for: check) ?? .unavailable)
        }
        let outgoing = (destination.contents as NSString).replacingCharacters(
            in: NSRange(location: destination.range.location, length: destination.range.length),
            with: transcript
        )
        if outgoing.utf16.elementsEqual(destination.contents.utf16) {
            return .delivered
        }
        if Task.isCancelled { return .failed(.cancelled) }
        if destination.insertion == .paste {
            if clipboard.pasteboard.isAccessRestricted { return .failed(.unavailable) }
            let root = await access.applicationElement(processIdentifier: destination.processIdentifier, in: scope)
            let operations = self
            let outcome = await clipboard.enqueueTemporaryText(
                transcript,
                whileFocused: {
                    await operations.focusMatches(destination, scope: scope)
                },
                { owns in
                    let second = await operations.verify(destination, scope: scope)
                    if second != .verified {
                        return DeliveryResult.failed(operations.failure(for: second) ?? .unavailable)
                    }
                    guard await operations.focusMatches(destination, scope: scope) else {
                        return .failed(.focusChanged)
                    }
                    guard let paste = await operations.access.editMenuItem(
                        key: "V",
                        in: root,
                        scope: scope
                    ) else {
                        return .failed(.unavailable)
                    }
                    guard await owns() else {
                        return .failed(.clipboardUnavailable)
                    }
                    if Task.isCancelled { return .failed(.cancelled) }
                    let finalCheck = await operations.verify(destination, scope: scope)
                    if finalCheck != .verified {
                        return .failed(operations.failure(for: finalCheck) ?? .unavailable)
                    }
                    guard await operations.focusMatches(destination, scope: scope) else {
                        return .failed(.focusChanged)
                    }
                    if Task.isCancelled { return .failed(.cancelled) }
                    let pressed = await operations.access.performAction("AXPress", on: paste, in: scope)
                    guard pressed else { return .failed(.unavailable) }
                    committed()
                    return await operations.confirm(
                        outgoing: outgoing,
                        destination: destination,
                        scope: scope
                    )
                }
            )
            switch outcome {
            case .success(let result):
                return result
            case .protected(let protection):
                return .failed(.clipboardProtected(protection))
            case .snapshotFailed:
                return .failed(.clipboardSnapshotFailed)
            case .failed:
                return .failed(.clipboardUnavailable)
            }
        }
        let written = await access.setAttribute(
            "AXSelectedText",
            of: destination.field,
            to: .string(transcript),
            in: scope
        )
        switch written {
        case .success, .timedOut:
            committed()
            return await confirm(outgoing: outgoing, destination: destination, scope: scope)
        case .permissionDenied:
            return .failed(.permissionMissing)
        case .unsupported, .failed:
            return .failed(.unavailable)
        }
    }

    func frontmostMatches(_ destination: Destination) async -> Bool {
        let currentPID = await access.currentProcessIdentifier()
        guard let frontmost = await access.frontmostApplication() else { return false }
        if frontmost.processIdentifier == currentPID {
            guard let remembered = tracker.value() else { return false }
            return remembered.processIdentifier == destination.processIdentifier
                && remembered.launchDate == destination.application.launchDate
                && !remembered.isTerminated
        }
        if !frontmost.isTerminated { tracker.update(frontmost) }
        return frontmost.processIdentifier == destination.processIdentifier
            && frontmost.launchDate == destination.application.launchDate
            && !frontmost.isTerminated
    }

    func focusMatches(_ destination: Destination, scope: AccessibilityScope) async -> Bool {
        if access.secureInput.isEnabled { return false }
        guard await frontmostMatches(destination) else { return false }
        let root = await access.applicationElement(processIdentifier: destination.processIdentifier, in: scope)
        guard let window = await access.elementAttribute("AXFocusedWindow", of: root, in: scope),
              window == destination.window else { return false }
        guard let field = await access.elementAttribute("AXFocusedUIElement", of: root, in: scope),
              field == destination.field else { return false }
        return true
    }

    func confirm(
        outgoing: String,
        destination: Destination,
        scope: AccessibilityScope
    ) async -> DeliveryResult {
        let deadline = access.clock.now + DesktopTimeouts.confirmation
        repeat {
            let valueResult = await access.attribute("AXValue", of: destination.field, in: scope)
            if case .value(.string(let value)) = valueResult,
               value.utf16.elementsEqual(outgoing.utf16) {
                return .delivered
            }
            if access.clock.now >= deadline { break }
            await access.clock.sleep(for: 0.03)
        } while access.clock.now < deadline
        return .unverified
    }
}

public actor DesktopDeliverer: Delivering {
    public let accessibility: any AccessibilityTree
    public let applications: any Applications
    public let clipboard: ClipboardOwner
    public let secureInput: any SecureInputState
    public let clock: any DesktopClock
    private let operations: DestinationOperations

    public init(
        accessibility: any AccessibilityTree,
        applications: any Applications,
        clipboard: ClipboardOwner,
        secureInput: any SecureInputState,
        clock: any DesktopClock
    ) {
        self.accessibility = accessibility
        self.applications = applications
        self.clipboard = clipboard
        self.secureInput = secureInput
        self.clock = clock
        let access = DesktopAccess(
            accessibility: accessibility,
            applications: applications,
            secureInput: secureInput,
            clock: clock,
            queue: DesktopSerialQueue(label: "local.ahampo.delivery.\(UUID().uuidString)"),
            callTimeout: DesktopTimeouts.captureDestination
        )
        let tracker = ExternalApplicationTracker()
        let selfPID = applications.currentProcessIdentifier
        if let frontmost = applications.frontmostApplication(),
           frontmost.processIdentifier != selfPID,
           !frontmost.isTerminated {
            tracker.update(frontmost)
        }
        applications.observeActivations { app in
            guard app.processIdentifier != applications.currentProcessIdentifier else { return }
            tracker.update(app)
        }
        self.operations = DestinationOperations(access: access, clipboard: clipboard, tracker: tracker)
    }

    public func captureDestination() async -> DestinationCapture {
        await operations.capture()
    }

    public func checkDestination(_ destination: Destination) async -> DestinationCheck {
        await operations.check(destination)
    }

    public func deliver(_ text: String, to destination: Destination) async -> DeliveryResult {
        await operations.deliver(text, to: destination)
    }

    public func deliver(
        _ text: String,
        to destination: Destination,
        committed: @escaping @Sendable () -> Void
    ) async -> DeliveryResult {
        await operations.deliver(text, to: destination, committed: committed)
    }
}
