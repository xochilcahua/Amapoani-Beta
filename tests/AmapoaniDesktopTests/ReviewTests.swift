import Testing
import Foundation
import CoreGraphics
import AppKit
@testable import AmapoaniDesktop

private final class ActivationApplications: Applications, @unchecked Sendable {
    private let lock = NSLock()
    private var frontmost: DesktopApplication?
    private var running: [DesktopApplication] = []
    private var contents: [String: [String]] = [:]
    private var observers: [(@Sendable (DesktopApplication) -> Void)] = []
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
        lock.withLock { contents[url.standardizedFileURL.path] = entries }
    }

    var observerCount: Int {
        lock.withLock { observers.count }
    }

    func sendActivation(_ application: DesktopApplication) {
        let callbacks = lock.withLock { observers }
        for callback in callbacks {
            callback(application)
        }
    }

    func frontmostApplication() -> DesktopApplication? {
        lock.withLock { frontmost }
    }

    func runningApplications() -> [DesktopApplication] {
        lock.withLock { running }
    }

    func bundleContents(at url: URL) -> [String] {
        lock.withLock { contents[url.standardizedFileURL.path] ?? [] }
    }

    func observeActivations(_ handler: @escaping @Sendable (DesktopApplication) -> Void) {
        lock.withLock { observers.append(handler) }
    }
}

private final class ReviewTree: AccessibilityTree, @unchecked Sendable {
    let inner: FakeAccessibilityTree
    private let lock = NSLock()
    private var recordedRoleReads: [AccessibilityElement] = []
    private var mainThreadCalls = 0
    private var childrenTrigger: (@Sendable (AccessibilityElement) -> Void)?
    private var attributeTrigger: (@Sendable (String, AccessibilityElement) -> Void)?

    init(_ inner: FakeAccessibilityTree) {
        self.inner = inner
    }

    func setChildrenTrigger(_ trigger: (@Sendable (AccessibilityElement) -> Void)?) {
        lock.withLock { childrenTrigger = trigger }
    }

    func setAttributeTrigger(_ trigger: (@Sendable (String, AccessibilityElement) -> Void)?) {
        lock.withLock { attributeTrigger = trigger }
    }

    func roleReads() -> [AccessibilityElement] {
        lock.withLock { recordedRoleReads }
    }

    var sawMainThreadCall: Bool {
        lock.withLock { mainThreadCalls > 0 }
    }

    private func record(_ name: String, _ element: AccessibilityElement) {
        lock.withLock {
            if Thread.isMainThread { mainThreadCalls += 1 }
            if name == "AXRole" { recordedRoleReads.append(element) }
        }
    }

    var isTrusted: Bool { inner.isTrusted }
    func requestTrust() { inner.requestTrust() }
    func beginScope() -> AccessibilityScope { inner.beginScope() }
    func endScope(_ scope: AccessibilityScope) { inner.endScope(scope) }

    func applicationElement(
        processIdentifier: pid_t,
        in scope: AccessibilityScope
    ) -> AccessibilityElement {
        inner.applicationElement(processIdentifier: processIdentifier, in: scope)
    }

    func setMessagingTimeout(
        _ seconds: TimeInterval,
        for element: AccessibilityElement,
        in scope: AccessibilityScope
    ) {
        inner.setMessagingTimeout(seconds, for: element, in: scope)
    }

    func attribute(
        _ name: String,
        of element: AccessibilityElement,
        in scope: AccessibilityScope
    ) -> AccessibilityReadResult {
        record(name, element)
        let trigger = lock.withLock { attributeTrigger }
        trigger?(name, element)
        return inner.attribute(name, of: element, in: scope)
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

    func isAttributeSettable(
        _ name: String,
        of element: AccessibilityElement,
        in scope: AccessibilityScope
    ) -> Bool {
        inner.isAttributeSettable(name, of: element, in: scope)
    }

    func parent(
        of element: AccessibilityElement,
        in scope: AccessibilityScope
    ) -> AccessibilityElement? {
        inner.parent(of: element, in: scope)
    }

    func children(
        of element: AccessibilityElement,
        in scope: AccessibilityScope
    ) -> [AccessibilityElement] {
        let trigger = lock.withLock { childrenTrigger }
        trigger?(element)
        return inner.children(of: element, in: scope)
    }

    func performAction(
        _ action: String,
        on element: AccessibilityElement,
        in scope: AccessibilityScope
    ) -> Bool {
        inner.performAction(action, on: element, in: scope)
    }
}

private let geckoBundleIdentifiers = [
    "app.zen-browser.zen",
    "org.mozilla.firefox",
    "org.mozilla.firefoxdeveloperedition",
    "org.mozilla.nightly"
]

private func makeGeckoApp(
    pid: pid_t = 6_101,
    bundleIdentifier: String = "org.mozilla.firefox",
    launchDate: Date = Date(timeIntervalSince1970: 1_000)
) -> DesktopApplication {
    FakeFixtures.application(
        pid: pid,
        bundleIdentifier: bundleIdentifier,
        name: "Gecko",
        bundleURL: URL(fileURLWithPath: "/Applications/Gecko.app"),
        launchDate: launchDate
    )
}

private func addNativeSelection(
    to tree: FakeAccessibilityTree,
    app: DesktopApplication,
    text: String = "Remembered selection"
) -> (root: AccessibilityElement, field: AccessibilityElement) {
    let root = AccessibilityElement(701)
    let window = AccessibilityElement(702)
    let field = AccessibilityElement(703)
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
        "AXValue": .string(text),
        "AXSelectedText": .string(text),
        "AXSelectedTextRange": .range(TextRange(location: 0, length: text.utf16.count)),
        "AXEnabled": .bool(true)
    ], parent: window)
    return (root, field)
}

private func waitUntil(
    timeout: Duration = .seconds(1),
    _ condition: @escaping @Sendable () -> Bool
) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

