import Foundation
import AmapoaniCore
import AppKit
import ApplicationServices
import Carbon
import CoreGraphics

public final class SystemAccessibilityTree: AccessibilityTree, @unchecked Sendable {
    private struct ElementEntry {
        let element: AXUIElement
        var references: Int
    }

    private struct ScopeEntry {
        var elements: Set<UInt64> = []
        var opaque: Set<UInt64> = []
    }

    private struct RetentionEntry {
        var elements: [UInt64] = []
    }

    private struct State {
        var nextElement: UInt64 = 1
        var nextOpaque: UInt64 = 1
        var nextScope: UInt64 = 1
        var nextRetention: UInt64 = 1
        var elements: [UInt64: ElementEntry] = [:]
        var opaque: [UInt64: CFTypeRef] = [:]
        var scopes: [UInt64: ScopeEntry] = [:]
        var retentions: [UInt64: RetentionEntry] = [:]
    }

    private let lock = NSLock()
    private var state = State()

    public init() {}

    public var isTrusted: Bool { AXIsProcessTrusted() }

    public func requestTrust() {
        _ = AXIsProcessTrustedWithOptions(
            ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        )
    }

    public func beginScope() -> AccessibilityScope {
        lock.withLock {
            let id = state.nextScope
            state.nextScope += 1
            state.scopes[id] = ScopeEntry()
            return AccessibilityScope(id)
        }
    }

    public func endScope(_ scope: AccessibilityScope) {
        lock.withLock {
            guard let entry = state.scopes.removeValue(forKey: scope.rawValue) else { return }
            for raw in entry.elements {
                releaseElementLocked(raw)
            }
            for opaque in entry.opaque {
                state.opaque.removeValue(forKey: opaque)
            }
        }
    }

    public func retainHandles(_ elements: [AccessibilityElement]) -> AccessibilityRetention {
        lock.withLock {
            var seen = Set<UInt64>()
            var retained: [UInt64] = []
            for element in elements {
                let raw = element.rawValue
                guard seen.insert(raw).inserted else { continue }
                guard let entry = state.elements[raw] else { continue }
                state.elements[raw] = ElementEntry(element: entry.element, references: entry.references + 1)
                retained.append(raw)
            }
            guard !retained.isEmpty else { return AccessibilityRetention(0) }
            let id = state.nextRetention
            state.nextRetention += 1
            state.retentions[id] = RetentionEntry(elements: retained)
            return AccessibilityRetention(id)
        }
    }

    public func releaseHandles(_ retention: AccessibilityRetention) {
        guard retention.rawValue != 0 else { return }
        lock.withLock {
            guard let entry = state.retentions.removeValue(forKey: retention.rawValue) else { return }
            for raw in entry.elements {
                releaseElementLocked(raw)
            }
        }
    }

    private func releaseElementLocked(_ raw: UInt64) {
        guard let entry = state.elements[raw] else { return }
        if entry.references <= 1 {
            state.elements.removeValue(forKey: raw)
        } else {
            state.elements[raw] = ElementEntry(element: entry.element, references: entry.references - 1)
        }
    }

    private func registerElement(_ element: AXUIElement, scopeRaw: UInt64) -> AccessibilityElement {
        lock.withLock {
            guard var scope = state.scopes[scopeRaw] else { return AccessibilityElement(0) }
            for (id, entry) in state.elements where CFEqual(entry.element, element) {
                if scope.elements.insert(id).inserted {
                    state.elements[id] = ElementEntry(element: entry.element, references: entry.references + 1)
                    state.scopes[scopeRaw] = scope
                }
                return AccessibilityElement(id)
            }
            let id = state.nextElement
            state.nextElement += 1
            state.elements[id] = ElementEntry(element: element, references: 1)
            scope.elements.insert(id)
            state.scopes[scopeRaw] = scope
            return AccessibilityElement(id)
        }
    }

    private func lookup(_ element: AccessibilityElement) -> AXUIElement? {
        lock.withLock { state.elements[element.rawValue]?.element }
    }

    public func applicationElement(
        processIdentifier: pid_t,
        in scope: AccessibilityScope
    ) -> AccessibilityElement {
        let active = lock.withLock { state.scopes[scope.rawValue] != nil }
        guard active else { return AccessibilityElement(0) }
        let element = AXUIElementCreateApplication(processIdentifier)
        return registerElement(element, scopeRaw: scope.rawValue)
    }

