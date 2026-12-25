import Testing
import Foundation
import CoreGraphics
import AmapoaniDesktop

private let selectionApp = FakeFixtures.application(
    pid: 7_001,
    bundleIdentifier: "com.example.native",
    name: "Native",
    bundleURL: URL(fileURLWithPath: "/Applications/Native.app")
)

private func makeSelectionReader(
    tree: FakeAccessibilityTree,
    app: DesktopApplication = selectionApp,
    secureInput: FakeSecureInput = FakeSecureInput(),
    pasteboard: FakePasteboard = FakePasteboard(),
    clock: FakeClock = FakeClock()
) -> (DesktopSelectionReader, ClipboardOwner, FakeApplications) {
    let applications = FakeApplications()
    applications.setFrontmost(app)
    applications.setRunning([app])
    let clipboard = ClipboardOwner(pasteboard: pasteboard, clock: clock)
    let reader = DesktopSelectionReader(
        accessibility: tree,
        applications: applications,
        clipboard: clipboard,
        secureInput: secureInput,
        clock: clock
    )
    return (reader, clipboard, applications)
}

private func addRootWindow(
    to tree: FakeAccessibilityTree,
    root: AccessibilityElement,
    window: AccessibilityElement,
    field: AccessibilityElement?,
    pid: pid_t = 7_001
) {
    tree.setApplicationElement(root, for: pid)
    var rootAttributes: [String: AccessibilityValue] = [
        "AXRole": .string("AXApplication"),
        "AXFocusedWindow": .element(window)
    ]
    if let field {
        rootAttributes["AXFocusedUIElement"] = .element(field)
    }
    tree.addNode(root, attributes: rootAttributes)
    tree.addNode(window, attributes: [
        "AXRole": .string("AXWindow"),
        "AXPosition": .point(.zero),
        "AXSize": .size(CGSize(width: 1_000, height: 800))
    ], parent: root)
}

private func collapsedFieldAttributes() -> [String: AccessibilityValue] {
    [
        "AXRole": .string("AXTextArea"),
        "AXValue": .string(""),
        "AXSelectedText": .string(""),
        "AXSelectedTextRange": .range(TextRange(location: 0, length: 0)),
        "AXEnabled": .bool(true)
    ]
}

@Test func emptyComposerWithHighlightedPageTextReturnsPageText() async {
    let tree = FakeAccessibilityTree()
    let root = AccessibilityElement(1)
    let window = AccessibilityElement(2)
    let web = AccessibilityElement(3)
    let field = AccessibilityElement(4)
    tree.setApplicationElement(root, for: selectionApp.processIdentifier)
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
        "AXSelectedText": .string("Highlighted page text"),
        "AXPosition": .point(.zero),
        "AXSize": .size(CGSize(width: 900, height: 700))
    ], parent: window)
    tree.addNode(field, attributes: collapsedFieldAttributes(), parent: web)
    tree.setChildren([web], of: window)
    tree.setChildren([field], of: web)
    FakeFixtures.installEditMenu(on: tree, root: root)
    let pasteboard = FakePasteboard()
    let (reader, _, _) = makeSelectionReader(tree: tree, pasteboard: pasteboard)
    let result = await reader.readSelection()
    #expect(result == .text("Highlighted page text"))
    #expect(tree.recordedPerformActions().isEmpty)
    #expect(pasteboard.changeCount == 0)
}

@Test func emptyComposerWithoutPageSelectionReturnsEmptyWithoutCopy() async {
    let tree = FakeAccessibilityTree()
    let root = AccessibilityElement(1)
    let window = AccessibilityElement(2)
    let web = AccessibilityElement(3)
    let field = AccessibilityElement(4)
    tree.setApplicationElement(root, for: selectionApp.processIdentifier)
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
    tree.addNode(field, attributes: collapsedFieldAttributes(), parent: web)
    tree.setChildren([web], of: window)
    tree.setChildren([field], of: web)
    FakeFixtures.installEditMenu(on: tree, root: root)
    let pasteboard = FakePasteboard()
    let (reader, _, _) = makeSelectionReader(tree: tree, pasteboard: pasteboard)
    let result = await reader.readSelection()
    #expect(result == .empty)
    #expect(tree.recordedPerformActions().isEmpty)
    #expect(pasteboard.changeCount == 0)
}

