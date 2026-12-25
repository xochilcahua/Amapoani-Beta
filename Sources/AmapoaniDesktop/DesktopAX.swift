import Foundation
import AmapoaniCore
import CoreGraphics

final class DesktopSerialQueue: Sendable {
    private let queue: DispatchQueue

    init(label: String) {
        queue = DispatchQueue(label: label, qos: .userInitiated)
    }

    func run<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: body())
            }
        }
    }
}

struct DesktopAccess: Sendable {
    let tree: any AccessibilityTree
    let applications: any Applications
    let secureInput: any SecureInputState
    let clock: any DesktopClock
    let queue: DesktopSerialQueue
    let callTimeout: TimeInterval

    init(
        accessibility: any AccessibilityTree,
        applications: any Applications,
        secureInput: any SecureInputState,
        clock: any DesktopClock,
        queue: DesktopSerialQueue,
        callTimeout: TimeInterval = DesktopTimeouts.accessibilityCall
    ) {
        self.tree = accessibility
        self.applications = applications
        self.secureInput = secureInput
        self.clock = clock
        self.queue = queue
        self.callTimeout = callTimeout
    }

    func withCallTimeout(_ timeout: TimeInterval) -> DesktopAccess {
        DesktopAccess(
            accessibility: tree,
            applications: applications,
            secureInput: secureInput,
            clock: clock,
            queue: queue,
            callTimeout: timeout
        )
    }

    private func readTimeout(for name: String) -> TimeInterval {
        Self.selectedTextAttributes.contains(name)
            ? max(callTimeout, DesktopTimeouts.selectedText)
            : callTimeout
    }

    private static let selectedTextAttributes: Set<String> = [
        "AXSelectedText",
        "AXStringForRange",
        "AXStringForTextMarkerRange"
    ]

    func isTrusted() async -> Bool {
        await queue.run { tree.isTrusted }
    }

    func requestTrust() async {
        await queue.run { tree.requestTrust() }
    }

    func frontmostApplication() async -> DesktopApplication? {
        await queue.run { applications.frontmostApplication() }
    }

    func runningApplications() async -> [DesktopApplication] {
        await queue.run { applications.runningApplications() }
    }

    func bundleContents(at url: URL) async -> [String] {
        await queue.run { applications.bundleContents(at: url) }
    }

    func currentProcessIdentifier() async -> pid_t {
        await queue.run { applications.currentProcessIdentifier }
    }

    func beginScope() async -> AccessibilityScope {
        await queue.run { tree.beginScope() }
    }

    func endScope(_ scope: AccessibilityScope) async {
        await queue.run { tree.endScope(scope) }
    }

    func applicationElement(processIdentifier: pid_t, in scope: AccessibilityScope) async -> AccessibilityElement {
        await queue.run { tree.applicationElement(processIdentifier: processIdentifier, in: scope) }
    }

    func attribute(
        _ name: String,
        of element: AccessibilityElement,
        in scope: AccessibilityScope
    ) async -> AccessibilityReadResult {
        await queue.run {
            tree.setMessagingTimeout(readTimeout(for: name), for: element, in: scope)
            return tree.attribute(name, of: element, in: scope)
        }
    }

    func parameterizedAttribute(
        _ name: String,
        of element: AccessibilityElement,
        parameter: AccessibilityValue,
        in scope: AccessibilityScope
    ) async -> AccessibilityReadResult {
        await queue.run {
            tree.setMessagingTimeout(readTimeout(for: name), for: element, in: scope)
            return tree.parameterizedAttribute(name, of: element, parameter: parameter, in: scope)
        }
    }

    func setAttribute(
        _ name: String,
        of element: AccessibilityElement,
        to value: AccessibilityValue,
        in scope: AccessibilityScope
    ) async -> AccessibilityWriteResult {
        await queue.run {
            tree.setMessagingTimeout(callTimeout, for: element, in: scope)
            return tree.setAttribute(name, of: element, to: value, in: scope)
        }
    }

