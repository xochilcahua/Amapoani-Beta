import AmapoaniCore
import Foundation
import CoreGraphics
import AmapoaniDesktop

typealias TextRange = AmapoaniCore.TextRange

final class FakeClock: DesktopClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current: TimeInterval
    private var sleeps: [TimeInterval] = []

    init(now: TimeInterval = 1_000) {
        self.current = now
    }

    var now: TimeInterval {
        lock.withLock { current }
    }

    func sleep(for duration: TimeInterval) async {
        lock.withLock {
            sleeps.append(duration)
            current += max(0, duration)
        }
        await Task.yield()
    }

    func recordedSleeps() -> [TimeInterval] {
        lock.withLock { sleeps }
    }

    func resetSleeps() {
        lock.withLock { sleeps.removeAll() }
    }
}

final class FakeApplications: Applications, @unchecked Sendable {
    private let lock = NSLock()
    private var frontmost: DesktopApplication?
    private var running: [DesktopApplication] = []
    private var contents: [String: [String]] = [:]
    let currentProcessIdentifier: pid_t

    init(currentProcessIdentifier: pid_t = 9_999) {
        self.currentProcessIdentifier = currentProcessIdentifier
    }

    func setFrontmost(_ application: DesktopApplication?) {
        lock.withLock { frontmost = application }
    }

    func setRunning(_ applications: [DesktopApplication]) {
        lock.withLock { running = applications }
    }

    func setBundleContents(_ entries: [String], for url: URL?) {
        guard let url else { return }
        lock.withLock {
            contents[url.standardizedFileURL.path] = entries
            contents[url.path] = entries
            let frameworks = url.appendingPathComponent("Contents/Frameworks")
            contents[frameworks.standardizedFileURL.path] = entries
            contents[frameworks.path] = entries
        }
    }

    func frontmostApplication() -> DesktopApplication? {
        lock.withLock { frontmost }
    }

    func runningApplications() -> [DesktopApplication] {
        lock.withLock { running }
    }

    func bundleContents(at url: URL) -> [String] {
        lock.withLock {
            contents[url.standardizedFileURL.path] ?? contents[url.path] ?? []
        }
    }
}

final class FakeSecureInput: SecureInputState, @unchecked Sendable {
    private let lock = NSLock()
    private var enabled: Bool

    init(enabled: Bool = false) {
        self.enabled = enabled
    }

    var isEnabled: Bool {
        lock.withLock { enabled }
    }

    func setEnabled(_ value: Bool) {
        lock.withLock { enabled = value }
    }
}

struct RecordedSetAttribute: Equatable, Sendable {
    let name: String
    let element: AccessibilityElement
    let value: AccessibilityValue
}

struct RecordedParameterizedAttribute: Equatable, Sendable {
    let name: String
    let element: AccessibilityElement
    let parameter: AccessibilityValue
}

struct RecordedPerformAction: Equatable, Sendable {
    let action: String
    let element: AccessibilityElement
}

final class FakeAccessibilityTree: AccessibilityTree, @unchecked Sendable {
    private struct Node: Sendable {
        var attributes: [String: AccessibilityReadResult] = [:]
        var parameterized: [String: AccessibilityReadResult] = [:]
        var parent: AccessibilityElement?
        var children: [AccessibilityElement] = []
        var settable: Set<String> = []
    }

    private let lock = NSLock()
    private var trusted: Bool
    private var nextScope: UInt64 = 1
    private var activeScopes: Set<UInt64> = []
    private var endedScopes: Set<UInt64> = []
    private var invalidScopeLog: [String] = []
    private var nodes: [AccessibilityElement: Node] = [:]
    private var roots: [pid_t: AccessibilityElement] = [:]
    private var setAttributeLog: [RecordedSetAttribute] = []
    private var parameterizedLog: [RecordedParameterizedAttribute] = []
    private var performActionLog: [RecordedPerformAction] = []
    private var timeoutLog: [(TimeInterval, AccessibilityElement)] = []
    private var attributeLog: [(String, AccessibilityElement)] = []
    private var parentCalls = 0
    private var requestTrustCount = 0
    private var setAttributeHandler: (@Sendable (String, AccessibilityElement, AccessibilityValue, AccessibilityScope) -> AccessibilityWriteResult?)?
    private var performActionHandler: (@Sendable (String, AccessibilityElement, AccessibilityScope) -> Bool)?
    private var defaultPerformActionResult = true

