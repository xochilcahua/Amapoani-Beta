import Testing
import Foundation
import CoreGraphics
import AmapoaniDesktop

private final class RetentionTrackingTree: AccessibilityTree, @unchecked Sendable {
    private let inner: FakeAccessibilityTree
    private let lock = NSLock()
    private var nextRetention: UInt64 = 1
    private var live: Set<UInt64> = []
    private var retainCalls = 0

    init(_ inner: FakeAccessibilityTree) {
        self.inner = inner
    }

    var retainedCount: Int {
        lock.withLock { live.count }
    }

    var retainCallCount: Int {
        lock.withLock { retainCalls }
    }

    var isTrusted: Bool { inner.isTrusted }
    func requestTrust() { inner.requestTrust() }
    func beginScope() -> AccessibilityScope { inner.beginScope() }
    func endScope(_ scope: AccessibilityScope) { inner.endScope(scope) }
    func applicationElement(processIdentifier: pid_t, in scope: AccessibilityScope) -> AccessibilityElement {
        inner.applicationElement(processIdentifier: processIdentifier, in: scope)
    }
    func setMessagingTimeout(_ seconds: TimeInterval, for element: AccessibilityElement, in scope: AccessibilityScope) {
        inner.setMessagingTimeout(seconds, for: element, in: scope)
    }
    func attribute(_ name: String, of element: AccessibilityElement, in scope: AccessibilityScope) -> AccessibilityReadResult {
        inner.attribute(name, of: element, in: scope)
    }
    func parameterizedAttribute(
        _ name: String,
        of element: AccessibilityElement,
        parameter: AccessibilityValue,
        in scope: AccessibilityScope
    ) -> AccessibilityReadResult {
        inner.parameterizedAttribute(name, of: element, parameter: parameter, in: scope)
    }
    func setAttribute(
        _ name: String,
        of element: AccessibilityElement,
        to value: AccessibilityValue,
        in scope: AccessibilityScope
    ) -> AccessibilityWriteResult {
        inner.setAttribute(name, of: element, to: value, in: scope)
    }
    func isAttributeSettable(_ name: String, of element: AccessibilityElement, in scope: AccessibilityScope) -> Bool {
        inner.isAttributeSettable(name, of: element, in: scope)
    }
    func parent(of element: AccessibilityElement, in scope: AccessibilityScope) -> AccessibilityElement? {
        inner.parent(of: element, in: scope)
    }
    func children(of element: AccessibilityElement, in scope: AccessibilityScope) -> [AccessibilityElement] {
        inner.children(of: element, in: scope)
    }
    func performAction(_ action: String, on element: AccessibilityElement, in scope: AccessibilityScope) -> Bool {
        inner.performAction(action, on: element, in: scope)
    }
    func retainHandles(_ elements: [AccessibilityElement]) -> AccessibilityRetention {
        lock.withLock {
            let id = nextRetention
            nextRetention += 1
            live.insert(id)
            retainCalls += 1
            return AccessibilityRetention(id)
        }
    }
    func releaseHandles(_ retention: AccessibilityRetention) {
        _ = lock.withLock {
            live.remove(retention.rawValue)
        }
    }
}

private final class OffMainRecordingTree: AccessibilityTree, @unchecked Sendable {
    private let inner: FakeAccessibilityTree
    private let lock = NSLock()
    private var mainThreadCalls = 0
    private var totalCalls = 0

    init(_ inner: FakeAccessibilityTree) {
        self.inner = inner
    }

    var sawMainThreadCall: Bool {
        lock.withLock { mainThreadCalls > 0 }
    }

    var callCount: Int {
        lock.withLock { totalCalls }
    }

    private func record() {
        lock.withLock {
            totalCalls += 1
            if Thread.isMainThread { mainThreadCalls += 1 }
        }
    }