    public func setMessagingTimeout(
        _ seconds: TimeInterval,
        for element: AccessibilityElement,
        in scope: AccessibilityScope
    ) {
        guard let target = lookup(element) else { return }
        AXUIElementSetMessagingTimeout(target, Float(seconds))
    }

    public func attribute(
        _ name: String,
        of element: AccessibilityElement,
        in scope: AccessibilityScope
    ) -> AccessibilityReadResult {
        guard let target = lookup(element) else { return .failed }
        return readAttribute(name, of: target, scopeRaw: scope.rawValue)
    }

    private func readAttribute(
        _ name: String,
        of element: AXUIElement,
        scopeRaw: UInt64
    ) -> AccessibilityReadResult {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, name as CFString, &value)
        switch status {
        case .success:
            guard let value else { return .noValue }
            guard let converted = convert(value, scopeRaw: scopeRaw) else { return .failed }
            return .value(converted)
        case .noValue:
            return .noValue
        case .apiDisabled:
            return .permissionDenied
        case .cannotComplete:
            return .timedOut
        default:
            return .failed
        }
    }

    public func parameterizedAttribute(
        _ name: String,
        of element: AccessibilityElement,
        parameter: AccessibilityValue,
        in scope: AccessibilityScope
    ) -> AccessibilityReadResult {
        guard let target = lookup(element) else { return .failed }
        guard let parameterValue = cfValue(for: parameter, scopeRaw: scope.rawValue) else {
            return .failed
        }
        var value: CFTypeRef?
        let status = AXUIElementCopyParameterizedAttributeValue(
            target,
            name as CFString,
            parameterValue,
            &value
        )
        switch status {
        case .success:
            guard let value else { return .noValue }
            guard let converted = convert(value, scopeRaw: scope.rawValue) else { return .failed }
            return .value(converted)
        case .noValue:
            return .noValue
        case .apiDisabled:
            return .permissionDenied
        case .cannotComplete:
            return .timedOut
        default:
            return .failed
        }
    }

    public func setAttribute(
        _ name: String,
        of element: AccessibilityElement,
        to value: AccessibilityValue,
        in scope: AccessibilityScope
    ) -> AccessibilityWriteResult {
        guard let target = lookup(element) else { return .failed }
        guard let converted = cfValue(for: value, scopeRaw: scope.rawValue) else {
            return .failed
        }
        let status = AXUIElementSetAttributeValue(target, name as CFString, converted)
        switch status {
        case .success:
            return .success
        case .apiDisabled:
            return .permissionDenied
        case .cannotComplete:
            return .timedOut
        case .attributeUnsupported, .actionUnsupported, .notImplemented, .illegalArgument:
            return .unsupported
        default:
            return .failed
        }
    }

    public func isAttributeSettable(
        _ name: String,
        of element: AccessibilityElement,
        in scope: AccessibilityScope
    ) -> Bool {
        guard let target = lookup(element) else { return false }
        var settable = DarwinBoolean(false)
        let status = AXUIElementIsAttributeSettable(target, name as CFString, &settable)
        return status == .success && settable.boolValue
    }

    public func parent(
        of element: AccessibilityElement,
        in scope: AccessibilityScope
    ) -> AccessibilityElement? {
        guard let target = lookup(element) else { return nil }
        if case .value(.element(let parent)) = readAttribute(
            "AXParent",
            of: target,
            scopeRaw: scope.rawValue
        ) {
            return parent
        }
        return nil
    }

    public func children(
        of element: AccessibilityElement,
        in scope: AccessibilityScope
    ) -> [AccessibilityElement] {
        guard let target = lookup(element) else { return [] }
        if case .value(.elements(let children)) = readAttribute(
            "AXChildren",
            of: target,
            scopeRaw: scope.rawValue
        ) {
            return children
        }
        return []
    }

    public func performAction(
        _ action: String,
        on element: AccessibilityElement,
        in scope: AccessibilityScope
    ) -> Bool {
        guard let target = lookup(element) else { return false }
        return Self.actionWasSent(AXUIElementPerformAction(target, action as CFString))
    }

    static func actionWasSent(_ status: AXError) -> Bool {
        status == .success || status == .cannotComplete
    }

    private func convert(_ value: CFTypeRef, scopeRaw: UInt64) -> AccessibilityValue? {
        let typeID = CFGetTypeID(value)
        if typeID == CFStringGetTypeID() {
            return .string(value as! String)
        }
        if typeID == CFBooleanGetTypeID() {
            return .bool(CFBooleanGetValue(unsafeDowncast(value, to: CFBoolean.self)))
        }
        if typeID == CFNumberGetTypeID() {
            var number = 0.0
            if CFNumberGetValue(unsafeDowncast(value, to: CFNumber.self), .doubleType, &number) {
                return .number(number)
            }
            return .number(0)
        }
        if typeID == AXValueGetTypeID() {
            let axValue = unsafeDowncast(value, to: AXValue.self)
            switch AXValueGetType(axValue) {
            case .cfRange:
                var range = CFRange()
                if AXValueGetValue(axValue, .cfRange, &range) {
                    return .range(AmapoaniCore.TextRange(location: range.location, length: range.length))
                }
                return nil
            case .cgPoint:
                var point = CGPoint.zero
                if AXValueGetValue(axValue, .cgPoint, &point) {
                    return .point(point)
                }
                return nil
            case .cgSize:
                var size = CGSize.zero
                if AXValueGetValue(axValue, .cgSize, &size) {
                    return .size(size)
                }
                return nil
            default:
                break
            }
        }
        if typeID == AXUIElementGetTypeID() {
            let element = unsafeDowncast(value, to: AXUIElement.self)
            return .element(registerElement(element, scopeRaw: scopeRaw))
        }
        if typeID == CFArrayGetTypeID() {
            let array = unsafeDowncast(value, to: CFArray.self)
            let count = CFArrayGetCount(array)
            var result: [AccessibilityElement] = []
            for index in 0..<count {
                guard let raw = CFArrayGetValueAtIndex(array, index) else { continue }
                let item = Unmanaged<CFTypeRef>.fromOpaque(raw).takeUnretainedValue()
                if CFGetTypeID(item) == AXUIElementGetTypeID() {
                    let element = unsafeDowncast(item, to: AXUIElement.self)
                    let handle = registerElement(element, scopeRaw: scopeRaw)
                    if handle.rawValue != 0 { result.append(handle) }
                }
            }
            return .elements(result)
        }
        if typeID == CFDataGetTypeID() {
            return .data(value as! Data)
        }
        return lock.withLock {
            guard var entry = state.scopes[scopeRaw] else { return nil }
            let id = state.nextOpaque
            state.nextOpaque += 1
            state.opaque[id] = value
            entry.opaque.insert(id)
            state.scopes[scopeRaw] = entry
            return .opaque(id)
        }
    }

    private func cfValue(for value: AccessibilityValue, scopeRaw: UInt64) -> CFTypeRef? {
        switch value {
        case .string(let string):
            return string as CFString
        case .bool(let boolean):
            return boolean ? kCFBooleanTrue : kCFBooleanFalse
        case .number(let number):
            return NSNumber(value: number)
        case .range(let range):
            var cfRange = CFRange(location: range.location, length: range.length)
            return AXValueCreate(.cfRange, &cfRange)
        case .point(let point):
            var mutable = point
            return AXValueCreate(.cgPoint, &mutable)
        case .size(let size):
            var mutable = size
            return AXValueCreate(.cgSize, &mutable)
        case .element(let handle):
            return lookup(handle)
        case .elements(let handles):
            let array = handles.compactMap { lookup($0) } as CFArray
            return array
        case .opaque(let id):
            return lock.withLock { state.opaque[id] }
        case .data(let data):
            return data as CFData
        }
    }
}