    init(trusted: Bool = true) {
        self.trusted = trusted
    }

    var isTrusted: Bool {
        lock.withLock { trusted }
    }

    func setTrusted(_ value: Bool) {
        lock.withLock { trusted = value }
    }

    func requestTrust() {
        lock.withLock { requestTrustCount += 1 }
    }

    func beginScope() -> AccessibilityScope {
        lock.withLock {
            let id = nextScope
            nextScope += 1
            activeScopes.insert(id)
            return AccessibilityScope(id)
        }
    }

    func endScope(_ scope: AccessibilityScope) {
        lock.withLock {
            activeScopes.remove(scope.rawValue)
            endedScopes.insert(scope.rawValue)
        }
    }

    func setApplicationElement(_ element: AccessibilityElement, for processIdentifier: pid_t) {
        lock.withLock { roots[processIdentifier] = element }
    }

    func addNode(
        _ element: AccessibilityElement,
        attributes: [String: AccessibilityValue] = [:],
        parent: AccessibilityElement? = nil,
        settable: Set<String> = []
    ) {
        lock.withLock {
            var node = Node()
            node.attributes = attributes.mapValues { .value($0) }
            node.settable = settable
            if let parent {
                node.parent = parent
                node.attributes["AXParent"] = .value(.element(parent))
            }
            nodes[element] = node
        }
    }

    func setAttributeValue(
        _ name: String,
        _ value: AccessibilityValue?,
        on element: AccessibilityElement
    ) {
        lock.withLock {
            guard var node = nodes[element] else { return }
            if let value {
                node.attributes[name] = .value(value)
            } else {
                node.attributes[name] = .noValue
            }
            nodes[element] = node
        }
    }

    func setAttributeResult(
        _ result: AccessibilityReadResult,
        for name: String,
        on element: AccessibilityElement
    ) {
        lock.withLock {
            guard var node = nodes[element] else { return }
            node.attributes[name] = result
            nodes[element] = node
        }
    }

    func setParameterizedResult(
        _ result: AccessibilityReadResult,
        for name: String,
        on element: AccessibilityElement
    ) {
        lock.withLock {
            guard var node = nodes[element] else { return }
            node.parameterized[name] = result
            nodes[element] = node
        }
    }

    func setParent(_ parent: AccessibilityElement?, of element: AccessibilityElement) {
        lock.withLock {
            guard var node = nodes[element] else { return }
            node.parent = parent
            if let parent {
                node.attributes["AXParent"] = .value(.element(parent))
            } else {
                node.attributes["AXParent"] = .noValue
            }
            nodes[element] = node
        }
    }

    func setChildren(_ children: [AccessibilityElement], of element: AccessibilityElement) {
        lock.withLock {
            guard var node = nodes[element] else { return }
            node.children = children
            node.attributes["AXChildren"] = .value(.elements(children))
            nodes[element] = node
            for child in children {
                guard var childNode = nodes[child] else { continue }
                childNode.parent = element
                childNode.attributes["AXParent"] = .value(.element(element))
                nodes[child] = childNode
            }
        }
    }

    func setSettable(_ names: Set<String>, for element: AccessibilityElement) {
        lock.withLock {
            guard var node = nodes[element] else { return }
            node.settable = names
            nodes[element] = node
        }
    }

    func setSetAttributeHandler(
        _ handler: (@Sendable (String, AccessibilityElement, AccessibilityValue, AccessibilityScope) -> AccessibilityWriteResult?)?
    ) {
        lock.withLock { setAttributeHandler = handler }
    }

    func setPerformActionHandler(
        _ handler: (@Sendable (String, AccessibilityElement, AccessibilityScope) -> Bool)?
    ) {
        lock.withLock { performActionHandler = handler }
    }

    func setDefaultPerformActionResult(_ result: Bool) {
        lock.withLock { defaultPerformActionResult = result }
    }

    func applicationElement(
        processIdentifier: pid_t,
        in scope: AccessibilityScope
    ) -> AccessibilityElement {
        let invalid = lock.withLock { () -> Bool in
            guard activeScopes.contains(scope.rawValue) else {
                invalidScopeLog.append("applicationElement")
                return true
            }
            return false
        }
        if invalid { return AccessibilityElement(0) }
        return lock.withLock { roots[processIdentifier] ?? AccessibilityElement(0) }
    }