@Test(arguments: geckoBundleIdentifiers)
@MainActor
func geckoActivationWarmsOncePerProcessOffMainWithPermission(bundleIdentifier: String) async {
    let app = makeGeckoApp(bundleIdentifier: bundleIdentifier)
    let apps = ActivationApplications()
    apps.setFrontmost(app)
    apps.setRunning([app])
    let backing = FakeAccessibilityTree()
    let root = AccessibilityElement(1)
    backing.setApplicationElement(root, for: app.processIdentifier)
    backing.addNode(root, attributes: ["AXRole": .string("AXApplication")])
    let tree = ReviewTree(backing)
    let clock = FakeClock()
    let reader = DesktopSelectionReader(
        accessibility: tree,
        applications: apps,
        clipboard: ClipboardOwner(pasteboard: FakePasteboard(), clock: clock),
        secureInput: FakeSecureInput(),
        clock: clock
    )
    #expect(apps.observerCount > 0)
    apps.sendActivation(app)
    apps.sendActivation(app)
    let warmed = await waitUntil { tree.roleReads().contains(root) }
    #expect(warmed)
    try? await Task.sleep(for: .milliseconds(30))
    #expect(tree.roleReads().filter { $0 == root }.count == 1)
    #expect(!tree.sawMainThreadCall)

    let safari = FakeFixtures.application(
        pid: 6_102,
        bundleIdentifier: "com.apple.Safari",
        name: "Safari",
        bundleURL: URL(fileURLWithPath: "/Applications/Safari.app")
    )
    apps.setRunning([app, safari])
    apps.sendActivation(safari)
    try? await Task.sleep(for: .milliseconds(30))
    #expect(tree.roleReads().filter { $0 == root }.count == 1)

    let relaunched = makeGeckoApp(launchDate: Date(timeIntervalSince1970: 2_000))
    apps.setRunning([relaunched])
    apps.sendActivation(relaunched)
    let rewarmed = await waitUntil { tree.roleReads().filter { $0 == root }.count == 2 }
    #expect(rewarmed)
    #expect(tree.roleReads().filter { $0 == root }.count == 2)
    #expect(!tree.sawMainThreadCall)
    _ = reader
}

@Test @MainActor
func geckoActivationDoesNotWarmWithoutAccessibilityPermission() async {
    let app = makeGeckoApp(pid: 6_201)
    let apps = ActivationApplications()
    apps.setFrontmost(app)
    apps.setRunning([app])
    let backing = FakeAccessibilityTree(trusted: false)
    let root = AccessibilityElement(11)
    backing.setApplicationElement(root, for: app.processIdentifier)
    backing.addNode(root, attributes: ["AXRole": .string("AXApplication")])
    let tree = ReviewTree(backing)
    let clock = FakeClock()
    let reader = DesktopSelectionReader(
        accessibility: tree,
        applications: apps,
        clipboard: ClipboardOwner(pasteboard: FakePasteboard(), clock: clock),
        secureInput: FakeSecureInput(),
        clock: clock
    )
    apps.sendActivation(app)
    try? await Task.sleep(for: .milliseconds(50))
    #expect(tree.roleReads().isEmpty)
    #expect(backing.recordedAttributeNames().isEmpty)
    #expect(backing.activeScopeCount() == 0)
    _ = reader
}

@Test
func readingUsesRememberedExternalAppWhenAmapoaniIsFrontmost() async {
    let apps = ActivationApplications(currentProcessIdentifier: 9_999)
    let external = FakeFixtures.application(
        pid: 6_301,
        bundleIdentifier: "com.example.native",
        name: "Native",
        bundleURL: URL(fileURLWithPath: "/Applications/Native.app")
    )
    let selfApp = FakeFixtures.application(
        pid: 9_999,
        bundleIdentifier: "local.ahampo.preview",
        name: "Amapoani",
        bundleURL: URL(fileURLWithPath: "/Applications/Amapoani.app")
    )
    apps.setFrontmost(selfApp)
    apps.setRunning([external, selfApp])
    let tree = FakeAccessibilityTree()
    _ = addNativeSelection(to: tree, app: external)
    let clock = FakeClock()
    let reader = DesktopSelectionReader(
        accessibility: tree,
        applications: apps,
        clipboard: ClipboardOwner(pasteboard: FakePasteboard(), clock: clock),
        secureInput: FakeSecureInput(),
        clock: clock
    )
    apps.sendActivation(external)
    let result = await reader.readSelection()
    #expect(result == .text("Remembered selection"))
}

@Test
func deliveryWorksWhenAmapoaniIsFrontmost() async {
    let app = FakeFixtures.application(
        pid: 6_501,
        bundleIdentifier: "com.example.native",
        name: "Native",
        bundleURL: URL(fileURLWithPath: "/Applications/Native.app")
    )
    let selfApp = FakeFixtures.application(
        pid: 9_999,
        bundleIdentifier: "local.ahampo.preview",
        name: "Amapoani",
        bundleURL: URL(fileURLWithPath: "/Applications/Amapoani.app")
    )
    let apps = ActivationApplications(currentProcessIdentifier: 9_999)
    apps.setFrontmost(app)
    apps.setRunning([app, selfApp])
    let backing = FakeAccessibilityTree()
    let root = AccessibilityElement(901)
    let window = AccessibilityElement(902)
    let field = AccessibilityElement(903)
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
        "AXValue": .string("Hello"),
        "AXSelectedText": .string(""),
        "AXSelectedTextRange": .range(TextRange(location: 5, length: 0)),
        "AXEnabled": .bool(true)
    ], parent: window, settable: ["AXSelectedText", "AXValue"])
    FakeFixtures.installEditMenu(on: backing, root: root)
    let clock = FakeClock()
    let clipboard = ClipboardOwner(pasteboard: FakePasteboard(), clock: clock)
    let deliverer = DesktopDeliverer(
        accessibility: backing,
        applications: apps,
        clipboard: clipboard,
        secureInput: FakeSecureInput(),
        clock: clock
    )
    guard case .destination(let destination) = await deliverer.captureDestination() else {
        Issue.record("Expected destination")
        return
    }
    apps.setFrontmost(selfApp)
    apps.sendActivation(selfApp)
    #expect(await deliverer.checkDestination(destination) == .verified)
    #expect(await deliverer.deliver(" world", to: destination) == .delivered)
    #expect(backing.storedValue("AXValue", of: field) == .string("Hello world"))
}