    func isAttributeSettable(
        _ name: String,
        of element: AccessibilityElement,
        in scope: AccessibilityScope
    ) async -> Bool {
        await queue.run {
            tree.setMessagingTimeout(callTimeout, for: element, in: scope)
            return tree.isAttributeSettable(name, of: element, in: scope)
        }
    }

    func parent(of element: AccessibilityElement, in scope: AccessibilityScope) async -> AccessibilityElement? {
        await queue.run {
            tree.setMessagingTimeout(callTimeout, for: element, in: scope)
            return tree.parent(of: element, in: scope)
        }
    }

    func children(of element: AccessibilityElement, in scope: AccessibilityScope) async -> [AccessibilityElement] {
        await queue.run {
            tree.setMessagingTimeout(callTimeout, for: element, in: scope)
            return tree.children(of: element, in: scope)
        }
    }

    func performAction(
        _ action: String,
        on element: AccessibilityElement,
        in scope: AccessibilityScope
    ) async -> Bool {
        await queue.run {
            tree.setMessagingTimeout(callTimeout, for: element, in: scope)
            return tree.performAction(action, on: element, in: scope)
        }
    }

    func retainHandles(_ elements: [AccessibilityElement]) async -> AccessibilityRetention {
        await queue.run { tree.retainHandles(elements) }
    }

    func stringAttribute(
        _ name: String,
        of element: AccessibilityElement,
        in scope: AccessibilityScope
    ) async -> String? {
        if case .value(.string(let value)) = await attribute(name, of: element, in: scope) {
            return value
        }
        return nil
    }

    func boolAttribute(
        _ name: String,
        of element: AccessibilityElement,
        in scope: AccessibilityScope
    ) async -> Bool? {
        if case .value(.bool(let value)) = await attribute(name, of: element, in: scope) {
            return value
        }
        return nil
    }

    func numberAttribute(
        _ name: String,
        of element: AccessibilityElement,
        in scope: AccessibilityScope
    ) async -> Double? {
        if case .value(.number(let value)) = await attribute(name, of: element, in: scope) {
            return value
        }
        return nil
    }

    func elementAttribute(
        _ name: String,
        of element: AccessibilityElement,
        in scope: AccessibilityScope
    ) async -> AccessibilityElement? {
        if case .value(.element(let value)) = await attribute(name, of: element, in: scope) {
            return value
        }
        return nil
    }

    func elementsAttribute(
        _ name: String,
        of element: AccessibilityElement,
        in scope: AccessibilityScope
    ) async -> [AccessibilityElement]? {
        if case .value(.elements(let value)) = await attribute(name, of: element, in: scope) {
            return value
        }
        return nil
    }

    func rangeAttribute(
        _ name: String,
        of element: AccessibilityElement,
        in scope: AccessibilityScope
    ) async -> AmapoaniCore.TextRange? {
        if case .value(.range(let value)) = await attribute(name, of: element, in: scope) {
            return value
        }
        return nil
    }

    func isProtectedField(_ field: AccessibilityElement, in scope: AccessibilityScope) async -> Bool {
        await stringAttribute("AXSubrole", of: field, in: scope) == "AXSecureTextField"
    }

    func isTextField(_ field: AccessibilityElement, in scope: AccessibilityScope) async -> Bool {
        guard let role = await stringAttribute("AXRole", of: field, in: scope),
              DesktopRoles.textFieldRoles.contains(role) else { return false }
        if await boolAttribute("AXEnabled", of: field, in: scope) == false { return false }
        return true
    }

    func selectedRange(_ field: AccessibilityElement, in scope: AccessibilityScope) async -> AmapoaniCore.TextRange? {
        await rangeAttribute("AXSelectedTextRange", of: field, in: scope)
    }

    func containingWebArea(
        _ field: AccessibilityElement,
        in window: AccessibilityElement,
        scope: AccessibilityScope
    ) async -> AccessibilityElement? {
        var node = field
        var visited = Set<AccessibilityElement>()
        for _ in 0..<DesktopLimits.maximumParentDepth {
            if node == window { return nil }
            if !visited.insert(node).inserted { return nil }
            if await stringAttribute("AXRole", of: node, in: scope) == "AXWebArea" { return node }
            guard let parent = await parent(of: node, in: scope) else { return nil }
            node = parent
        }
        return nil
    }

