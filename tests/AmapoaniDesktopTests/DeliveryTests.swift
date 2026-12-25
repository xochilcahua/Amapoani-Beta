import Testing
import Foundation
import CoreGraphics
import AmapoaniDesktop

private struct DeliveryFixture {
    let app: DesktopApplication
    let tree: FakeAccessibilityTree
    let applications: FakeApplications
    let pasteboard: FakePasteboard
    let clipboard: ClipboardOwner
    let clock: FakeClock
    let deliverer: DesktopDeliverer
    let root: AccessibilityElement
    let window: AccessibilityElement
    let field: AccessibilityElement
    let web: AccessibilityElement?
}

private func makeNativeFixture(
    contents: String = "Hello",
    range: TextRange = TextRange(location: 5, length: 0)
) -> DeliveryFixture {
    let app = FakeFixtures.application(
        pid: 8_001,
        bundleIdentifier: "com.example.native",
        name: "Native",
        bundleURL: URL(fileURLWithPath: "/Applications/Native.app")
    )
    let tree = FakeAccessibilityTree()
    let root = AccessibilityElement(101)
    let window = AccessibilityElement(102)
    let field = AccessibilityElement(103)
    tree.setApplicationElement(root, for: app.processIdentifier)
    tree.addNode(root, attributes: [
        "AXRole": .string("AXApplication"),
        "AXFocusedWindow": .element(window),
        "AXFocusedUIElement": .element(field)
    ])
    tree.addNode(window, attributes: [
        "AXRole": .string("AXWindow"),
        "AXPosition": .point(.zero),
        "AXSize": .size(CGSize(width: 1_000, height: 800))
    ], parent: root)
    tree.addNode(field, attributes: [
        "AXRole": .string("AXTextField"),
        "AXValue": .string(contents),
        "AXSelectedText": .string(""),
        "AXSelectedTextRange": .range(range),
        "AXEnabled": .bool(true)
    ], parent: window, settable: ["AXSelectedText", "AXValue"])
    FakeFixtures.installEditMenu(on: tree, root: root)
    let applications = FakeApplications()
    applications.setFrontmost(app)
    applications.setRunning([app])
    applications.setBundleContents([], for: app.bundleURL)
    let clock = FakeClock()
    let pasteboard = FakePasteboard()
    let clipboard = ClipboardOwner(pasteboard: pasteboard, clock: clock)
    let deliverer = DesktopDeliverer(
        accessibility: tree,
        applications: applications,
        clipboard: clipboard,
        secureInput: FakeSecureInput(),
        clock: clock
    )
    return DeliveryFixture(
        app: app,
        tree: tree,
        applications: applications,
        pasteboard: pasteboard,
        clipboard: clipboard,
        clock: clock,
        deliverer: deliverer,
        root: root,
        window: window,
        field: field,
        web: nil
    )
}

private func makeWebFixture(
    contents: String = "Hello",
    range: TextRange = TextRange(location: 5, length: 0),
    pasteboard: FakePasteboard = FakePasteboard()
) -> DeliveryFixture {
    let app = FakeFixtures.application(
        pid: 8_002,
        bundleIdentifier: "com.example.browser",
        name: "Browser",
        bundleURL: URL(fileURLWithPath: "/Applications/Browser.app")
    )
    let tree = FakeAccessibilityTree()
    let root = AccessibilityElement(201)
    let window = AccessibilityElement(202)
    let web = AccessibilityElement(203)
    let field = AccessibilityElement(204)
    tree.setApplicationElement(root, for: app.processIdentifier)
    tree.addNode(root, attributes: [
        "AXRole": .string("AXApplication"),
        "AXFocusedWindow": .element(window),
        "AXFocusedUIElement": .element(field)
    ])
    tree.addNode(window, attributes: [
        "AXRole": .string("AXWindow"),
        "AXPosition": .point(.zero),
        "AXSize": .size(CGSize(width: 1_000, height: 800))
    ], parent: root)
    tree.addNode(web, attributes: [
        "AXRole": .string("AXWebArea"),
        "AXSelectedText": .string(""),
        "AXPosition": .point(.zero),
        "AXSize": .size(CGSize(width: 900, height: 700))
    ], parent: window)
    tree.addNode(field, attributes: [
        "AXRole": .string("AXTextArea"),
        "AXValue": .string(contents),
        "AXSelectedText": .string(""),
        "AXSelectedTextRange": .range(range),
        "AXEnabled": .bool(true)
    ], parent: web, settable: ["AXValue", "AXSelectedText"])
    tree.setChildren([web], of: window)
    tree.setChildren([field], of: web)
    FakeFixtures.installEditMenu(on: tree, root: root)
    let applications = FakeApplications()
    applications.setFrontmost(app)
    applications.setRunning([app])
    applications.setBundleContents([], for: app.bundleURL)
    let clock = FakeClock()
    let clipboard = ClipboardOwner(pasteboard: pasteboard, clock: clock)
    let deliverer = DesktopDeliverer(
        accessibility: tree,
        applications: applications,
        clipboard: clipboard,
        secureInput: FakeSecureInput(),
        clock: clock
    )
    return DeliveryFixture(
        app: app,
        tree: tree,
        applications: applications,
        pasteboard: pasteboard,
        clipboard: clipboard,
        clock: clock,
        deliverer: deliverer,
        root: root,
        window: window,
        field: field,
        web: web
    )
}