private func makeGeckoPageFixture(
    pid: pid_t,
    markerText: String? = nil
) -> (tree: FakeAccessibilityTree, apps: ActivationApplications, pasteboard: FakePasteboard, reader: DesktopSelectionReader, web: AccessibilityElement) {
    let app = makeGeckoApp(pid: pid)
    let tree = FakeAccessibilityTree()
    let root = AccessibilityElement(1_001)
    let window = AccessibilityElement(1_002)
    let web = AccessibilityElement(1_003)
    let field = AccessibilityElement(1_004)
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
    var webAttributes: [String: AccessibilityValue] = [
        "AXRole": .string("AXWebArea"),
        "AXSelectedText": .string(markerText == nil ? "Page selection" : "Stale visible text"),
        "AXPosition": .point(.zero),
        "AXSize": .size(CGSize(width: 900, height: 700))
    ]
    if markerText != nil {
        webAttributes["AXSelectedTextMarkerRange"] = .opaque(77)
    }
    tree.addNode(web, attributes: webAttributes, parent: window)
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
    let apps = ActivationApplications()
    apps.setFrontmost(app)
    apps.setRunning([app])
    let pasteboard = FakePasteboard(
        snapshot: FakeFixtures.textSnapshot("Original clipboard"),
        changeCount: 3
    )
    let clock = FakeClock()
    let clipboard = ClipboardOwner(pasteboard: pasteboard, clock: clock)
    let reader = DesktopSelectionReader(
        accessibility: tree,
        applications: apps,
        clipboard: clipboard,
        secureInput: FakeSecureInput(),
        clock: clock
    )
    return (tree, apps, pasteboard, reader, web)
}

@Test
func geckoMarkerRangeTextIsReadAndVerified() async {
    let fixture = makeGeckoPageFixture(pid: 6_601, markerText: "Marker selection")
    fixture.tree.setParameterizedResult(
        .value(.string("Marker selection")),
        for: "AXStringForTextMarkerRange",
        on: fixture.web
    )
    fixture.tree.setPerformActionHandler { action, element, _ in
        guard action == "AXPress", element == AccessibilityElement(9003) else { return false }
        fixture.pasteboard.writeTextExternally("Marker selection")
        return true
    }
    let result = await fixture.reader.readSelection()
    #expect(result == .text("Marker selection"))
    let parameterized = fixture.tree.recordedParameterizedAttributes()
    #expect(parameterized.contains {
        $0.name == "AXStringForTextMarkerRange" && $0.parameter == .opaque(77)
    })
    #expect(fixture.pasteboard.string() == "Original clipboard")
}

@Test
func fieldWebSelectionFallbackReadsMarkerWhenRangeStringFails() async {
    let app = FakeFixtures.application(
        pid: 6_701,
        bundleIdentifier: "com.example.native",
        name: "Native",
        bundleURL: URL(fileURLWithPath: "/Applications/Native.app")
    )
    let tree = FakeAccessibilityTree()
    let root = AccessibilityElement(1_101)
    let window = AccessibilityElement(1_102)
    let field = AccessibilityElement(1_103)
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
        "AXRole": .string("AXTextArea"),
        "AXValue": .string("Fallback text"),
        "AXSelectedText": .string(""),
        "AXSelectedTextRange": .range(TextRange(location: 0, length: 13)),
        "AXSelectedTextMarkerRange": .opaque(9),
        "AXEnabled": .bool(true)
    ], parent: window)
    tree.setParameterizedResult(.failed, for: "AXStringForRange", on: field)
    tree.setParameterizedResult(
        .value(.string("Fallback text")),
        for: "AXStringForTextMarkerRange",
        on: field
    )
    let apps = ActivationApplications()
    apps.setFrontmost(app)
    apps.setRunning([app])
    let clock = FakeClock()
    let reader = DesktopSelectionReader(
        accessibility: tree,
        applications: apps,
        clipboard: ClipboardOwner(pasteboard: FakePasteboard(), clock: clock),
        secureInput: FakeSecureInput(),
        clock: clock
    )
    #expect(await reader.readSelection() == .text("Fallback text"))
}

@Test
func fieldWebSelectionFallbackReadsMarkerWhenSelectionRangeIsMissing() async {
    let app = FakeFixtures.application(
        pid: 6_702,
        bundleIdentifier: "com.example.native",
        name: "Native",
        bundleURL: URL(fileURLWithPath: "/Applications/Native.app")
    )
    let tree = FakeAccessibilityTree()
    let root = AccessibilityElement(1_111)
    let window = AccessibilityElement(1_112)
    let field = AccessibilityElement(1_113)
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
        "AXRole": .string("AXTextArea"),
        "AXValue": .string("Fallback text"),
        "AXSelectedText": .string(""),
        "AXSelectedTextMarkerRange": .opaque(10),
        "AXEnabled": .bool(true)
    ], parent: window)
    tree.setParameterizedResult(
        .value(.string("Fallback text")),
        for: "AXStringForTextMarkerRange",
        on: field
    )
    let apps = ActivationApplications()
    apps.setFrontmost(app)
    apps.setRunning([app])
    let clock = FakeClock()
    let reader = DesktopSelectionReader(
        accessibility: tree,
        applications: apps,
        clipboard: ClipboardOwner(pasteboard: FakePasteboard(), clock: clock),
        secureInput: FakeSecureInput(),
        clock: clock
    )
    #expect(await reader.readSelection() == .text("Fallback text"))
}