    var isTrusted: Bool { record(); return inner.isTrusted }
    func requestTrust() { inner.requestTrust() }
    func beginScope() -> AccessibilityScope { record(); return inner.beginScope() }
    func endScope(_ scope: AccessibilityScope) { record(); inner.endScope(scope) }
    func applicationElement(processIdentifier: pid_t, in scope: AccessibilityScope) -> AccessibilityElement {
        record()
        return inner.applicationElement(processIdentifier: processIdentifier, in: scope)
    }
    func setMessagingTimeout(_ seconds: TimeInterval, for element: AccessibilityElement, in scope: AccessibilityScope) {
        record()
        inner.setMessagingTimeout(seconds, for: element, in: scope)
    }
    func attribute(_ name: String, of element: AccessibilityElement, in scope: AccessibilityScope) -> AccessibilityReadResult {
        record()
        return inner.attribute(name, of: element, in: scope)
    }
    func parameterizedAttribute(
        _ name: String,
        of element: AccessibilityElement,
        parameter: AccessibilityValue,
        in scope: AccessibilityScope
    ) -> AccessibilityReadResult {
        record()
        return inner.parameterizedAttribute(name, of: element, parameter: parameter, in: scope)
    }
    func setAttribute(
        _ name: String,
        of element: AccessibilityElement,
        to value: AccessibilityValue,
        in scope: AccessibilityScope
    ) -> AccessibilityWriteResult {
        record()
        return inner.setAttribute(name, of: element, to: value, in: scope)
    }
    func isAttributeSettable(_ name: String, of element: AccessibilityElement, in scope: AccessibilityScope) -> Bool {
        record()
        return inner.isAttributeSettable(name, of: element, in: scope)
    }
    func parent(of element: AccessibilityElement, in scope: AccessibilityScope) -> AccessibilityElement? {
        record()
        return inner.parent(of: element, in: scope)
    }
    func children(of element: AccessibilityElement, in scope: AccessibilityScope) -> [AccessibilityElement] {
        record()
        return inner.children(of: element, in: scope)
    }
    func performAction(_ action: String, on element: AccessibilityElement, in scope: AccessibilityScope) -> Bool {
        record()
        return inner.performAction(action, on: element, in: scope)
    }
}

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        lock.withLock { count }
    }

    func increment() {
        lock.withLock { count += 1 }
    }
}

private final class RecordingKeyEvents: KeyEvents, @unchecked Sendable {
    private let lock = NSLock()
    private var active: [ShortcutAction: HotKey] = [:]
    private var registrations: [ShortcutAction: [HotKey]] = [:]
    private var unregistrations: [ShortcutAction] = []
    private var handler: (@Sendable (ShortcutAction) -> Void)?

    var current: [ShortcutAction: HotKey] {
        lock.withLock { active }
    }

    var registered: [ShortcutAction: [HotKey]] {
        lock.withLock { registrations }
    }

    var unregistered: [ShortcutAction] {
        lock.withLock { unregistrations }
    }

    func register(_ action: ShortcutAction, hotKey: HotKey) -> Bool {
        lock.withLock {
            active[action] = hotKey
            registrations[action, default: []].append(hotKey)
        }
        return true
    }

    func unregister(_ action: ShortcutAction) {
        lock.withLock {
            active.removeValue(forKey: action)
            unregistrations.append(action)
        }
    }

    func setHandler(_ handler: @escaping @Sendable (ShortcutAction) -> Void) {
        lock.withLock { self.handler = handler }
    }

    func fire(_ action: ShortcutAction) {
        let callback = lock.withLock { handler }
        callback?(action)
    }
}

private final class DestinationBox {
    var value: Destination?
}