private func captureDestination(_ fixture: DeliveryFixture) async -> Destination? {
    let capture = await fixture.deliverer.captureDestination()
    guard case .destination(let destination) = capture else {
        Issue.record("Expected a captured destination, got \(capture)")
        return nil
    }
    return destination
}

@Test func sameFieldDeliversAndDestinationSurvivesEndedScope() async {
    let fixture = makeNativeFixture()
    guard let destination = await captureDestination(fixture) else { return }
    #expect(destination.application == fixture.app)
    #expect(destination.window == fixture.window)
    #expect(destination.field == fixture.field)
    #expect(destination.contents == "Hello")
    #expect(destination.range == TextRange(location: 5, length: 0))
    #expect(destination.insertion == .accessibility)
    #expect(fixture.tree.activeScopeCount() == 0)
    let check = await fixture.deliverer.checkDestination(destination)
    #expect(check == .verified)
    let result = await fixture.deliverer.deliver(" world", to: destination)
    #expect(result == .delivered)
    #expect(fixture.tree.invalidScopeUseCount() == 0)
    #expect(fixture.tree.activeScopeCount() == 0)
    #expect(fixture.tree.storedValue("AXValue", of: fixture.field) == .string("Hello world"))
    #expect(
        fixture.tree.storedValue("AXSelectedTextRange", of: fixture.field)
            == .range(TextRange(location: 11, length: 0))
    )
}

@Test func changedFieldContentsRejectsDelivery() async {
    let fixture = makeNativeFixture()
    guard let destination = await captureDestination(fixture) else { return }
    fixture.tree.setAttributeValue("AXValue", .string("Hello there"), on: fixture.field)
    let check = await fixture.deliverer.checkDestination(destination)
    #expect(check == .destinationChanged)
    let result = await fixture.deliverer.deliver(" world", to: destination)
    #expect(result == .failed(.destinationChanged))
    #expect(fixture.tree.storedValue("AXValue", of: fixture.field) == .string("Hello there"))
    #expect(fixture.tree.invalidScopeUseCount() == 0)
}

@Test func changedFocusedFieldRejectsDelivery() async {
    let fixture = makeNativeFixture()
    guard let destination = await captureDestination(fixture) else { return }
    let otherField = AccessibilityElement(150)
    fixture.tree.addNode(otherField, attributes: [
        "AXRole": .string("AXTextField"),
        "AXValue": .string("Other"),
        "AXSelectedText": .string(""),
        "AXSelectedTextRange": .range(TextRange(location: 0, length: 0)),
        "AXEnabled": .bool(true)
    ], parent: fixture.window, settable: ["AXSelectedText"])
    fixture.tree.setAttributeValue("AXFocusedUIElement", .element(otherField), on: fixture.root)
    let check = await fixture.deliverer.checkDestination(destination)
    #expect(check == .focusChanged)
    let result = await fixture.deliverer.deliver(" world", to: destination)
    #expect(result == .failed(.focusChanged))
    #expect(fixture.tree.storedValue("AXValue", of: fixture.field) == .string("Hello"))
    #expect(fixture.tree.storedValue("AXValue", of: otherField) == .string("Other"))
}