    func setMessagingTimeout(
        _ seconds: TimeInterval,
        for element: AccessibilityElement,
        in scope: AccessibilityScope
    ) {
        lock.withLock {
            guard activeScopes.contains(scope.rawValue) else {
                invalidScopeLog.append("setMessagingTimeout")
                return
            }
            timeoutLog.append((seconds, element))
        }
    }

    func attribute(
        _ name: String,
        of element: AccessibilityElement,
        in scope: AccessibilityScope
    ) -> AccessibilityReadResult {
        lock.withLock {
            guard activeScopes.contains(scope.rawValue) else {
                invalidScopeLog.append("attribute:\(name)")
                return .failed
            }
            attributeLog.append((name, element))
            guard let node = nodes[element] else { return .failed }
            return node.attributes[name] ?? .noValue
        }
    }

    func parameterizedAttribute(
        _ name: String,
        of element: AccessibilityElement,
        parameter: AccessibilityValue,
        in scope: AccessibilityScope
    ) -> AccessibilityReadResult {
        lock.withLock {
            guard activeScopes.contains(scope.rawValue) else {
                invalidScopeLog.append("parameterizedAttribute:\(name)")
                return .failed
            }
            parameterizedLog.append(RecordedParameterizedAttribute(name: name, element: element, parameter: parameter))
            guard let node = nodes[element] else { return .failed }
            if let result = node.parameterized[name] {
                return result
            }
            if name == "AXStringForRange", case let .range(range) = parameter,
               case let .value(.string(value))? = node.attributes["AXValue"] {
                let string = value as NSString
                guard range.location >= 0, range.length >= 0,
                      range.location + range.length <= string.length else { return .failed }
                return .value(.string(string.substring(with: NSRange(location: range.location, length: range.length))))
            }
            return .noValue
        }
    }

    func setAttribute(
        _ name: String,
        of element: AccessibilityElement,
        to value: AccessibilityValue,
        in scope: AccessibilityScope
    ) -> AccessibilityWriteResult {
        let handler = lock.withLock { () -> (@Sendable (String, AccessibilityElement, AccessibilityValue, AccessibilityScope) -> AccessibilityWriteResult?)? in
            guard activeScopes.contains(scope.rawValue) else {
                invalidScopeLog.append("setAttribute:\(name)")
                return nil
            }
            setAttributeLog.append(RecordedSetAttribute(name: name, element: element, value: value))
            return setAttributeHandler
        }
        if let handler, let result = handler(name, element, value, scope) {
            return result
        }
        return lock.withLock {
            guard activeScopes.contains(scope.rawValue) else {
                invalidScopeLog.append("setAttribute:\(name)")
                return .failed
            }
            guard var node = nodes[element] else { return .failed }
            node.attributes[name] = .value(value)
            if name == "AXSelectedText", case let .string(text) = value,
               case let .value(.string(contents))? = node.attributes["AXValue"] {
                let range: TextRange
                if case let .value(.range(existing))? = node.attributes["AXSelectedTextRange"] {
                    range = existing
                } else {
                    range = TextRange(location: contents.utf16.count, length: 0)
                }
                let ns = contents as NSString
                guard range.location >= 0, range.length >= 0,
                      range.location + range.length <= ns.length else {
                    nodes[element] = node
                    return .failed
                }
                let updated = ns.replacingCharacters(
                    in: NSRange(location: range.location, length: range.length),
                    with: text
                )
                let caret = range.location + text.utf16.count
                node.attributes["AXValue"] = .value(.string(updated))
                node.attributes["AXSelectedTextRange"] = .value(.range(TextRange(location: caret, length: 0)))
                node.attributes["AXSelectedText"] = .value(.string(""))
            }
            nodes[element] = node
            return .success
        }
    }

    func isAttributeSettable(
        _ name: String,
        of element: AccessibilityElement,
        in scope: AccessibilityScope
    ) -> Bool {
        lock.withLock {
            guard activeScopes.contains(scope.rawValue) else {
                invalidScopeLog.append("isAttributeSettable:\(name)")
                return false
            }
            return nodes[element]?.settable.contains(name) ?? false
        }
    }

    func parent(
        of element: AccessibilityElement,
        in scope: AccessibilityScope
    ) -> AccessibilityElement? {
        lock.withLock {
            guard activeScopes.contains(scope.rawValue) else {
                invalidScopeLog.append("parent")
                return nil
            }
            parentCalls += 1
            if parentCalls > 512 { return nil }
            return nodes[element]?.parent
        }
    }

