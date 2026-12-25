import Testing
import Foundation
import CoreGraphics
import AmapoaniDesktop

private func makeRetryReader() -> (FakeAccessibilityTree, FakeApplications, FakeClock, DesktopSelectionReader) {
    let bundleURL = URL(fileURLWithPath: "/Applications/Google Chrome.app")
    let launch = Date(timeIntervalSince1970: 1_000)
    let app = FakeFixtures.application(
        pid: 6_001,
        bundleIdentifier: "com.google.Chrome",
        name: "Google Chrome",
        bundleURL: bundleURL,
        launchDate: launch
    )
    let applications = FakeApplications()
    applications.setFrontmost(app)
    applications.setRunning([app])
    applications.setBundleContents([
        "Contents/MacOS/Google Chrome",
        "Contents/Frameworks/Google Chrome Framework.framework/Google Chrome Framework"
    ], for: bundleURL)
    let tree = FakeAccessibilityTree()
    let root = AccessibilityElement(1)
    tree.setApplicationElement(root, for: app.processIdentifier)
    tree.addNode(root, attributes: ["AXRole": .string("AXApplication")])
    let clock = FakeClock()
    let clipboard = ClipboardOwner(pasteboard: FakePasteboard(), clock: clock)
    let reader = DesktopSelectionReader(
        accessibility: tree,
        applications: applications,
        clipboard: clipboard,
        secureInput: FakeSecureInput(),
        clock: clock
    )
    return (tree, applications, clock, reader)
}

@Test func wakeUpRetryRunsOncePerProcessAndAgainAfterPIDReuse() async {
    let (tree, applications, clock, reader) = makeRetryReader()
    let bundleURL = URL(fileURLWithPath: "/Applications/Google Chrome.app")
    let firstLaunch = Date(timeIntervalSince1970: 1_000)

    let firstStart = clock.now
    let first = await reader.readSelection()
    let firstElapsed = clock.now - firstStart
    #expect(first == .unavailable)
    #expect(firstElapsed >= DesktopTimeouts.retryTotal - 0.25)
    #expect(firstElapsed <= DesktopTimeouts.retryTotal + 0.25)

    let secondStart = clock.now
    let second = await reader.readSelection()
    let secondElapsed = clock.now - secondStart
    #expect(second == .unavailable)
    #expect(secondElapsed <= DesktopTimeouts.fastFailure)

    let secondLaunch = Date(timeIntervalSince1970: 2_000)
    let relaunched = FakeFixtures.application(
        pid: 6_001,
        bundleIdentifier: "com.google.Chrome",
        name: "Google Chrome",
        bundleURL: bundleURL,
        launchDate: secondLaunch
    )
    applications.setFrontmost(relaunched)
    applications.setRunning([relaunched])
    let newRoot = AccessibilityElement(2)
    tree.setApplicationElement(newRoot, for: relaunched.processIdentifier)
    tree.addNode(newRoot, attributes: ["AXRole": .string("AXApplication")])

    let thirdStart = clock.now
    let third = await reader.readSelection()
    let thirdElapsed = clock.now - thirdStart
    #expect(third == .unavailable)
    #expect(thirdElapsed >= DesktopTimeouts.retryTotal - 0.25)
    #expect(thirdElapsed <= DesktopTimeouts.retryTotal + 0.25)
    #expect(firstLaunch != secondLaunch)
}