private final class ReviewBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Value

    init(_ value: Value) {
        self.storage = value
    }

    var value: Value {
        get { lock.withLock { storage } }
        set { lock.withLock { storage = newValue } }
    }
}

private struct WebFixture {
    let app: DesktopApplication
    let tree: ReviewTree
    let backing: FakeAccessibilityTree
    let applications: ActivationApplications
    let pasteboard: FakePasteboard
    let clipboard: ClipboardOwner
    let clock: FakeClock
    let deliverer: DesktopDeliverer
    let root: AccessibilityElement
    let window: AccessibilityElement
    let web: AccessibilityElement
    let field: AccessibilityElement
    let pasteboardItem: AccessibilityElement
}

private func makeWebDeliveryFixture(
    triggerOnMenuChildren: (@Sendable (AccessibilityElement) -> Void)?
) -> WebFixture {
    let app = FakeFixtures.application(
        pid: 6_401,
        bundleIdentifier: "com.example.browser",
        name: "Browser",
        bundleURL: URL(fileURLWithPath: "/Applications/Browser.app")
    )
    let backing = FakeAccessibilityTree()
    let root = AccessibilityElement(801)
    let window = AccessibilityElement(802)
    let web = AccessibilityElement(803)
    let field = AccessibilityElement(804)
    backing.setApplicationElement(root, for: app.processIdentifier)
    backing.addNode(root, attributes: [
        "AXRole": .string("AXApplication"),
        "AXFocusedWindow": .element(window),
        "AXFocusedUIElement": .element(field)
    ])
    backing.addNode(window, attributes: [
        "AXRole": .string("AXWindow"),
        "AXPosition": .point(.zero),
        "AXSize": .size(CGSize(width: 1_000, height: 800))
    ], parent: root)
    backing.addNode(web, attributes: [
        "AXRole": .string("AXWebArea"),
        "AXSelectedText": .string(""),
        "AXPosition": .point(.zero),
        "AXSize": .size(CGSize(width: 900, height: 700))
    ], parent: window)
    backing.addNode(field, attributes: [
        "AXRole": .string("AXTextArea"),
        "AXValue": .string("Hello"),
        "AXSelectedText": .string(""),
        "AXSelectedTextRange": .range(TextRange(location: 5, length: 0)),
        "AXEnabled": .bool(true)
    ], parent: web, settable: ["AXValue", "AXSelectedText"])
    backing.setChildren([web], of: window)
    backing.setChildren([field], of: web)
    FakeFixtures.installEditMenu(on: backing, root: root)
    let tree = ReviewTree(backing)
    tree.setChildrenTrigger { element in
        triggerOnMenuChildren?(element)
    }
    let applications = ActivationApplications()
    applications.setFrontmost(app)
    applications.setRunning([app])
    let pasteboard = FakePasteboard()
    let clock = FakeClock()
    let clipboard = ClipboardOwner(pasteboard: pasteboard, clock: clock)
    let deliverer = DesktopDeliverer(
        accessibility: tree,
        applications: applications,
        clipboard: clipboard,
        secureInput: FakeSecureInput(),
        clock: clock
    )
    return WebFixture(
        app: app,
        tree: tree,
        backing: backing,
        applications: applications,
        pasteboard: pasteboard,
        clipboard: clipboard,
        clock: clock,
        deliverer: deliverer,
        root: root,
        window: window,
        web: web,
        field: field,
        pasteboardItem: AccessibilityElement(9004)
    )
}

@Test
func deliveryChecksFocusAgainAfterMenuSearchBeforePasting() async {
    let other = AccessibilityElement(1_200)
    let password = AccessibilityElement(1_201)
    for usePassword in [false, true] {
        let fixtureBox = ReviewBox<WebFixture?>(nil)
        let target = usePassword ? password : other
        let fixture = makeWebDeliveryFixture { element in
            guard element == AccessibilityElement(9002) else { return }
            guard let fixture = fixtureBox.value else { return }
            if usePassword {
                fixture.backing.addNode(password, attributes: [
                    "AXRole": .string("AXTextField"),
                    "AXSubrole": .string("AXSecureTextField"),
                    "AXValue": .string("secret"),
                    "AXSelectedText": .string(""),
                    "AXSelectedTextRange": .range(TextRange(location: 0, length: 0)),
                    "AXEnabled": .bool(true)
                ], parent: fixture.window)
            } else {
                fixture.backing.addNode(other, attributes: [
                    "AXRole": .string("AXTextField"),
                    "AXValue": .string("Other"),
                    "AXSelectedText": .string(""),
                    "AXSelectedTextRange": .range(TextRange(location: 0, length: 0)),
                    "AXEnabled": .bool(true)
                ], parent: fixture.window)
            }
            fixture.backing.setAttributeValue(
                "AXFocusedUIElement",
                .element(target),
                on: fixture.root
            )
        }
        fixtureBox.value = fixture
        let pressed = ReviewBox(false)
        fixture.backing.setPerformActionHandler { action, element, _ in
            guard action == "AXPress", element == fixture.pasteboardItem else { return false }
            pressed.value = true
            return true
        }
        guard case .destination(let destination) = await fixture.deliverer.captureDestination() else {
            Issue.record("Expected destination")
            return
        }
        let result = await fixture.deliverer.deliver(" world", to: destination)
        #expect(!pressed.value)
        #expect(result == .failed(.focusChanged))
        #expect(fixture.backing.storedValue("AXValue", of: fixture.field) == .string("Hello"))
    }
}

private final class ObservingHIDUtility: HIDUtility, @unchecked Sendable {
    private let inner: FakeHIDUtility
    private let defaults: UserDefaults
    private let lock = NSLock()
    private var ownershipDuringSet: [Bool] = []
    private var failSet = false

    init(inner: FakeHIDUtility, defaults: UserDefaults) {
        self.inner = inner
        self.defaults = defaults
    }

    func setFailSet(_ value: Bool) {
        lock.withLock { failSet = value }
    }

