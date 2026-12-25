import Testing
import Foundation
import CoreGraphics
import AmapoaniDesktop

private let awakeSelectionText = "Awake selection"

private func makeAwakeScenario(
    app: DesktopApplication,
    bundleContents: [String]
) -> (tree: FakeAccessibilityTree, reader: DesktopSelectionReader) {
    let clock = FakeClock()
    let applications = FakeApplications()
    applications.setFrontmost(app)
    applications.setRunning([app])
    applications.setBundleContents(bundleContents, for: app.bundleURL)
    let tree = FakeAccessibilityTree()
    let root = AccessibilityElement(1)
    let window = AccessibilityElement(2)
    let field = AccessibilityElement(3)
    tree.setApplicationElement(root, for: app.processIdentifier)
    tree.addNode(root, attributes: [
        "AXRole": .string("AXApplication"),
        "AXFocusedWindow": .element(window)
    ])
    tree.addNode(window, attributes: [
        "AXRole": .string("AXWindow"),
        "AXPosition": .point(.zero),
        "AXSize": .size(CGSize(width: 800, height: 600))
    ], parent: root)
    tree.addNode(field, attributes: [
        "AXRole": .string("AXTextArea"),
        "AXValue": .string(awakeSelectionText),
        "AXSelectedText": .string(awakeSelectionText),
        "AXSelectedTextRange": .range(TextRange(location: 0, length: awakeSelectionText.utf16.count)),
        "AXEnabled": .bool(true)
    ], parent: window)
    tree.setSetAttributeHandler { name, element, value, _ in
        if element == root,
           name == "AXManualAccessibility" || name == "AXEnhancedUserInterface",
           value == .bool(true) {
            tree.setAttributeValue("AXFocusedUIElement", .element(field), on: root)
            tree.setAttributeValue("AXFocusedWindow", .element(window), on: root)
        }
        return nil
    }
    let pasteboard = FakePasteboard()
    let clipboard = ClipboardOwner(pasteboard: pasteboard, clock: clock)
    let reader = DesktopSelectionReader(
        accessibility: tree,
        applications: applications,
        clipboard: clipboard,
        secureInput: FakeSecureInput(),
        clock: clock
    )
    return (tree, reader)
}

private func makeDirectSelectionScenario(
    app: DesktopApplication,
    bundleContents: [String]
) -> (tree: FakeAccessibilityTree, reader: DesktopSelectionReader) {
    let clock = FakeClock()
    let applications = FakeApplications()
    applications.setFrontmost(app)
    applications.setRunning([app])
    applications.setBundleContents(bundleContents, for: app.bundleURL)
    let tree = FakeAccessibilityTree()
    let root = AccessibilityElement(1)
    let window = AccessibilityElement(2)
    let field = AccessibilityElement(3)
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
        "AXValue": .string("Selected text"),
        "AXSelectedText": .string("Selected text"),
        "AXSelectedTextRange": .range(TextRange(location: 0, length: 13)),
        "AXEnabled": .bool(true)
    ], parent: window)
    let pasteboard = FakePasteboard()
    let clipboard = ClipboardOwner(pasteboard: pasteboard, clock: clock)
    let reader = DesktopSelectionReader(
        accessibility: tree,
        applications: applications,
        clipboard: clipboard,
        secureInput: FakeSecureInput(),
        clock: clock
    )
    return (tree, reader)
}

private func wakeAttributes(in tree: FakeAccessibilityTree) -> [(String, AccessibilityValue)] {
    tree.recordedSetAttributes()
        .filter { $0.name == "AXEnhancedUserInterface" || $0.name == "AXManualAccessibility" }
        .map { ($0.name, $0.value) }
}

@Test func electronIsDetectedFromBundleFrameworks() async {
    let url = URL(fileURLWithPath: "/Applications/Antigravity.app")
    let app = FakeFixtures.application(
        pid: 5_001,
        bundleIdentifier: "com.example.antigravity",
        name: "Antigravity",
        bundleURL: url
    )
    let contents = [
        "Contents/MacOS/Antigravity",
        "Contents/Frameworks/Electron Framework.framework/Versions/A/Electron Framework"
    ]
    let (tree, reader) = makeAwakeScenario(app: app, bundleContents: contents)
    let result = await reader.readSelection()
    #expect(result == .text(awakeSelectionText))
    #expect(wakeAttributes(in: tree).contains { $0.0 == "AXManualAccessibility" && $0.1 == .bool(true) })
}