    func children(
        of element: AccessibilityElement,
        in scope: AccessibilityScope
    ) -> [AccessibilityElement] {
        lock.withLock {
            guard activeScopes.contains(scope.rawValue) else {
                invalidScopeLog.append("children")
                return []
            }
            return nodes[element]?.children ?? []
        }
    }

    func performAction(
        _ action: String,
        on element: AccessibilityElement,
        in scope: AccessibilityScope
    ) -> Bool {
        let handler = lock.withLock { () -> (@Sendable (String, AccessibilityElement, AccessibilityScope) -> Bool)? in
            guard activeScopes.contains(scope.rawValue) else {
                invalidScopeLog.append("performAction:\(action)")
                return nil
            }
            performActionLog.append(RecordedPerformAction(action: action, element: element))
            return performActionHandler
        }
        if let handler {
            return handler(action, element, scope)
        }
        return lock.withLock {
            guard activeScopes.contains(scope.rawValue) else {
                invalidScopeLog.append("performAction:\(action)")
                return false
            }
            return defaultPerformActionResult
        }
    }

    func storedValue(_ name: String, of element: AccessibilityElement) -> AccessibilityValue? {
        lock.withLock {
            guard case let .value(value)? = nodes[element]?.attributes[name] else { return nil }
            return value
        }
    }

    func recordedSetAttributes() -> [RecordedSetAttribute] {
        lock.withLock { setAttributeLog }
    }

    func recordedParameterizedAttributes() -> [RecordedParameterizedAttribute] {
        lock.withLock { parameterizedLog }
    }

    func recordedPerformActions() -> [RecordedPerformAction] {
        lock.withLock { performActionLog }
    }

    func recordedAttributeNames() -> [String] {
        lock.withLock { attributeLog.map(\.0) }
    }

    func recordedTimeouts() -> [(TimeInterval, AccessibilityElement)] {
        lock.withLock { timeoutLog }
    }

    func parentCallCount() -> Int {
        lock.withLock { parentCalls }
    }

    func invalidScopeUseCount() -> Int {
        lock.withLock { invalidScopeLog.count }
    }

    func invalidScopeCalls() -> [String] {
        lock.withLock { invalidScopeLog }
    }

    func activeScopeCount() -> Int {
        lock.withLock { activeScopes.count }
    }

    func resetLogs() {
        lock.withLock {
            setAttributeLog.removeAll()
            parameterizedLog.removeAll()
            performActionLog.removeAll()
            attributeLog.removeAll()
            parentCalls = 0
        }
    }
}

final class FakePasteboard: Pasteboard, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [ClipboardItem]
    private var currentChangeCount: Int
    private var restricted: Bool
    private var forcedRead: ClipboardReadResult?

    init(
        snapshot: ClipboardSnapshot = ClipboardSnapshot(items: []),
        changeCount: Int = 0,
        isAccessRestricted: Bool = false
    ) {
        self.items = snapshot.items
        self.currentChangeCount = changeCount
        self.restricted = isAccessRestricted
    }

    func setAccessRestricted(_ value: Bool) {
        lock.withLock { restricted = value }
    }

    func setForcedRead(_ result: ClipboardReadResult?) {
        lock.withLock { forcedRead = result }
    }

    var changeCount: Int {
        lock.withLock { currentChangeCount }
    }

    var isAccessRestricted: Bool {
        lock.withLock { restricted }
    }

    func currentSnapshot() -> ClipboardSnapshot {
        lock.withLock { ClipboardSnapshot(items: items) }
    }

    func read() -> ClipboardReadResult {
        lock.withLock {
            if let forcedRead { return forcedRead }
            if restricted { return .restricted }
            if items.isEmpty { return .empty }
            let maximum = DesktopLimits.clipboardMaximumBytes
            var total = 0
            for item in items {
                for entry in item.entries {
                    if entry.type.localizedCaseInsensitiveContains("promise") {
                        return .protected(.promisedFile)
                    }
                    if entry.type == "org.nspasteboard.ConcealedType" {
                        return .protected(.concealed)
                    }
                    total += entry.data.count
                    if total > maximum {
                        return .protected(.oversized)
                    }
                }
            }
            return .snapshot(ClipboardSnapshot(items: items))
        }
    }

    func clearContents(expectedChangeCount: Int) -> PasteboardWriteResult {
        lock.withLock {
            guard expectedChangeCount == currentChangeCount else { return .changeCountMismatch }
            items = []
            currentChangeCount += 1
            return .written(changeCount: currentChangeCount)
        }
    }

    func write(
        _ snapshot: ClipboardSnapshot,
        expectedChangeCount: Int
    ) -> PasteboardWriteResult {
        lock.withLock {
            guard expectedChangeCount == currentChangeCount else { return .changeCountMismatch }
            items = snapshot.items
            currentChangeCount += 1
            return .written(changeCount: currentChangeCount)
        }
    }

    func string() -> String? {
        lock.withLock {
            for item in items {
                if let entry = item.entries.first(where: { $0.type == "public.utf8-plain-text" }),
                   let value = entry.string {
                    return value
                }
            }
            return items.lazy.compactMap { $0.entries.first?.string }.first
        }
    }

    @discardableResult
    func replaceExternally(with snapshot: ClipboardSnapshot) -> Int {
        lock.withLock {
            items = snapshot.items
            currentChangeCount += 1
            return currentChangeCount
        }
    }

    @discardableResult
    func writeTextExternally(_ text: String, type: String = "public.utf8-plain-text") -> Int {
        replaceExternally(with: ClipboardSnapshot(items: [
            ClipboardItem(entries: [ClipboardEntry(type: type, data: Data(text.utf8))])
        ]))
    }
}