private func makeNativeDelivery(
    tree: FakeAccessibilityTree,
    pasteboard: FakePasteboard = FakePasteboard(),
    secureInput: FakeSecureInput = FakeSecureInput(),
    clock: FakeClock = FakeClock()
) -> (DesktopDeliverer, ClipboardOwner, FakeApplications, DesktopApplication, AccessibilityElement) {
    let app = FakeFixtures.application(
        pid: 8_501,
        bundleIdentifier: "com.example.native",
        name: "Native",
        bundleURL: URL(fileURLWithPath: "/Applications/Native.app")
    )
    let root = AccessibilityElement(301)
    let window = AccessibilityElement(302)
    let field = AccessibilityElement(303)
    tree.setApplicationElement(root, for: app.processIdentifier)
    tree.addNode(root, attributes: [
        "AXRole": .string("AXApplication"),
        "AXFocusedWindow": .element(window),
        "AXFocusedUIElement": .element(field)
    ])
    tree.addNode(window, attributes: [
        "AXRole": .string("AXWindow"),
        "AXPosition": .point(.zero),
        "AXSize": .size(CGSize(width: 800, height: 600))
    ], parent: root)
    tree.addNode(field, attributes: [
        "AXRole": .string("AXTextField"),
        "AXValue": .string("Hello"),
        "AXSelectedText": .string(""),
        "AXSelectedTextRange": .range(TextRange(location: 5, length: 0)),
        "AXEnabled": .bool(true)
    ], parent: window, settable: ["AXSelectedText", "AXValue"])
    FakeFixtures.installEditMenu(on: tree, root: root)
    let applications = FakeApplications()
    applications.setFrontmost(app)
    applications.setRunning([app])
    applications.setBundleContents([], for: app.bundleURL)
    let clipboard = ClipboardOwner(pasteboard: pasteboard, clock: clock)
    let deliverer = DesktopDeliverer(
        accessibility: tree,
        applications: applications,
        clipboard: clipboard,
        secureInput: secureInput,
        clock: clock
    )
    return (deliverer, clipboard, applications, app, field)
}

@Test func geckoPageMarkerIsVerifiedByCopyAndRestored() async {
    let app = FakeFixtures.application(
        pid: 8_601,
        bundleIdentifier: "org.mozilla.firefox",
        name: "Firefox",
        bundleURL: URL(fileURLWithPath: "/Applications/Firefox.app")
    )
    let tree = FakeAccessibilityTree()
    let root = AccessibilityElement(401)
    let window = AccessibilityElement(402)
    let web = AccessibilityElement(403)
    let field = AccessibilityElement(404)
    tree.setApplicationElement(root, for: app.processIdentifier)
    tree.addNode(root, attributes: [
        "AXRole": .string("AXApplication"),
        "AXFocusedWindow": .element(window),
        "AXFocusedUIElement": .element(field)
    ])
    tree.addNode(window, attributes: [
        "AXRole": .string("AXWindow"),
        "AXPosition": .point(.zero),
        "AXSize": .size(CGSize(width: 900, height: 700))
    ], parent: root)
    tree.addNode(web, attributes: [
        "AXRole": .string("AXWebArea"),
        "AXSelectedText": .string("Page selection"),
        "AXPosition": .point(.zero),
        "AXSize": .size(CGSize(width: 900, height: 700))
    ], parent: window)
    tree.addNode(field, attributes: [
        "AXRole": .string("AXTextArea"),
        "AXValue": .string(""),
        "AXSelectedText": .string(""),
        "AXSelectedTextRange": .range(TextRange(location: 0, length: 0)),
        "AXEnabled": .bool(true)
    ], parent: web)
    tree.setChildren([web], of: window)
    tree.setChildren([field], of: web)
    FakeFixtures.installEditMenu(on: tree, root: root)
    let original = FakeFixtures.textSnapshot("Original clipboard")
    let pasteboard = FakePasteboard(snapshot: original, changeCount: 3)
    let clock = FakeClock()
    let applications = FakeApplications()
    applications.setFrontmost(app)
    applications.setRunning([app])
    applications.setBundleContents([], for: app.bundleURL)
    let clipboard = ClipboardOwner(pasteboard: pasteboard, clock: clock)
    tree.setPerformActionHandler { action, element, _ in
        guard action == "AXPress", element == AccessibilityElement(9003) else { return false }
        pasteboard.writeTextExternally("Page selection")
        return true
    }
    let reader = DesktopSelectionReader(
        accessibility: tree,
        applications: applications,
        clipboard: clipboard,
        secureInput: FakeSecureInput(),
        clock: clock
    )
    let result = await reader.readSelection()
    #expect(result == .text("Page selection"))
    #expect(pasteboard.currentSnapshot() == original)
    #expect(tree.recordedPerformActions().contains { $0.action == "AXPress" })
}

