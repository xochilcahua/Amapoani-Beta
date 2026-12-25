import Foundation
import AmapoaniCore
import CoreGraphics

public struct AccessibilityElement: Hashable, Sendable {
    public let rawValue: UInt64

    public init(rawValue: UInt64) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: UInt64) {
        self.rawValue = rawValue
    }
}

public enum AccessibilityValue: Equatable, Sendable {
    case string(String)
    case bool(Bool)
    case number(Double)
    case range(AmapoaniCore.TextRange)
    case point(CGPoint)
    case size(CGSize)
    case element(AccessibilityElement)
    case elements([AccessibilityElement])
    case opaque(UInt64)
    case data(Data)
}

public struct AccessibilityScope: Hashable, Sendable {
    public let rawValue: UInt64

    public init(rawValue: UInt64) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: UInt64) {
        self.rawValue = rawValue
    }
}

public struct AccessibilityRetention: Hashable, Sendable {
    public let rawValue: UInt64

    public init(rawValue: UInt64) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: UInt64) {
        self.rawValue = rawValue
    }
}

public enum AccessibilityReadResult: Equatable, Sendable {
    case value(AccessibilityValue)
    case noValue
    case permissionDenied
    case timedOut
    case failed
}

public enum AccessibilityWriteResult: Equatable, Sendable {
    case success
    case permissionDenied
    case timedOut
    case unsupported
    case failed
}

public protocol AccessibilityTree: Sendable {
    var isTrusted: Bool { get }
    func requestTrust()
    func beginScope() -> AccessibilityScope
    func endScope(_ scope: AccessibilityScope)
    func applicationElement(
        processIdentifier: pid_t,
        in scope: AccessibilityScope
    ) -> AccessibilityElement
    func setMessagingTimeout(
        _ seconds: TimeInterval,
        for element: AccessibilityElement,
        in scope: AccessibilityScope
    )
    func attribute(
        _ name: String,
        of element: AccessibilityElement,
        in scope: AccessibilityScope
    ) -> AccessibilityReadResult
    func parameterizedAttribute(
        _ name: String,
        of element: AccessibilityElement,
        parameter: AccessibilityValue,
        in scope: AccessibilityScope
    ) -> AccessibilityReadResult
    func setAttribute(
        _ name: String,
        of element: AccessibilityElement,
        to value: AccessibilityValue,
        in scope: AccessibilityScope
    ) -> AccessibilityWriteResult
    func isAttributeSettable(
        _ name: String,
        of element: AccessibilityElement,
        in scope: AccessibilityScope
    ) -> Bool
    func parent(
        of element: AccessibilityElement,
        in scope: AccessibilityScope
    ) -> AccessibilityElement?
    func children(
        of element: AccessibilityElement,
        in scope: AccessibilityScope
    ) -> [AccessibilityElement]
    func performAction(
        _ action: String,
        on element: AccessibilityElement,
        in scope: AccessibilityScope
    ) -> Bool
    func retainHandles(_ elements: [AccessibilityElement]) -> AccessibilityRetention
    func releaseHandles(_ retention: AccessibilityRetention)
}

extension AccessibilityTree {
    public func retainHandles(_ elements: [AccessibilityElement]) -> AccessibilityRetention {
        AccessibilityRetention(0)
    }

    public func releaseHandles(_ retention: AccessibilityRetention) {}
}

public struct DesktopApplication: Equatable, Sendable {
    public let processIdentifier: pid_t
    public let bundleIdentifier: String?
    public let localizedName: String?
    public let bundleURL: URL?
    public let launchDate: Date?
    public let isTerminated: Bool

    public init(
        processIdentifier: pid_t,
        bundleIdentifier: String?,
        localizedName: String?,
        bundleURL: URL?,
        launchDate: Date? = nil,
        isTerminated: Bool = false
    ) {
        self.processIdentifier = processIdentifier
        self.bundleIdentifier = bundleIdentifier
        self.localizedName = localizedName
        self.bundleURL = bundleURL
        self.launchDate = launchDate
        self.isTerminated = isTerminated
    }
}

public protocol Applications: Sendable {
    var currentProcessIdentifier: pid_t { get }
    func frontmostApplication() -> DesktopApplication?
    func runningApplications() -> [DesktopApplication]
    func bundleContents(at url: URL) -> [String]
    func observeActivations(_ handler: @escaping @Sendable (DesktopApplication) -> Void)
}

extension Applications {
    public func observeActivations(_ handler: @escaping @Sendable (DesktopApplication) -> Void) {}
}

public struct ClipboardEntry: Equatable, Sendable {
    public let type: String
    public let data: Data