enum MicrophoneKeyboard {
    static let product = "Apple Internal Keyboard / Trackpad"
}

final class FakeHIDUtility: HIDUtility, @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [[String]] = []
    private var mappings: [KeyMapping]
    private let registryID: String
    private var shouldFail: Bool
    private var requiredProduct: String?
    private var hangSemaphore: DispatchSemaphore?
    private var failAfterHang = true

    init(
        mappings: [KeyMapping] = [],
        registryID: String = "100029139",
        shouldFail: Bool = false,
        requiredProduct: String? = nil
    ) {
        self.mappings = mappings
        self.registryID = registryID
        self.shouldFail = shouldFail
        self.requiredProduct = requiredProduct
    }

    func setRequiredProduct(_ value: String?) {
        lock.withLock { requiredProduct = value }
    }

    func setMappings(_ value: [KeyMapping]) {
        lock.withLock { mappings = value }
    }

    func currentMappings() -> [KeyMapping] {
        lock.withLock { mappings }
    }

    func setShouldFail(_ value: Bool) {
        lock.withLock { shouldFail = value }
    }

    func recordedCalls() -> [[String]] {
        lock.withLock { calls }
    }

    func enableHang() {
        lock.withLock { hangSemaphore = DispatchSemaphore(value: 0) }
    }

    func releaseHang() {
        let semaphore = lock.withLock { hangSemaphore }
        semaphore?.signal()
    }

    func run(_ arguments: [String]) throws -> String {
        let (hang, fail) = lock.withLock { () -> (DispatchSemaphore?, Bool) in
            calls.append(arguments)
            return (hangSemaphore, shouldFail)
        }
        if let hang {
            let waited = hang.wait(timeout: .now() + 2.0)
            if waited == .timedOut || failAfterHang {
                throw HIDUtilityError.unavailable
            }
        }
        if fail {
            throw HIDUtilityError.unavailable
        }
        guard arguments.count >= 2, arguments[0] == "property" else {
            throw HIDUtilityError.unavailable
        }
        if let required = lock.withLock({ requiredProduct }) {
            guard let matchIndex = arguments.firstIndex(of: "--matching"),
                  matchIndex + 1 < arguments.count,
                  let product = Self.matchingProduct(arguments[matchIndex + 1]),
                  product == required else {
                throw HIDUtilityError.unavailable
            }
        }
        if let index = arguments.firstIndex(of: "--get") {
            guard index + 1 < arguments.count, arguments[index + 1] == "UserKeyMapping" else {
                throw HIDUtilityError.unavailable
            }
            return formatOutput(lock.withLock { mappings })
        }
        if let index = arguments.firstIndex(of: "--set") {
            guard index + 1 < arguments.count,
                  let parsed = Self.parseJSONMappings(arguments[index + 1]) else {
                throw HIDUtilityError.unavailable
            }
            lock.withLock { mappings = parsed }
            return ""
        }
        throw HIDUtilityError.unavailable
    }

    private func formatOutput(_ list: [KeyMapping]) -> String {
        var lines = ["RegistryID Key Value"]
        if list.isEmpty {
            lines.append("\(registryID) UserKeyMapping (null)")
            return lines.joined(separator: "\n")
        }
        lines.append("\(registryID) UserKeyMapping (")
        for (index, mapping) in list.enumerated() {
            lines.append("    {")
            lines.append("        HIDKeyboardModifierMappingDst = \(mapping.destination);")
            lines.append("        HIDKeyboardModifierMappingSrc = \(mapping.source);")
            let suffix = index == list.count - 1 ? "" : ","
            lines.append("    }\(suffix)")
        }
        lines.append(")")
        return lines.joined(separator: "\n")
    }

    static func matchingProduct(_ string: String) -> String? {
        guard let data = string.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dictionary = object as? [String: Any],
              let value = dictionary["Product"] as? String else {
            return nil
        }
        return value
    }

    static func parseJSONMappings(_ string: String) -> [KeyMapping]? {
        guard let data = string.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dictionary = object as? [String: Any],
              let array = dictionary["UserKeyMapping"] as? [[String: Any]] else {
            return nil
        }
        var result: [KeyMapping] = []
        for entry in array {
            guard let source = (entry["HIDKeyboardModifierMappingSrc"] as? NSNumber)?.uint64Value,
                  let destination = (entry["HIDKeyboardModifierMappingDst"] as? NSNumber)?.uint64Value else {
                return nil
            }
            result.append(KeyMapping(source: source, destination: destination))
        }
        return result
    }
}