@Test func parentChainFortyLevelsDeepFindsWebSelection() async {
    let tree = FakeAccessibilityTree()
    let root = AccessibilityElement(1)
    let window = AccessibilityElement(2)
    let web = AccessibilityElement(3)
    let field = AccessibilityElement(4)
    tree.setApplicationElement(root, for: selectionApp.processIdentifier)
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
        "AXSelectedText": .string("Deep page text"),
        "AXPosition": .point(.zero),
        "AXSize": .size(CGSize(width: 900, height: 700))
    ], parent: window)
    var parent = web
    var identifier: UInt64 = 500
    for _ in 0..<39 {
        let node = AccessibilityElement(identifier)
        identifier += 1
        tree.addNode(node, attributes: ["AXRole": .string("AXGroup")], parent: parent)
        parent = node
    }
    tree.addNode(field, attributes: collapsedFieldAttributes(), parent: parent)
    FakeFixtures.installEditMenu(on: tree, root: root)
    let pasteboard = FakePasteboard()
    let (reader, _, _) = makeSelectionReader(tree: tree, pasteboard: pasteboard)
    let result = await reader.readSelection()
    #expect(result == .text("Deep page text"))
    #expect(tree.recordedPerformActions().isEmpty)
    #expect(pasteboard.changeCount == 0)
}

@Test func parentChainSixtyFiveLevelsDeepEndsCleanly() async {
    let tree = FakeAccessibilityTree()
    let root = AccessibilityElement(1)
    let window = AccessibilityElement(2)
    let web = AccessibilityElement(3)
    let field = AccessibilityElement(4)
    tree.setApplicationElement(root, for: selectionApp.processIdentifier)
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
        "AXSelectedText": .string("Too deep page text"),
        "AXPosition": .point(.zero),
        "AXSize": .size(CGSize(width: 900, height: 700))
    ], parent: window)
    var parent = web
    var identifier: UInt64 = 500
    for _ in 0..<64 {
        let node = AccessibilityElement(identifier)
        identifier += 1
        tree.addNode(node, attributes: ["AXRole": .string("AXGroup")], parent: parent)
        parent = node
    }
    tree.addNode(field, attributes: collapsedFieldAttributes(), parent: parent)
    FakeFixtures.installEditMenu(on: tree, root: root)
    let pasteboard = FakePasteboard()
    let (reader, _, _) = makeSelectionReader(tree: tree, pasteboard: pasteboard)
    let result = await reader.readSelection()
    #expect(result == .empty)
    #expect(tree.parentCallCount() <= Int(DesktopLimits.maximumParentDepth) + 1)
    #expect(tree.recordedPerformActions().isEmpty)
    #expect(pasteboard.changeCount == 0)
}

@Test func cyclicParentTreeEndsCleanly() async {
    let tree = FakeAccessibilityTree()
    let root = AccessibilityElement(1)
    let window = AccessibilityElement(2)
    let field = AccessibilityElement(4)
    let nodeA = AccessibilityElement(20)
    let nodeB = AccessibilityElement(21)
    tree.setApplicationElement(root, for: selectionApp.processIdentifier)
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
    tree.addNode(nodeA, attributes: ["AXRole": .string("AXGroup")], parent: nodeB)
    tree.addNode(nodeB, attributes: ["AXRole": .string("AXGroup")], parent: nodeA)
    tree.addNode(field, attributes: collapsedFieldAttributes(), parent: nodeA)
    FakeFixtures.installEditMenu(on: tree, root: root)
    let pasteboard = FakePasteboard()
    let (reader, _, _) = makeSelectionReader(tree: tree, pasteboard: pasteboard)
    let result = await reader.readSelection()
    #expect(result == .empty || result == .unavailable)
    #expect(tree.parentCallCount() > 0)
    #expect(tree.parentCallCount() <= Int(DesktopLimits.maximumParentDepth) + 1)
    #expect(tree.recordedPerformActions().isEmpty)
    #expect(pasteboard.changeCount == 0)
}

@Test func timedOutAccessibilityCallEnds() async {
    let tree = FakeAccessibilityTree()
    let root = AccessibilityElement(1)
    tree.setApplicationElement(root, for: selectionApp.processIdentifier)
    tree.addNode(root)
    tree.setAttributeResult(.timedOut, for: "AXRole", on: root)
    tree.setAttributeResult(.timedOut, for: "AXFocusedWindow", on: root)
    tree.setAttributeResult(.timedOut, for: "AXFocusedUIElement", on: root)
    let (reader, _, _) = makeSelectionReader(tree: tree)
    let result = await reader.readSelection()
    #expect(result == .unavailable)
    #expect(!tree.recordedAttributeNames().isEmpty)
    #expect(tree.invalidScopeUseCount() == 0)
    #expect(tree.activeScopeCount() == 0)
}