    var observedOwnership: [Bool] {
        lock.withLock { ownershipDuringSet }
    }

    func run(_ arguments: [String]) throws -> String {
        if arguments.contains("--set") {
            let owned = defaults.bool(forKey: MicrophoneKey.ownershipDefaultsKey)
            let shouldFail = lock.withLock { () -> Bool in
                ownershipDuringSet.append(owned)
                return failSet
            }
            if shouldFail {
                throw HIDUtilityError.unavailable
            }
        }
        return try inner.run(arguments)
    }
}

private func makeMicrophoneDefaults() -> (UserDefaults, String) {
    let suite = "amapoani.t1-2.review.\(UUID().uuidString)"
    return (UserDefaults(suiteName: suite)!, suite)
}

@Test
func microphoneKeyRecordsOwnershipBeforeSetAndClearsAfterFailure() async {
    let (defaults, suite) = makeMicrophoneDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let hid = FakeHIDUtility(mappings: [], requiredProduct: MicrophoneKeyboard.product)
    let observing = ObservingHIDUtility(inner: hid, defaults: defaults)
    observing.setFailSet(true)
    let key = MicrophoneKey(hid: observing, defaults: defaults)
    let failed = await key.configure(true)
    guard case .problem = failed else {
        Issue.record("Expected problem for failed set, got \(failed)")
        return
    }
    #expect(observing.observedOwnership == [true])
    #expect(!defaults.bool(forKey: MicrophoneKey.ownershipDefaultsKey))
    #expect(hid.currentMappings().isEmpty)

    observing.setFailSet(false)
    let active = await key.configure(true)
    #expect(active == .active)
    #expect(observing.observedOwnership.last == true)
    #expect(defaults.bool(forKey: MicrophoneKey.ownershipDefaultsKey))
    #expect(hid.currentMappings().count == 1)
}

@Test
func microphoneKeyDoesNotClaimUnownedExistingPair() async {
    let (defaults, suite) = makeMicrophoneDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let own = KeyMapping(
        source: MicrophoneKey.microphoneKeySource,
        destination: MicrophoneKey.microphoneKeyDestination
    )
    let hid = FakeHIDUtility(mappings: [own], requiredProduct: MicrophoneKeyboard.product)
    let key = MicrophoneKey(hid: hid, defaults: defaults)
    let status = await key.configure(true)
    #expect(status == .active)
    #expect(!defaults.bool(forKey: MicrophoneKey.ownershipDefaultsKey))
    #expect(!hid.recordedCalls().contains { $0.contains("--set") })
    #expect(hid.currentMappings() == [own])

    defaults.set(true, forKey: MicrophoneKey.ownershipDefaultsKey)
    let ownedStatus = await key.configure(true)
    #expect(ownedStatus == .active)
    #expect(!hid.recordedCalls().contains { $0.contains("--set") })
}

@Test
func microphoneKeyHonorsOwnershipMarkerWhenAbortingHalfAppliedMapping() async {
    let (defaults, suite) = makeMicrophoneDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let own = KeyMapping(
        source: MicrophoneKey.microphoneKeySource,
        destination: MicrophoneKey.microphoneKeyDestination
    )
    defaults.set(true, forKey: MicrophoneKey.ownershipDefaultsKey)
    let hid = FakeHIDUtility(mappings: [own], requiredProduct: MicrophoneKeyboard.product)
    let key = MicrophoneKey(hid: hid, defaults: defaults)
    let status = await key.configure(false)
    #expect(status == .off)
    #expect(hid.currentMappings().isEmpty)
    #expect(!defaults.bool(forKey: MicrophoneKey.ownershipDefaultsKey))
}

private func makeCaptureFixture() -> (
    original: ClipboardSnapshot,
    pasteboard: FakePasteboard,
    owner: ClipboardOwner
) {
    let original = FakeFixtures.multiTypeSnapshot()
    let pasteboard = FakePasteboard(snapshot: original, changeCount: 5)
    let owner = ClipboardOwner(pasteboard: pasteboard, clock: FakeClock())
    return (original, pasteboard, owner)
}

@Test
func captureDoesNotCopyWhenFocusLostBeforeCopy() async {
    let fixture = makeCaptureFixture()
    let checks = ReviewBox(0)
    let copied = ReviewBox(false)
    let result = await fixture.owner.enqueueCapture(
        expected: nil,
        whileFocused: {
            let next = checks.value + 1
            checks.value = next
            return next < 2
        },
        copy: {
            copied.value = true
            return true
        }
    )
    #expect(result == .failed)
    #expect(!copied.value)
    #expect(fixture.pasteboard.currentSnapshot() == fixture.original)
}

@Test
func captureRestoresNothingWhenFocusLostBeforeCopyChanges() async {
    let fixture = makeCaptureFixture()
    let checks = ReviewBox(0)
    let result = await fixture.owner.enqueueCapture(
        expected: nil,
        whileFocused: {
            let next = checks.value + 1
            checks.value = next
            return next < 3
        },
        copy: {
            true
        }
    )
    #expect(result == .failed)
    #expect(fixture.pasteboard.currentSnapshot() == fixture.original)
}

@Test
func captureReturnsFailedWhenCopyNeverChangesClipboard() async {
    let fixture = makeCaptureFixture()
    let result = await fixture.owner.enqueueCapture(
        expected: nil,
        whileFocused: { true },
        copy: { true }
    )
    #expect(result == .failed)
    #expect(fixture.pasteboard.currentSnapshot() == fixture.original)
}

@Test
func captureDoesNotRestoreWhenCancelledBeforeCopyChanges() async {
    let fixture = makeCaptureFixture()
    let result = await Task {
        await fixture.owner.enqueueCapture(
            expected: nil,
            whileFocused: { true },
            copy: {
                withUnsafeCurrentTask { $0?.cancel() }
                return true
            }
        )
    }.value
    #expect(result == .failed)
    #expect(fixture.pasteboard.currentSnapshot() == fixture.original)
}