public final class WorkspaceApplications: Applications, @unchecked Sendable {
    private let lock = NSLock()
    private var observers: [@Sendable (DesktopApplication) -> Void] = []
    private var observation: NSObjectProtocol?

    public init() {
        observation = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self,
                  let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                    as? NSRunningApplication else { return }
            let converted = Self.convert(application)
            let callbacks = self.lock.withLock { self.observers }
            for callback in callbacks {
                callback(converted)
            }
        }
    }

    deinit {
        if let observation {
            NSWorkspace.shared.notificationCenter.removeObserver(observation)
        }
    }

    public func observeActivations(_ handler: @escaping @Sendable (DesktopApplication) -> Void) {
        lock.withLock {
            observers.append(handler)
        }
    }

    public var currentProcessIdentifier: pid_t { getpid() }

    public func frontmostApplication() -> DesktopApplication? {
        guard let application = NSWorkspace.shared.frontmostApplication else { return nil }
        return Self.convert(application)
    }

    public func runningApplications() -> [DesktopApplication] {
        NSWorkspace.shared.runningApplications.map(Self.convert)
    }

    public func bundleContents(at url: URL) -> [String] {
        let manager = FileManager.default
        var results: [String] = []
        let frameworks = url.appendingPathComponent("Contents/Frameworks", isDirectory: true)
        if let names = try? manager.contentsOfDirectory(atPath: frameworks.path) {
            results.append(contentsOf: names.map { "Contents/Frameworks/\($0)" })
        }
        let topFrameworks = url.appendingPathComponent("Frameworks", isDirectory: true)
        if let names = try? manager.contentsOfDirectory(atPath: topFrameworks.path) {
            results.append(contentsOf: names.map { "Frameworks/\($0)" })
        }
        if let names = try? manager.contentsOfDirectory(atPath: url.path) {
            results.append(contentsOf: names)
        }
        return results
    }

    private static func convert(_ application: NSRunningApplication) -> DesktopApplication {
        DesktopApplication(
            processIdentifier: application.processIdentifier,
            bundleIdentifier: application.bundleIdentifier,
            localizedName: application.localizedName,
            bundleURL: application.bundleURL,
            launchDate: application.launchDate,
            isTerminated: application.isTerminated
        )
    }
}