enum FakeFixtures {
    static func application(
        pid: pid_t = 4_001,
        bundleIdentifier: String? = "com.example.native",
        name: String? = "Native",
        bundleURL: URL? = nil,
        launchDate: Date? = Date(timeIntervalSince1970: 1_000),
        isTerminated: Bool = false
    ) -> DesktopApplication {
        DesktopApplication(
            processIdentifier: pid,
            bundleIdentifier: bundleIdentifier,
            localizedName: name,
            bundleURL: bundleURL,
            launchDate: launchDate,
            isTerminated: isTerminated
        )
    }

    static func textSnapshot(
        _ text: String,
        type: String = "public.utf8-plain-text"
    ) -> ClipboardSnapshot {
        ClipboardSnapshot(items: [
            ClipboardItem(entries: [ClipboardEntry(type: type, data: Data(text.utf8))])
        ])
    }

    static func multiTypeSnapshot() -> ClipboardSnapshot {
        ClipboardSnapshot(items: [
            ClipboardItem(entries: [
                ClipboardEntry(type: "public.utf8-plain-text", data: Data("Original clipboard".utf8)),
                ClipboardEntry(type: "public.tiff", data: Data([0, 17, 128, 255]))
            ]),
            ClipboardItem(entries: [
                ClipboardEntry(type: "public.utf8-plain-text", data: Data("Second item".utf8)),
                ClipboardEntry(type: "com.example.custom", data: Data([9, 8, 7]))
            ])
        ])
    }

    static func installEditMenu(
        on tree: FakeAccessibilityTree,
        root: AccessibilityElement,
        baseID: UInt64 = 9_000
    ) {
        let menuBar = AccessibilityElement(baseID)
        let barItem = AccessibilityElement(baseID + 1)
        let editMenu = AccessibilityElement(baseID + 2)
        let copyItem = AccessibilityElement(baseID + 3)
        let pasteItem = AccessibilityElement(baseID + 4)
        tree.addNode(menuBar, attributes: ["AXRole": .string("AXMenuBar")], parent: root)
        tree.addNode(barItem, attributes: ["AXRole": .string("AXMenuBarItem")], parent: menuBar)
        tree.addNode(editMenu, attributes: ["AXRole": .string("AXMenu")], parent: barItem)
        tree.addNode(copyItem, attributes: [
            "AXRole": .string("AXMenuItem"),
            "AXMenuItemCmdChar": .string("C"),
            "AXMenuItemCmdModifiers": .number(0),
            "AXEnabled": .bool(true)
        ], parent: editMenu)
        tree.addNode(pasteItem, attributes: [
            "AXRole": .string("AXMenuItem"),
            "AXMenuItemCmdChar": .string("V"),
            "AXMenuItemCmdModifiers": .number(0),
            "AXEnabled": .bool(true)
        ], parent: editMenu)
        tree.setChildren([barItem], of: menuBar)
        tree.setChildren([editMenu], of: barItem)
        tree.setChildren([copyItem, pasteItem], of: editMenu)
        tree.setChildren([menuBar], of: root)
        tree.setAttributeValue("AXMenuBar", .element(menuBar), on: root)
    }
}