    public init(type: String, data: Data) {
        self.type = type
        self.data = data
    }

    public var string: String? {
        String(data: data, encoding: .utf8)
    }
}

public struct ClipboardItem: Equatable, Sendable {
    public let entries: [ClipboardEntry]

    public init(entries: [ClipboardEntry]) {
        self.entries = entries
    }

    public init(_ entries: [ClipboardEntry]) {
        self.entries = entries
    }

    public func data(forType type: String) -> Data? {
        entries.first { $0.type == type }?.data
    }

    public func string(forType type: String) -> String? {
        entries.first { $0.type == type }?.string
    }
}

public struct ClipboardSnapshot: Equatable, Sendable {
    public let items: [ClipboardItem]

    public init(items: [ClipboardItem]) {
        self.items = items
    }

    public var isEmpty: Bool { items.isEmpty }

    public func data(forType type: String) -> Data? {
        items.lazy.compactMap { $0.data(forType: type) }.first
    }

    public func string(forType type: String) -> String? {
        items.lazy.compactMap { $0.string(forType: type) }.first
    }
}

public enum ClipboardProtection: Equatable, Sendable {
    case concealed
    case oversized
    case promisedFile
}

public enum ClipboardReadResult: Equatable, Sendable {
    case snapshot(ClipboardSnapshot)
    case empty
    case protected(ClipboardProtection)
    case restricted
    case timedOut
    case failed
}

public enum PasteboardWriteResult: Equatable, Sendable {
    case written(changeCount: Int)
    case changeCountMismatch
    case failed
}

public protocol Pasteboard: Sendable {
    var changeCount: Int { get }
    var isAccessRestricted: Bool { get }
    func read() -> ClipboardReadResult
    func clearContents(expectedChangeCount: Int) -> PasteboardWriteResult
    func write(
        _ snapshot: ClipboardSnapshot,
        expectedChangeCount: Int
    ) -> PasteboardWriteResult
    func replaceContents(
        with snapshot: ClipboardSnapshot,
        restoring original: ClipboardSnapshot,
        expectedChangeCount: Int
    ) -> PasteboardWriteResult
    func string() -> String?
}

extension Pasteboard {
    public func replaceContents(
        with snapshot: ClipboardSnapshot,
        restoring original: ClipboardSnapshot,
        expectedChangeCount: Int
    ) -> PasteboardWriteResult {
        let clearedResult = clearContents(expectedChangeCount: expectedChangeCount)
        guard case .written(let cleared) = clearedResult else { return clearedResult }
        if snapshot.isEmpty { return .written(changeCount: cleared) }
        switch write(snapshot, expectedChangeCount: cleared) {
        case .written(let final):
            return .written(changeCount: final)
        case .changeCountMismatch:
            return .changeCountMismatch
        case .failed:
            let current = changeCount
            guard case .written(let restoredCleared) = clearContents(expectedChangeCount: current) else {
                return .failed
            }
            if !original.isEmpty {
                _ = write(original, expectedChangeCount: restoredCleared)
            }
            return .failed
        }
    }
}

public enum ShortcutAction: Equatable, Hashable, Sendable {
    case summon
    case microphone
    case read
    case dictate
    case toggleDraft
    case escape
}

public struct HotKey: Equatable, Sendable {
    public let keyCode: UInt32
    public let modifiers: UInt32

    public init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }
}

public protocol KeyEvents: Sendable {
    func register(_ action: ShortcutAction, hotKey: HotKey) -> Bool
    func unregister(_ action: ShortcutAction)
    func setHandler(_ handler: @escaping @Sendable (ShortcutAction) -> Void)
}

public protocol SecureInputState: Sendable {
    var isEnabled: Bool { get }
}

public protocol DesktopClock: Sendable {
    var now: TimeInterval { get }
    func sleep(for duration: TimeInterval) async
}

public protocol HIDUtility: Sendable {
    func run(_ arguments: [String]) throws -> String
}

public enum DesktopTimeouts {
    public static let accessibilityCall: TimeInterval = 0.15
    public static let captureDestination: TimeInterval = 0.4
    public static let selectedText: TimeInterval = 2
    public static let retryTotal: TimeInterval = 2.5
    public static let fastFailure: TimeInterval = 0.1
    public static let copyWait: TimeInterval = 0.35
    public static let confirmation: TimeInterval = 0.65
    public static let quitRelease: TimeInterval = 0.5
}

public enum DesktopLimits {
    public static let maximumParentDepth = 64
    public static let clipboardMaximumBytes = 16 * 1024 * 1024
    public static let maximumVisibleNodes = 220
}