@Test func geckoStaleMarkerMismatchDoesNotReturnCopyText() async {
    let app = FakeFixtures.application(
        pid: 8_602,
        bundleIdentifier: "org.mozilla.firefox",
        name: "Firefox",
        bundleURL: URL(fileURLWithPath: "/Applications/Firefox.app")
    )
    let tree = FakeAccessibilityTree()
    let root = AccessibilityElement(411)
    let window = AccessibilityElement(412)
    let web = AccessibilityElement(413)
    let field = AccessibilityElement(414)
    tree.setApplicationElement(root, for: app.processIdentifier)
    tree.addNode(root, attributes: [
        "AXRole": .string("AXApplication"),
        "AXFocusedWindow": .element(window),
        "AXFocusedUIElement": .element(field)
    ])
    tree.addNode(window, attributes: [
        "AXRole": .string("AXWindow"),
        "AXPosition": .point(.zero),
        "AXSize": .size(CGSize(width: 900, height: 700))
    ], parent: root)
    tree.addNode(web, attributes: [
        "AXRole": .string("AXWebArea"),
        "AXSelectedText": .string("Stale marker"),
        "AXPosition": .point(.zero),
        "AXSize": .size(CGSize(width: 900, height: 700))
    ], parent: window)
    tree.addNode(field, attributes: [
        "AXRole": .string("AXTextArea"),
        "AXValue": .string(""),
        "AXSelectedText": .string(""),
        "AXSelectedTextRange": .range(TextRange(location: 0, length: 0)),
        "AXEnabled": .bool(true)
    ], parent: web)
    tree.setChildren([web], of: window)
    tree.setChildren([field], of: web)
    FakeFixtures.installEditMenu(on: tree, root: root)
    let original = FakeFixtures.textSnapshot("Original clipboard")
    let pasteboard = FakePasteboard(snapshot: original, changeCount: 3)
    let clock = FakeClock()
    let applications = FakeApplications()
    applications.setFrontmost(app)
    applications.setRunning([app])
    applications.setBundleContents([], for: app.bundleURL)
    let clipboard = ClipboardOwner(pasteboard: pasteboard, clock: clock)
    tree.setPerformActionHandler { action, element, _ in
        guard action == "AXPress", element == AccessibilityElement(9003) else { return false }
        pasteboard.writeTextExternally("Different text")
        return true
    }
    let reader = DesktopSelectionReader(
        accessibility: tree,
        applications: applications,
        clipboard: clipboard,
        secureInput: FakeSecureInput(),
        clock: clock
    )
    let result = await reader.readSelection()
    #expect(result == .unavailable)
    #expect(pasteboard.currentSnapshot() == original)
}

@Test func secureInputBlocksCaptureCheckAndDelivery() async {
    let tree = FakeAccessibilityTree()
    let pasteboard = FakePasteboard()
    let secureInput = FakeSecureInput(enabled: true)
    let (deliverer, _, _, _, field) = makeNativeDelivery(
        tree: tree,
        pasteboard: pasteboard,
        secureInput: secureInput
    )
    let capture = await deliverer.captureDestination()
    #expect(capture == .secureInput)
    secureInput.setEnabled(false)
    guard case .destination(let destination) = await deliverer.captureDestination() else {
        Issue.record("Expected destination")
        return
    }
    secureInput.setEnabled(true)
    #expect(await deliverer.checkDestination(destination) == .secureInput)
    #expect(await deliverer.deliver(" world", to: destination) == .failed(.secureInput))
    #expect(tree.storedValue("AXValue", of: field) == .string("Hello"))
}

@Test func protectedFieldCannotBeCaptured() async {
    let tree = FakeAccessibilityTree()
    let (deliverer, _, _, _, field) = makeNativeDelivery(tree: tree)
    tree.setAttributeValue("AXSubrole", .string("AXSecureTextField"), on: field)
    let capture = await deliverer.captureDestination()
    #expect(capture == .protectedField)
}