@Test func passwordFieldSelectionIsRefused() async {
    let tree = FakeAccessibilityTree()
    let root = AccessibilityElement(1)
    let window = AccessibilityElement(2)
    let field = AccessibilityElement(3)
    addRootWindow(to: tree, root: root, window: window, field: field)
    tree.addNode(field, attributes: [
        "AXRole": .string("AXTextField"),
        "AXSubrole": .string("AXSecureTextField"),
        "AXValue": .string("hunter2"),
        "AXSelectedText": .string("hunter2"),
        "AXSelectedTextRange": .range(TextRange(location: 0, length: 7)),
        "AXEnabled": .bool(true)
    ], parent: window)
    FakeFixtures.installEditMenu(on: tree, root: root)
    let pasteboard = FakePasteboard()
    let (reader, _, _) = makeSelectionReader(tree: tree, pasteboard: pasteboard)
    let result = await reader.readSelection()
    #expect(result == .protectedField)
    #expect(tree.recordedPerformActions().isEmpty)
    #expect(pasteboard.changeCount == 0)
    #expect(pasteboard.currentSnapshot().isEmpty)
}

@Test func secureInputRefusesSelectionReading() async {
    let tree = FakeAccessibilityTree()
    let root = AccessibilityElement(1)
    let window = AccessibilityElement(2)
    let field = AccessibilityElement(3)
    addRootWindow(to: tree, root: root, window: window, field: field)
    tree.addNode(field, attributes: [
        "AXRole": .string("AXTextArea"),
        "AXValue": .string("Secret words"),
        "AXSelectedText": .string("Secret words"),
        "AXSelectedTextRange": .range(TextRange(location: 0, length: 12)),
        "AXEnabled": .bool(true)
    ], parent: window)
    FakeFixtures.installEditMenu(on: tree, root: root)
    let pasteboard = FakePasteboard()
    let secureInput = FakeSecureInput(enabled: true)
    let (reader, _, _) = makeSelectionReader(
        tree: tree,
        secureInput: secureInput,
        pasteboard: pasteboard
    )
    let result = await reader.readSelection()
    #expect(result == .protectedField)
    #expect(tree.recordedPerformActions().isEmpty)
    #expect(pasteboard.changeCount == 0)
    #expect(pasteboard.currentSnapshot().isEmpty)
}

@Test func selectedTextInFocusedFieldIsReadDirectly() async {
    let tree = FakeAccessibilityTree()
    let root = AccessibilityElement(1)
    let window = AccessibilityElement(2)
    let field = AccessibilityElement(3)
    addRootWindow(to: tree, root: root, window: window, field: field)
    tree.addNode(field, attributes: [
        "AXRole": .string("AXTextField"),
        "AXValue": .string("Some selected words"),
        "AXSelectedText": .string("selected words"),
        "AXSelectedTextRange": .range(TextRange(location: 5, length: 14)),
        "AXEnabled": .bool(true)
    ], parent: window)
    FakeFixtures.installEditMenu(on: tree, root: root)
    let pasteboard = FakePasteboard()
    let (reader, _, _) = makeSelectionReader(tree: tree, pasteboard: pasteboard)
    let result = await reader.readSelection()
    #expect(result == .text("selected words"))
    #expect(tree.recordedPerformActions().isEmpty)
    #expect(pasteboard.changeCount == 0)
}

@Test func missingAccessibilityTrustReportsPermissionMissing() async {
    let tree = FakeAccessibilityTree(trusted: false)
    let root = AccessibilityElement(1)
    let window = AccessibilityElement(2)
    let field = AccessibilityElement(3)
    addRootWindow(to: tree, root: root, window: window, field: field)
    tree.addNode(field, attributes: [
        "AXRole": .string("AXTextField"),
        "AXValue": .string("Selected"),
        "AXSelectedText": .string("Selected"),
        "AXSelectedTextRange": .range(TextRange(location: 0, length: 8)),
        "AXEnabled": .bool(true)
    ], parent: window)
    let (reader, _, _) = makeSelectionReader(tree: tree)
    let result = await reader.readSelection()
    #expect(result == .permissionMissing)
}