@Test
func captureRestoresOriginalWhenFocusLostAfterCopy() async {
    let fixture = makeCaptureFixture()
    let checks = ReviewBox(0)
    let result = await fixture.owner.enqueueCapture(
        expected: nil,
        whileFocused: {
            let next = checks.value + 1
            checks.value = next
            return next < 3
        },
        copy: {
            fixture.pasteboard.writeTextExternally("Selection")
            return true
        }
    )
    #expect(result == .failed)
    #expect(fixture.pasteboard.currentSnapshot() == fixture.original)
}

@Test
func captureRestoresOriginalWhenCopyReturnsFalseAfterChange() async {
    let fixture = makeCaptureFixture()
    let result = await fixture.owner.enqueueCapture(
        expected: nil,
        whileFocused: { true },
        copy: {
            fixture.pasteboard.writeTextExternally("Selection")
            return false
        }
    )
    #expect(result == .failed)
    #expect(fixture.pasteboard.currentSnapshot() == fixture.original)
}

@Test
func captureRestoresOriginalWhenCancelledAfterCopy() async {
    let fixture = makeCaptureFixture()
    let result = await Task {
        await fixture.owner.enqueueCapture(
            expected: nil,
            whileFocused: { true },
            copy: {
                fixture.pasteboard.writeTextExternally("Selection")
                withUnsafeCurrentTask { $0?.cancel() }
                return true
            }
        )
    }.value
    #expect(result == .failed)
    #expect(fixture.pasteboard.currentSnapshot() == fixture.original)
}

@Test
func captureRestoresOriginalWhenCopiedTextIsUnreadable() async {
    let fixture = makeCaptureFixture()
    let result = await fixture.owner.enqueueCapture(
        expected: nil,
        whileFocused: { true },
        copy: {
            fixture.pasteboard.replaceExternally(with: ClipboardSnapshot(items: [
                ClipboardItem(entries: [
                    ClipboardEntry(type: "public.tiff", data: Data([255]))
                ])
            ]))
            return true
        }
    )
    #expect(result == .failed)
    #expect(fixture.pasteboard.currentSnapshot() == fixture.original)
}

@Test
func captureKeepsExternalClipboardChangeAfterCopy() async {
    let fixture = makeCaptureFixture()
    let outside = FakeFixtures.textSnapshot("From another app")
    let checks = ReviewBox(0)
    let result = await fixture.owner.enqueueCapture(
        expected: nil,
        whileFocused: {
            let next = checks.value + 1
            checks.value = next
            if next == 3 {
                fixture.pasteboard.replaceExternally(with: outside)
            }
            return true
        },
        copy: {
            fixture.pasteboard.writeTextExternally("Selection")
            return true
        }
    )
    #expect(result == .failed)
    #expect(fixture.pasteboard.currentSnapshot() == outside)
}

@Test
func captureDoesNotPressCopyWhenCancelled() async {
    let fixture = makeCaptureFixture()
    let checks = ReviewBox(0)
    let copied = ReviewBox(false)
    let result = await Task {
        await fixture.owner.enqueueCapture(
            expected: nil,
            whileFocused: {
                let next = checks.value + 1
                checks.value = next
                if next == 2 {
                    withUnsafeCurrentTask { $0?.cancel() }
                }
                return true
            },
            copy: {
                copied.value = true
                fixture.pasteboard.writeTextExternally("Selection")
                return true
            }
        )
    }.value
    #expect(result == .failed)
    #expect(!copied.value)
    #expect(fixture.pasteboard.currentSnapshot() == fixture.original)
}

private final class ScriptedPasteboard: AmapoaniDesktop.Pasteboard, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [ClipboardItem]
    private var currentCount: Int
    private let restricted: Bool
    private var forcedRead: ClipboardReadResult?
    private var readCount = 0
    private var writeCount = 0
    private var failWrite = false
    private var failNextWrite = false
    private var mutateOnFailNextWrite = false
    private var clearHook: (@Sendable () -> Void)?
    var failClear = false

    init(
        snapshot: ClipboardSnapshot = ClipboardSnapshot(items: []),
        changeCount: Int = 0,
        restricted: Bool = false
    ) {
        self.items = snapshot.items
        self.currentCount = changeCount
        self.restricted = restricted
    }

    func setForcedRead(_ result: ClipboardReadResult?) {
        lock.withLock { forcedRead = result }
    }

    func setFailWrite(_ value: Bool) {
        lock.withLock { failWrite = value }
    }

    func setFailNextWrite(mutatesBoard: Bool) {
        lock.withLock {
            failNextWrite = true
            mutateOnFailNextWrite = mutatesBoard
        }
    }

    func setClearHook(_ hook: (@Sendable () -> Void)?) {
        lock.withLock { clearHook = hook }
    }

    var reads: Int {
        lock.withLock { readCount }
    }

    var writes: Int {
        lock.withLock { writeCount }
    }

    func currentSnapshot() -> ClipboardSnapshot {
        lock.withLock { ClipboardSnapshot(items: items) }
    }

    var changeCount: Int {
        lock.withLock { currentCount }
    }

    var isAccessRestricted: Bool { restricted }

    func read() -> ClipboardReadResult {
        lock.withLock {
            readCount += 1
            if let forcedRead { return forcedRead }
            if restricted { return .restricted }
            if items.isEmpty { return .empty }
            return .snapshot(ClipboardSnapshot(items: items))
        }
    }

    func clearContents(expectedChangeCount: Int) -> PasteboardWriteResult {
        let hook = lock.withLock { clearHook }
        hook?()
        return lock.withLock {
            guard expectedChangeCount == currentCount else { return .changeCountMismatch }
            if failClear { return .failed }
            items = []
            currentCount += 1
            return .written(changeCount: currentCount)
        }
    }

    func write(
        _ snapshot: ClipboardSnapshot,
        expectedChangeCount: Int
    ) -> PasteboardWriteResult {
        lock.withLock {
            guard expectedChangeCount == currentCount else { return .changeCountMismatch }
            writeCount += 1
            if failWrite { return .failed }
            if failNextWrite {
                failNextWrite = false
                if mutateOnFailNextWrite {
                    items = []
                    currentCount += 1
                }
                return .failed
            }
            items = snapshot.items
            currentCount += 1
            return .written(changeCount: currentCount)
        }
    }

    func string() -> String? {
        lock.withLock {
            items.lazy.compactMap { item in
                item.entries.first { $0.type == ClipboardOwner.textType }?.string
            }.first
        }
    }
}