@Test func destinationRetentionIsHeldOnlyWhileDestinationLives() async {
    let backing = FakeAccessibilityTree()
    let tree = RetentionTrackingTree(backing)
    let app = FakeFixtures.application(
        pid: 8_701,
        bundleIdentifier: "com.example.native",
        name: "Native",
        bundleURL: URL(fileURLWithPath: "/Applications/Native.app")
    )
    let root = AccessibilityElement(501)
    let window = AccessibilityElement(502)
    let field = AccessibilityElement(503)
    backing.setApplicationElement(root, for: app.processIdentifier)
    backing.addNode(root, attributes: [
        "AXRole": .string("AXApplication"),
        "AXFocusedWindow": .element(window),
        "AXFocusedUIElement": .element(field)
    ])
    backing.addNode(window, attributes: [
        "AXRole": .string("AXWindow"),
        "AXPosition": .point(.zero),
        "AXSize": .size(CGSize(width: 800, height: 600))
    ], parent: root)
    backing.addNode(field, attributes: [
        "AXRole": .string("AXTextArea"),
        "AXValue": .string("Hello"),
        "AXSelectedText": .string(""),
        "AXSelectedTextRange": .range(TextRange(location: 5, length: 0)),
        "AXEnabled": .bool(true)
    ], parent: window, settable: ["AXSelectedText", "AXValue"])
    FakeFixtures.installEditMenu(on: backing, root: root)
    let applications = FakeApplications()
    applications.setFrontmost(app)
    applications.setRunning([app])
    let clock = FakeClock()
    let clipboard = ClipboardOwner(pasteboard: FakePasteboard(), clock: clock)
    let deliverer = DesktopDeliverer(
        accessibility: tree,
        applications: applications,
        clipboard: clipboard,
        secureInput: FakeSecureInput(),
        clock: clock
    )
    func captureInBox() async -> DestinationBox {
        let box = DestinationBox()
        if case .destination(let destination) = await deliverer.captureDestination() {
            box.value = destination
        }
        return box
    }
    let box = await captureInBox()
    #expect(box.value != nil)
    #expect(tree.retainCallCount == 1)
    #expect(tree.retainedCount == 1)
    #expect(await deliverer.checkDestination(box.value!) == .verified)
    box.value = nil
    #expect(tree.retainedCount == 0)
}

@Test @MainActor func accessibilityCallsRunOffMainThread() async {
    let backing = FakeAccessibilityTree()
    let tree = OffMainRecordingTree(backing)
    let app = FakeFixtures.application(
        pid: 8_801,
        bundleIdentifier: "com.example.native",
        name: "Native",
        bundleURL: URL(fileURLWithPath: "/Applications/Native.app")
    )
    let root = AccessibilityElement(601)
    let window = AccessibilityElement(602)
    let field = AccessibilityElement(603)
    backing.setApplicationElement(root, for: app.processIdentifier)
    backing.addNode(root, attributes: [
        "AXRole": .string("AXApplication"),
        "AXFocusedWindow": .element(window),
        "AXFocusedUIElement": .element(field)
    ])
    backing.addNode(window, attributes: [
        "AXRole": .string("AXWindow"),
        "AXPosition": .point(.zero),
        "AXSize": .size(CGSize(width: 800, height: 600))
    ], parent: root)
    backing.addNode(field, attributes: [
        "AXRole": .string("AXTextField"),
        "AXValue": .string("Some selected words"),
        "AXSelectedText": .string("selected words"),
        "AXSelectedTextRange": .range(TextRange(location: 5, length: 14)),
        "AXEnabled": .bool(true)
    ], parent: window)
    let applications = FakeApplications()
    applications.setFrontmost(app)
    applications.setRunning([app])
    let clock = FakeClock()
    let clipboard = ClipboardOwner(pasteboard: FakePasteboard(), clock: clock)
    let reader = DesktopSelectionReader(
        accessibility: tree,
        applications: applications,
        clipboard: clipboard,
        secureInput: FakeSecureInput(),
        clock: clock
    )
    let result = await reader.readSelection()
    #expect(result == .text("selected words"))
    #expect(tree.callCount > 0)
    #expect(!tree.sawMainThreadCall)
}