public final class SystemPasteboard: Pasteboard, @unchecked Sendable {
    private let pasteboard: NSPasteboard
    private let maximumBytes: Int
    private let lock = NSLock()
    private let writeObjectsHandler: (NSPasteboard, [NSPasteboardItem]) -> Bool

    public init(
        pasteboard: NSPasteboard = .general,
        maximumBytes: Int = DesktopLimits.clipboardMaximumBytes
    ) {
        self.pasteboard = pasteboard
        self.maximumBytes = maximumBytes
        self.writeObjectsHandler = { board, items in board.writeObjects(items) }
    }

    init(
        pasteboard: NSPasteboard,
        maximumBytes: Int,
        writeObjects: @escaping (NSPasteboard, [NSPasteboardItem]) -> Bool
    ) {
        self.pasteboard = pasteboard
        self.maximumBytes = maximumBytes
        self.writeObjectsHandler = writeObjects
    }

    private func accessRestrictedLocked() -> Bool {
        if #available(macOS 15.4, *) {
            return pasteboard.accessBehavior != .alwaysAllow
        }
        return false
    }

    public var changeCount: Int {
        lock.withLock { pasteboard.changeCount }
    }

    public var isAccessRestricted: Bool {
        lock.withLock { accessRestrictedLocked() }
    }

    public func read() -> ClipboardReadResult {
        lock.withLock {
            if accessRestrictedLocked() { return .restricted }
            guard let items = pasteboard.pasteboardItems else { return .empty }
            if items.isEmpty { return .empty }
            var total = 0
            var resultItems: [ClipboardItem] = []
            for item in items {
                let types = item.types
                for type in types {
                    if type.rawValue.localizedCaseInsensitiveContains("promise") {
                        return .protected(.promisedFile)
                    }
                    if type.rawValue == "org.nspasteboard.ConcealedType" {
                        return .protected(.concealed)
                    }
                }
                var entries: [ClipboardEntry] = []
                for type in types {
                    guard let data = item.data(forType: type) else { return .failed }
                    total += data.count
                    if total > maximumBytes { return .protected(.oversized) }
                    entries.append(ClipboardEntry(type: type.rawValue, data: data))
                }
                resultItems.append(ClipboardItem(entries: entries))
            }
            return .snapshot(ClipboardSnapshot(items: resultItems))
        }
    }

    public func clearContents(expectedChangeCount: Int) -> PasteboardWriteResult {
        lock.withLock {
            guard pasteboard.changeCount == expectedChangeCount else { return .changeCountMismatch }
            let updated = pasteboard.clearContents()
            return .written(changeCount: updated)
        }
    }

    private func makeItems(_ snapshot: ClipboardSnapshot) -> [NSPasteboardItem]? {
        var items: [NSPasteboardItem] = []
        for item in snapshot.items {
            let newItem = NSPasteboardItem()
            for entry in item.entries {
                let type = NSPasteboard.PasteboardType(entry.type)
                guard newItem.setData(entry.data, forType: type) else { return nil }
            }
            items.append(newItem)
        }
        return items
    }

    public func replaceContents(
        with snapshot: ClipboardSnapshot,
        restoring original: ClipboardSnapshot,
        expectedChangeCount: Int
    ) -> PasteboardWriteResult {
        lock.withLock {
            guard pasteboard.changeCount == expectedChangeCount else { return .changeCountMismatch }
            guard let items = makeItems(snapshot),
                  let originalItems = makeItems(original) else {
                return .failed
            }
            _ = pasteboard.clearContents()
            if !items.isEmpty {
                guard writeObjectsHandler(pasteboard, items) else {
                    _ = pasteboard.clearContents()
                    if !originalItems.isEmpty {
                        _ = pasteboard.writeObjects(originalItems)
                    }
                    return .failed
                }
            }
            return .written(changeCount: pasteboard.changeCount)
        }
    }

    public func write(
        _ snapshot: ClipboardSnapshot,
        expectedChangeCount: Int
    ) -> PasteboardWriteResult {
        lock.withLock {
            guard pasteboard.changeCount == expectedChangeCount else { return .changeCountMismatch }
            var items: [NSPasteboardItem] = []
            for item in snapshot.items {
                let newItem = NSPasteboardItem()
                for entry in item.entries {
                    let type = NSPasteboard.PasteboardType(entry.type)
                    guard newItem.setData(entry.data, forType: type) else { return .failed }
                }
                items.append(newItem)
            }
            let original = pasteboard.pasteboardItems?.map { item in
                item.types.compactMap { type in
                    item.data(forType: type).map { (type, $0) }
                }
            } ?? []
            if !items.isEmpty {
                guard writeObjectsHandler(pasteboard, items) else {
                    _ = pasteboard.clearContents()
                    if !original.isEmpty {
                        let restored = original.map { entries -> NSPasteboardItem in
                            let item = NSPasteboardItem()
                            for (type, data) in entries {
                                _ = item.setData(data, forType: type)
                            }
                            return item
                        }
                        _ = pasteboard.writeObjects(restored)
                    }
                    return .failed
                }
            }
            return .written(changeCount: pasteboard.changeCount)
        }
    }

    public func string() -> String? {
        lock.withLock { pasteboard.string(forType: .string) }
    }
}