    func frame(of element: AccessibilityElement, in scope: AccessibilityScope) async -> CGRect? {
        guard let origin = await pointAttribute("AXPosition", of: element, in: scope),
              let size = await sizeAttribute("AXSize", of: element, in: scope) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    func pointAttribute(
        _ name: String,
        of element: AccessibilityElement,
        in scope: AccessibilityScope
    ) async -> CGPoint? {
        if case .value(.point(let value)) = await attribute(name, of: element, in: scope) {
            return value
        }
        return nil
    }

    func sizeAttribute(
        _ name: String,
        of element: AccessibilityElement,
        in scope: AccessibilityScope
    ) async -> CGSize? {
        if case .value(.size(let value)) = await attribute(name, of: element, in: scope) {
            return value
        }
        return nil
    }

    func visibleWebArea(
        in window: AccessibilityElement,
        scope: AccessibilityScope
    ) async -> AccessibilityElement? {
        guard let bounds = await frame(of: window, in: scope) else { return nil }
        let deadline = clock.now + 0.25
        var pending: [AccessibilityElement] = [window]
        var index = 0
        var page: AccessibilityElement?
        var bestArea: CGFloat = 0
        while index < min(pending.count, DesktopLimits.maximumVisibleNodes), clock.now < deadline {
            let node = pending[index]
            index += 1
            if await boolAttribute("AXHidden", of: node, in: scope) == true { continue }
            if await stringAttribute("AXRole", of: node, in: scope) == "AXWebArea" {
                if let visible = await frame(of: node, in: scope)?.intersection(bounds),
                   !visible.isNull, visible.width * visible.height > bestArea {
                    page = node
                    bestArea = visible.width * visible.height
                }
                continue
            }
            let visibleChildren = await elementsAttribute("AXVisibleChildren", of: node, in: scope)
            let children: [AccessibilityElement]
            if let visibleChildren, !visibleChildren.isEmpty {
                children = visibleChildren
            } else {
                children = await elementsAttribute("AXChildren", of: node, in: scope) ?? []
            }
            let remaining = DesktopLimits.maximumVisibleNodes - pending.count
            if remaining > 0 {
                pending.append(contentsOf: children.prefix(remaining))
            }
        }
        return page
    }

    func editMenuItem(
        key: String,
        in root: AccessibilityElement,
        scope: AccessibilityScope
    ) async -> AccessibilityElement? {
        guard let menuBar = await elementAttribute("AXMenuBar", of: root, in: scope) else { return nil }
        let topItems = await children(of: menuBar, in: scope)
        var candidateMenus: [(element: AccessibilityElement, title: String)] = []
        for item in topItems {
            let menus = await children(of: item, in: scope)
            for menu in menus {
                let role = await stringAttribute("AXRole", of: menu, in: scope)
                guard role == "AXMenu" else { continue }
                var title = await stringAttribute("AXTitle", of: item, in: scope)
                if title == nil {
                    title = await stringAttribute("AXTitle", of: menu, in: scope)
                }
                candidateMenus.append((menu, title ?? ""))
            }
        }
        let ordered = candidateMenus.filter { $0.title == "Edit" }
            + candidateMenus.filter { $0.title != "Edit" }
        for menu in ordered {
            let actions = await children(of: menu.element, in: scope)
            for action in actions {
                guard await stringAttribute("AXRole", of: action, in: scope) == "AXMenuItem" else { continue }
                guard let character = await stringAttribute("AXMenuItemCmdChar", of: action, in: scope)?
                    .uppercased(), character == key.uppercased() else { continue }
                let modifiers = await numberAttribute("AXMenuItemCmdModifiers", of: action, in: scope)
                guard modifiers == 0 else { continue }
                guard await boolAttribute("AXEnabled", of: action, in: scope) == true else { continue }
                return action
            }
        }
        return nil
    }
}

enum DesktopRoles {
    static let textFieldRoles: Set<String> = [
        "AXTextArea",
        "AXTextField",
        "AXSearchField",
        "AXComboBox"
    ]
}