@Test func shortcutsBindAndRouteSummonAndMicrophoneKeys() {
    let events = RecordingKeyEvents()
    let counter = LockedCounter()
    let shortcuts = Shortcuts(
        events: events,
        summon: {
            counter.increment()
        },
        microphone: {
            counter.increment()
        }
    )
    #expect(shortcuts.bindSummon(option: 0))
    #expect(shortcuts.bindSummon(option: 0))
    #expect(events.registered[.summon]?.count == 1)
    #expect(events.current[.summon] == HotKey(
        keyCode: ShortcutKeys.space,
        modifiers: ShortcutKeys.optionModifier | ShortcutKeys.shiftModifier
    ))
    #expect(shortcuts.bindSummon(option: 1))
    #expect(events.current[.summon] == HotKey(
        keyCode: ShortcutKeys.space,
        modifiers: ShortcutKeys.controlModifier | ShortcutKeys.shiftModifier
    ))
    #expect(shortcuts.bindSummon(option: 2))
    #expect(events.current[.summon] == HotKey(
        keyCode: ShortcutKeys.a,
        modifiers: ShortcutKeys.commandModifier | ShortcutKeys.controlModifier
    ))
    #expect(shortcuts.bindMicrophone(true))
    #expect(events.current[.microphone] == HotKey(keyCode: ShortcutKeys.f13, modifiers: 0))
    #expect(shortcuts.bindMicrophone(false))
    #expect(events.current[.microphone] == nil)
    events.fire(.summon)
    events.fire(.microphone)
    #expect(counter.value == 2)
    shortcuts.unbindAll()
    #expect(events.current.isEmpty)
    #expect(events.unregistered.contains(.summon))
}

@Test func clipboardReadAndCopyRespectProtection() async {
    let concealed = ClipboardSnapshot(items: [
        ClipboardItem(entries: [
            ClipboardEntry(type: "org.nspasteboard.ConcealedType", data: Data([1, 2]))
        ])
    ])
    let pasteboard = FakePasteboard(snapshot: concealed, changeCount: 4)
    let owner = ClipboardOwner(pasteboard: pasteboard, clock: FakeClock())
    #expect(await owner.enqueueReadText() == .restricted)
    #expect(await owner.enqueueCopyText("Draft") == .copied)
    #expect(pasteboard.string() == "Draft")
    #expect(pasteboard.changeCount > 4)
    #expect(await owner.enqueueReadText() == .text("Draft"))

    let failedBoard = FakePasteboard(snapshot: FakeFixtures.textSnapshot("Original"), changeCount: 2)
    failedBoard.setForcedRead(.failed)
    let failedOwner = ClipboardOwner(pasteboard: failedBoard, clock: FakeClock())
    #expect(await failedOwner.enqueueCopyText("Draft") == .copied)
    #expect(failedBoard.string() == "Draft")
}

@Test func microphoneKeyLeavesStateAloneWhenHIDFails() async {
    let suite = "amapoani.t1-2.extra.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let hid = FakeHIDUtility(mappings: [], requiredProduct: MicrophoneKeyboard.product)
    hid.setShouldFail(true)
    let key = MicrophoneKey(hid: hid, defaults: defaults)
    let enable = await key.configure(true)
    guard case .problem = enable else {
        Issue.record("Expected problem, got \(enable)")
        return
    }
    #expect(!defaults.bool(forKey: MicrophoneKey.ownershipDefaultsKey))
    #expect(hid.currentMappings().isEmpty)

    hid.setShouldFail(false)
    defaults.set(true, forKey: MicrophoneKey.ownershipDefaultsKey)
    hid.setShouldFail(true)
    let disable = await key.configure(false)
    guard case .problem = disable else {
        Issue.record("Expected problem, got \(disable)")
        return
    }
    #expect(defaults.bool(forKey: MicrophoneKey.ownershipDefaultsKey))
    #expect(!hid.recordedCalls().isEmpty)
}