@Test(arguments: [
    ClipboardReadResult.protected(.concealed),
    .protected(.oversized),
    .protected(.promisedFile),
    .restricted,
    .failed
])
func copyReplacesAnyClipboardWithoutSnapshot(_ readResult: ClipboardReadResult) async {
    let original = FakeFixtures.textSnapshot("Original")
    let pasteboard = ScriptedPasteboard(snapshot: original, changeCount: 9)
    pasteboard.setForcedRead(readResult)
    let owner = ClipboardOwner(pasteboard: pasteboard, clock: FakeClock())
    let result = await owner.enqueueCopyText("User copy")
    #expect(result == .copied)
    #expect(pasteboard.reads == 0)
    #expect(pasteboard.string() == "User copy")
    #expect(pasteboard.changeCount > 9)
}

@Test
func copyDoesNotOverwriteConcurrentChange() async {
    let original = FakeFixtures.textSnapshot("Original")
    let outside = FakeFixtures.textSnapshot("External")
    let pasteboard = ScriptedPasteboard(snapshot: original, changeCount: 4)
    let externalBox = ReviewBox<ClipboardSnapshot>(outside)
    pasteboard.setClearHook {
        pasteboard.setClearHook(nil)
        _ = pasteboard.write(externalBox.value, expectedChangeCount: pasteboard.changeCount)
    }
    let owner = ClipboardOwner(pasteboard: pasteboard, clock: FakeClock())
    let result = await owner.enqueueCopyText("User copy")
    #expect(result == .failed)
    #expect(pasteboard.string() == "External")
}

@Test
func copyReportsWriteFailure() async {
    let original = FakeFixtures.textSnapshot("Original")
    let pasteboard = ScriptedPasteboard(snapshot: original, changeCount: 4)
    pasteboard.setFailWrite(true)
    let owner = ClipboardOwner(pasteboard: pasteboard, clock: FakeClock())
    let result = await owner.enqueueCopyText("User copy")
    #expect(result == .failed)
    #expect(pasteboard.writes == 1)
}

private func makeUniquePasteboard(text: String = "Original") -> (NSPasteboard, ClipboardSnapshot) {
    let board = NSPasteboard(name: NSPasteboard.Name("amapoani.t1-2.\(UUID().uuidString)"))
    board.clearContents()
    let item = NSPasteboardItem()
    item.setString(text, forType: .string)
    _ = board.writeObjects([item])
    return (board, FakeFixtures.textSnapshot(text))
}

@Test
func systemPasteboardWriteDoesNotClearTwice() {
    let (board, _) = makeUniquePasteboard()
    defer { board.releaseGlobally() }
    let initial = board.changeCount
    let counts = ReviewBox<[Int]>([])
    let system = SystemPasteboard(
        pasteboard: board,
        maximumBytes: DesktopLimits.clipboardMaximumBytes,
        writeObjects: { target, items in
            let current = target.changeCount
            counts.value.append(current)
            return target.writeObjects(items)
        }
    )
    guard case .written(let cleared) = system.clearContents(expectedChangeCount: initial) else {
        Issue.record("Expected clear to succeed")
        return
    }
    let newSnapshot = FakeFixtures.textSnapshot("New")
    let result = system.write(newSnapshot, expectedChangeCount: cleared)
    guard case .written(let finalCount) = result else {
        Issue.record("Expected write to succeed, got \(result)")
        return
    }
    #expect(counts.value == [cleared])
    #expect(finalCount == board.changeCount)
    #expect(board.string(forType: .string) == "New")
    #expect(board.pasteboardItems?.count == 1)
}

@Test
func systemPasteboardWriteRejectsStaleChangeCount() {
    let (board, _) = makeUniquePasteboard()
    defer { board.releaseGlobally() }
    let stale = board.changeCount + 1
    let writes = ReviewBox(0)
    let system = SystemPasteboard(
        pasteboard: board,
        maximumBytes: DesktopLimits.clipboardMaximumBytes,
        writeObjects: { target, items in
            writes.value += 1
            return target.writeObjects(items)
        }
    )
    let result = system.write(FakeFixtures.textSnapshot("New"), expectedChangeCount: stale)
    #expect(result == .changeCountMismatch)
    #expect(writes.value == 0)
    #expect(board.string(forType: .string) == "Original")
}

@Test
func systemPasteboardWriteRestoresOriginalOnFailure() {
    let (board, _) = makeUniquePasteboard()
    defer { board.releaseGlobally() }
    let expected = board.changeCount
    let system = SystemPasteboard(
        pasteboard: board,
        maximumBytes: DesktopLimits.clipboardMaximumBytes,
        writeObjects: { target, _ in
            _ = target.clearContents()
            let partial = NSPasteboardItem()
            partial.setString("Partial", forType: .string)
            _ = target.writeObjects([partial])
            return false
        }
    )
    let result = system.write(FakeFixtures.textSnapshot("New"), expectedChangeCount: expected)
    #expect(result == .failed)
    #expect(board.string(forType: .string) == "Original")
    #expect(board.pasteboardItems?.count == 1)
}