@Test func closedApplicationRejectsDelivery() async {
    let fixture = makeNativeFixture()
    guard let destination = await captureDestination(fixture) else { return }
    let closed = DesktopApplication(
        processIdentifier: fixture.app.processIdentifier,
        bundleIdentifier: fixture.app.bundleIdentifier,
        localizedName: fixture.app.localizedName,
        bundleURL: fixture.app.bundleURL,
        launchDate: fixture.app.launchDate,
        isTerminated: true
    )
    let finder = FakeFixtures.application(
        pid: 8_099,
        bundleIdentifier: "com.apple.finder",
        name: "Finder",
        bundleURL: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
    )
    fixture.applications.setRunning([closed, finder])
    fixture.applications.setFrontmost(finder)
    let check = await fixture.deliverer.checkDestination(destination)
    switch check {
    case .none, .unavailable, .focusChanged:
        break
    default:
        Issue.record("Unexpected check result for closed application: \(check)")
    }
    let result = await fixture.deliverer.deliver(" world", to: destination)
    guard case .failed(let failure) = result else {
        Issue.record("Expected failed delivery for closed application, got \(result)")
        return
    }
    switch failure {
    case .unavailable, .focusChanged:
        break
    default:
        Issue.record("Unexpected delivery failure for closed application: \(failure)")
    }
    #expect(fixture.tree.storedValue("AXValue", of: fixture.field) == .string("Hello"))
}

@Test func movedCursorRejectsDelivery() async {
    let fixture = makeNativeFixture()
    guard let destination = await captureDestination(fixture) else { return }
    fixture.tree.setAttributeValue(
        "AXSelectedTextRange",
        .range(TextRange(location: 0, length: 0)),
        on: fixture.field
    )
    let check = await fixture.deliverer.checkDestination(destination)
    #expect(check == .destinationChanged)
    let result = await fixture.deliverer.deliver(" world", to: destination)
    #expect(result == .failed(.destinationChanged))
    #expect(fixture.tree.storedValue("AXValue", of: fixture.field) == .string("Hello"))
    #expect(
        fixture.tree.storedValue("AXSelectedTextRange", of: fixture.field)
            == .range(TextRange(location: 0, length: 0))
    )
}

@Test func unverifiableInsertionReportsUnverified() async {
    let fixture = makeNativeFixture()
    guard let destination = await captureDestination(fixture) else { return }
    fixture.tree.setSetAttributeHandler { name, element, _, _ in
        if element == fixture.field, name == "AXSelectedText" || name == "AXValue" {
            return .success
        }
        return nil
    }
    let result = await fixture.deliverer.deliver(" world", to: destination)
    #expect(result == .unverified)
    #expect(fixture.tree.storedValue("AXValue", of: fixture.field) == .string("Hello"))
}

@Test func protectedClipboardReportsProtectionAndLeavesClipboardUntouched() async {
    let concealed = ClipboardSnapshot(items: [
        ClipboardItem(entries: [
            ClipboardEntry(type: "org.nspasteboard.ConcealedType", data: Data([1, 2, 3]))
        ])
    ])
    let pasteboard = FakePasteboard(snapshot: concealed, changeCount: 4)
    let fixture = makeWebFixture(pasteboard: pasteboard)
    guard let destination = await captureDestination(fixture) else { return }
    #expect(destination.insertion == .paste)
    let beforeSnapshot = pasteboard.currentSnapshot()
    let beforeCount = pasteboard.changeCount
    let result = await fixture.deliverer.deliver(" world", to: destination)
    #expect(result == .failed(.clipboardProtected(.concealed)))
    #expect(pasteboard.currentSnapshot() == beforeSnapshot)
    #expect(pasteboard.changeCount == beforeCount)
    #expect(fixture.tree.storedValue("AXValue", of: fixture.field) == .string("Hello"))
    #expect(fixture.tree.recordedPerformActions().isEmpty)
}

@Test func failedClipboardSnapshotReportsSnapshotFailure() async {
    let pasteboard = FakePasteboard(snapshot: FakeFixtures.textSnapshot("Original"), changeCount: 2)
    pasteboard.setForcedRead(.failed)
    let fixture = makeWebFixture(pasteboard: pasteboard)
    guard let destination = await captureDestination(fixture) else { return }
    let beforeSnapshot = pasteboard.currentSnapshot()
    let beforeCount = pasteboard.changeCount
    let result = await fixture.deliverer.deliver(" world", to: destination)
    #expect(result == .failed(.clipboardSnapshotFailed))
    #expect(pasteboard.currentSnapshot() == beforeSnapshot)
    #expect(pasteboard.changeCount == beforeCount)
    #expect(fixture.tree.storedValue("AXValue", of: fixture.field) == .string("Hello"))
}