@Test func cefIsDetectedFromBundleFrameworks() async {
    let url = URL(fileURLWithPath: "/Applications/CEFClient.app")
    let app = FakeFixtures.application(
        pid: 5_002,
        bundleIdentifier: "com.example.cefclient",
        name: "CEF Client",
        bundleURL: url
    )
    let contents = [
        "Contents/MacOS/CEFClient",
        "Contents/Frameworks/Chromium Embedded Framework.framework/Chromium Embedded Framework"
    ]
    let (tree, reader) = makeAwakeScenario(app: app, bundleContents: contents)
    let result = await reader.readSelection()
    #expect(result == .text(awakeSelectionText))
    #expect(wakeAttributes(in: tree).contains { $0.0 == "AXEnhancedUserInterface" && $0.1 == .bool(true) })
}

@Test func chromeIsDetectedAndWoken() async {
    let url = URL(fileURLWithPath: "/Applications/Google Chrome.app")
    let app = FakeFixtures.application(
        pid: 5_003,
        bundleIdentifier: "com.google.Chrome",
        name: "Google Chrome",
        bundleURL: url
    )
    let contents = [
        "Contents/MacOS/Google Chrome",
        "Contents/Frameworks/Google Chrome Framework.framework/Google Chrome Framework"
    ]
    let (tree, reader) = makeAwakeScenario(app: app, bundleContents: contents)
    let result = await reader.readSelection()
    #expect(result == .text(awakeSelectionText))
    #expect(wakeAttributes(in: tree).contains { $0.0 == "AXEnhancedUserInterface" && $0.1 == .bool(true) })
}

@Test func safariSelectionIsReadWithoutWakeAttributes() async {
    let url = URL(fileURLWithPath: "/Applications/Safari.app")
    let app = FakeFixtures.application(
        pid: 5_004,
        bundleIdentifier: "com.apple.Safari",
        name: "Safari",
        bundleURL: url
    )
    let contents = [
        "Contents/MacOS/Safari",
        "Contents/Frameworks/WebKit.framework/WebKit"
    ]
    let (tree, reader) = makeDirectSelectionScenario(app: app, bundleContents: contents)
    let result = await reader.readSelection()
    #expect(result == .text("Selected text"))
    #expect(!wakeAttributes(in: tree).contains { $0.1 == .bool(true) })
    #expect(tree.recordedPerformActions().isEmpty)
}

@Test func nativeAppSelectionIsReadWithoutWakeAttributes() async {
    let url = URL(fileURLWithPath: "/Applications/Notes.app")
    let app = FakeFixtures.application(
        pid: 5_005,
        bundleIdentifier: "com.apple.Notes",
        name: "Notes",
        bundleURL: url
    )
    let contents = [
        "Contents/MacOS/Notes",
        "Contents/Frameworks/NotesShared.framework/NotesShared"
    ]
    let (tree, reader) = makeDirectSelectionScenario(app: app, bundleContents: contents)
    let result = await reader.readSelection()
    #expect(result == .text("Selected text"))
    #expect(!wakeAttributes(in: tree).contains { $0.1 == .bool(true) })
    #expect(tree.recordedPerformActions().isEmpty)
}

@Test func missingBundleSelectionIsReadWithoutWakeAttributes() async {
    let app = FakeFixtures.application(
        pid: 5_006,
        bundleIdentifier: "com.example.missing",
        name: "Missing",
        bundleURL: nil
    )
    let (tree, reader) = makeDirectSelectionScenario(app: app, bundleContents: [])
    let result = await reader.readSelection()
    #expect(result == .text("Selected text"))
    #expect(!wakeAttributes(in: tree).contains { $0.1 == .bool(true) })
    #expect(tree.recordedPerformActions().isEmpty)
    #expect(tree.invalidScopeUseCount() == 0)
}