public struct SystemSecureInput: SecureInputState {
    public init() {}

    public var isEnabled: Bool { IsSecureEventInputEnabled() }
}

public struct SystemDesktopClock: DesktopClock {
    public init() {}

    public var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    public func sleep(for duration: TimeInterval) async {
        guard duration > 0 else { return }
        let nanoseconds = UInt64(duration * 1_000_000_000)
        try? await Task.sleep(nanoseconds: nanoseconds)
    }
}

public struct SystemHIDUtility: HIDUtility {
    public init() {}

    public func run(_ arguments: [String]) throws -> String {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hidutil")
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw HIDUtilityError.unavailable }
        return String(decoding: data, as: UTF8.self)
    }
}

public final class SystemKeyEvents: KeyEvents, @unchecked Sendable {
    private static let signature: OSType = 0x4148414D
    private let lock = NSLock()
    private var handler: (@Sendable (ShortcutAction) -> Void)?
    private var hotKeys: [ShortcutAction: EventHotKeyRef] = [:]
    private var eventHandler: EventHandlerRef?

    public init() {
        _ = installEventHandlerIfNeeded()
    }

    private func installEventHandlerIfNeeded() -> Bool {
        if lock.withLock({ eventHandler != nil }) { return true }
        let specs = [
            EventTypeSpec(
                eventClass: OSType(kEventClassKeyboard),
                eventKind: UInt32(kEventHotKeyPressed)
            ),
            EventTypeSpec(
                eventClass: OSType(kEventClassKeyboard),
                eventKind: UInt32(kEventHotKeyReleased)
            )
        ]
        var reference: EventHandlerRef?
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let result = GetEventParameter(
                    event,
                    OSType(kEventParamDirectObject),
                    OSType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard result == noErr, hotKeyID.signature == SystemKeyEvents.signature else {
                    return OSStatus(eventNotHandledErr)
                }
                let events = Unmanaged<SystemKeyEvents>.fromOpaque(userData).takeUnretainedValue()
                let action: ShortcutAction
                switch hotKeyID.id {
                case 1:
                    action = .summon
                case 2:
                    action = .microphone
                case 3:
                    action = .read
                case 4:
                    action = .dictate
                case 5:
                    action = .toggleDraft
                case 6:
                    action = .escape
                default:
                    return OSStatus(eventNotHandledErr)
                }
                let kind = GetEventKind(event)
                if action == .microphone {
                    guard kind == UInt32(kEventHotKeyReleased) else { return noErr }
                } else {
                    guard kind == UInt32(kEventHotKeyPressed) else { return noErr }
                }
                AppLog.shortcuts.notice("hotkey received id \(hotKeyID.id, privacy: .public)")
                let callback = events.lock.withLock { events.handler }
                callback?(action)
                return noErr
            },
            specs.count,
            specs,
            Unmanaged.passUnretained(self).toOpaque(),
            &reference
        )
        guard status == noErr, let reference else {
            AppLog.shortcuts.error("event handler not installed, status \(status, privacy: .public)")
            return false
        }
        lock.withLock { eventHandler = reference }
        return true
    }

    deinit {
        let keys = lock.withLock { () -> [EventHotKeyRef] in
            let current = Array(hotKeys.values)
            hotKeys.removeAll()
            return current
        }
        for key in keys {
            UnregisterEventHotKey(key)
        }
        if let eventHandler {
            RemoveEventHandler(eventHandler)
        }
    }

    public func register(_ action: ShortcutAction, hotKey: HotKey) -> Bool {
        unregister(action)
        guard installEventHandlerIfNeeded() else { return false }
        var reference: EventHotKeyRef?
        let id: UInt32
        switch action {
        case .summon: id = 1
        case .microphone: id = 2
        case .read: id = 3
        case .dictate: id = 4
        case .toggleDraft: id = 5
        case .escape: id = 6
        }
        let status = RegisterEventHotKey(
            hotKey.keyCode,
            hotKey.modifiers,
            EventHotKeyID(signature: Self.signature, id: id),
            GetApplicationEventTarget(),
            0,
            &reference
        )
        AppLog.shortcuts.notice(
            "register id \(id, privacy: .public) key \(hotKey.keyCode, privacy: .public) modifiers \(hotKey.modifiers, privacy: .public) status \(status, privacy: .public)"
        )
        guard status == noErr, let reference else { return false }
        lock.withLock {
            hotKeys[action] = reference
        }
        return true
    }

    public func unregister(_ action: ShortcutAction) {
        let reference = lock.withLock { hotKeys.removeValue(forKey: action) }
        if let reference {
            UnregisterEventHotKey(reference)
        }
    }

    public func setHandler(_ handler: @escaping @Sendable (ShortcutAction) -> Void) {
        lock.withLock {
            self.handler = handler
        }
    }
}