@Test
func outsideClipboardChangeIsKeptWithOwnershipResult() async {
    let original = FakeFixtures.textSnapshot("Original")
    let outside = FakeFixtures.textSnapshot("From another app")
    let pasteboard = FakePasteboard(snapshot: original, changeCount: 5)
    let owner = ClipboardOwner(pasteboard: pasteboard, clock: FakeClock())
    let outcome = await owner.enqueueTemporaryText(
        "Temporary",
        whileFocused: { true }
    ) { owns in
        let ownedBefore = await owns()
        pasteboard.replaceExternally(with: outside)
        let ownedAfter = await owns()
        return [ownedBefore, ownedAfter]
    }
    #expect(outcome == .success([true, false]))
    #expect(pasteboard.currentSnapshot() == outside)
}

@Test
func captureDestinationUsesCaptureTimeLimit() async {
    let app = FakeFixtures.application(
        pid: 6_901,
        bundleIdentifier: "com.example.native",
        name: "Native",
        bundleURL: URL(fileURLWithPath: "/Applications/Native.app")
    )
    let tree = FakeAccessibilityTree()
    let root = AccessibilityElement(1_301)
    let window = AccessibilityElement(1_302)
    let field = AccessibilityElement(1_303)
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
    let apps = ActivationApplications()
    apps.setFrontmost(app)
    apps.setRunning([app])
    let clock = FakeClock()
    let deliverer = DesktopDeliverer(
        accessibility: tree,
        applications: apps,
        clipboard: ClipboardOwner(pasteboard: FakePasteboard(), clock: clock),
        secureInput: FakeSecureInput(),
        clock: clock
    )
    let captured = await deliverer.captureDestination()
    guard case .destination = captured else {
        Issue.record("Expected destination, got \(captured)")
        return
    }
    let timeouts = tree.recordedTimeouts()
    #expect(!timeouts.isEmpty)
    #expect(timeouts.allSatisfy { $0.0 == DesktopTimeouts.captureDestination })
}

@Test @MainActor
func geckoAlreadyFrontmostAtStartupIsWarmed() async {
    let app = makeGeckoApp(pid: 6_951)
    let apps = ActivationApplications()
    apps.setFrontmost(app)
    apps.setRunning([app])
    let backing = FakeAccessibilityTree()
    let root = AccessibilityElement(1_401)
    backing.setApplicationElement(root, for: app.processIdentifier)
    backing.addNode(root, attributes: ["AXRole": .string("AXApplication")])
    let tree = ReviewTree(backing)
    let clock = FakeClock()
    let reader = DesktopSelectionReader(
        accessibility: tree,
        applications: apps,
        clipboard: ClipboardOwner(pasteboard: FakePasteboard(), clock: clock),
        secureInput: FakeSecureInput(),
        clock: clock
    )
    let warmed = await waitUntil { tree.roleReads().filter { $0 == root }.count >= 1 }
    #expect(warmed)
    apps.sendActivation(app)
    try? await Task.sleep(for: .milliseconds(30))
    #expect(tree.roleReads().filter { $0 == root }.count == 1)
    #expect(!tree.sawMainThreadCall)
    _ = reader
}

@Test @MainActor
func geckoWarmTimeoutIsRetriedOnNextActivation() async {
    let app = makeGeckoApp(pid: 6_952)
    let apps = ActivationApplications()
    apps.setFrontmost(app)
    apps.setRunning([app])
    let backing = FakeAccessibilityTree()
    let root = AccessibilityElement(1_411)
    backing.setApplicationElement(root, for: app.processIdentifier)
    backing.addNode(root, attributes: ["AXRole": .string("AXApplication")])
    backing.setAttributeResult(.timedOut, for: "AXRole", on: root)
    let tree = ReviewTree(backing)
    let clock = FakeClock()
    let reader = DesktopSelectionReader(
        accessibility: tree,
        applications: apps,
        clipboard: ClipboardOwner(pasteboard: FakePasteboard(), clock: clock),
        secureInput: FakeSecureInput(),
        clock: clock
    )
    let firstAttempt = await waitUntil { tree.roleReads().filter { $0 == root }.count >= 1 }
    #expect(firstAttempt)
    try? await Task.sleep(for: .milliseconds(20))
    #expect(tree.roleReads().filter { $0 == root }.count == 1)
    backing.setAttributeValue("AXRole", .string("AXApplication"), on: root)
    apps.sendActivation(app)
    let retried = await waitUntil { tree.roleReads().filter { $0 == root }.count >= 2 }
    #expect(retried)
    apps.sendActivation(app)
    try? await Task.sleep(for: .milliseconds(30))
    #expect(tree.roleReads().filter { $0 == root }.count == 2)
    #expect(!tree.sawMainThreadCall)
    _ = reader
}

@Test
func temporaryTextWriteFailureRestoresOriginalWithFake() async {
    let original = FakeFixtures.multiTypeSnapshot()
    let pasteboard = ScriptedPasteboard(snapshot: original, changeCount: 7)
    pasteboard.setFailNextWrite(mutatesBoard: true)
    let owner = ClipboardOwner(pasteboard: pasteboard, clock: FakeClock())
    let outcome: ClipboardOperation<Bool> = await owner.enqueueTemporaryText(
        "Temporary",
        whileFocused: { true }
    ) { _ in
        true
    }
    #expect(outcome == .failed)
    #expect(pasteboard.currentSnapshot() == original)
}

@Test
func temporaryTextWriteFailureRestoresOriginalWithSystemPasteboard() async {
    let (board, original) = makeUniquePasteboard(text: "Original")
    defer { board.releaseGlobally() }
    let system = SystemPasteboard(
        pasteboard: board,
        maximumBytes: DesktopLimits.clipboardMaximumBytes,
        writeObjects: { _, _ in false }
    )
    let owner = ClipboardOwner(pasteboard: system, clock: FakeClock())
    let outcome: ClipboardOperation<Bool> = await owner.enqueueTemporaryText(
        "Temporary",
        whileFocused: { true }
    ) { _ in
        true
    }
    #expect(outcome == .failed)
    #expect(board.string(forType: .string) == "Original")
    #expect(board.pasteboardItems?.count == 1)
    #expect(original.string(forType: ClipboardOwner.textType) == "Original")
}