public enum SystemKeyState {
    public static func isDown(_ keyCode: UInt32) -> Bool {
        CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(keyCode))
    }
}

@MainActor
public enum SystemKeyboardLayout {
    public static let changedNotification = Notification.Name(
        "com.apple.Carbon.TISNotifySelectedKeyboardInputSourceChanged"
    )
    private static let ansiKeyCodes: [String: UInt32] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32,
        "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
    ]

    public static func keyCode(for letter: String) -> UInt32? {
        let wanted = letter.lowercased()
        let current = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue()
        if let code = keyCode(for: wanted, in: current) { return code }
        let latin = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue()
        return keyCode(for: wanted, in: latin) ?? ansiKeyCodes[wanted]
    }

    private static func keyCode(for letter: String, in source: TISInputSource?) -> UInt32? {
        guard let source,
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        return data.withUnsafeBytes { buffer -> UInt32? in
            guard let layout = buffer.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            for code in UInt16(0)..<128 {
                var deadKeys: UInt32 = 0
                var length = 0
                var characters = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(
                    layout,
                    code,
                    UInt16(kUCKeyActionDown),
                    0,
                    UInt32(LMGetKbdType()),
                    OptionBits(kUCKeyTranslateNoDeadKeysMask),
                    &deadKeys,
                    characters.count,
                    &length,
                    &characters
                )
                if status == noErr,
                   length > 0,
                   String(utf16CodeUnits: characters, count: length).lowercased() == letter {
                    return UInt32(code)
                }
            }
            return nil
        }
    }
}
