import Foundation
import CoreGraphics

public enum SelectionReading: Equatable, Sendable {
    case text(String)
    case empty
    case permissionMissing
    case protectedField
    case unavailable
}

public protocol SelectionReadingProviding: Sendable {
    func readSelection() async -> SelectionReading
}

private struct ProcessIdentity: Hashable {
    let pid: pid_t
    let launchDate: Date?
}

private enum SelectionProbe {
    case text(String)
    case empty
    case permissionMissing
    case protectedField
    case unavailable
    case unconfirmedPage(String)
}

private enum PageProbe {
    case text(String)
    case empty
    case permissionMissing
    case unavailable
}

private enum WakeKind {
    case electron
    case enhanced
}

public actor DesktopSelectionReader: SelectionReadingProviding {
    public let accessibility: any AccessibilityTree
    public let applications: any Applications
    public let clipboard: ClipboardOwner
    public let secureInput: any SecureInputState
    public let clock: any DesktopClock
    private let access: DesktopAccess
    private let tracker: ExternalApplicationTracker
    private var wokenProcesses: Set<ProcessIdentity> = []
    private var preparedGecko: Set<ProcessIdentity> = []
    private var warmingGecko: Set<ProcessIdentity> = []

    public init(
        accessibility: any AccessibilityTree,
        applications: any Applications,
        clipboard: ClipboardOwner,
        secureInput: any SecureInputState,
        clock: any DesktopClock
    ) {
        self.accessibility = accessibility
        self.applications = applications
        self.clipboard = clipboard
        self.secureInput = secureInput
        self.clock = clock
        let tracker = ExternalApplicationTracker()
        self.tracker = tracker
        self.access = DesktopAccess(
            accessibility: accessibility,
            applications: applications,
            secureInput: secureInput,
            clock: clock,
            queue: DesktopSerialQueue(label: "local.ahampo.selection.\(UUID().uuidString)")
        )
        let selfPID = applications.currentProcessIdentifier
        let initialFrontmost = applications.frontmostApplication()
        if let frontmost = initialFrontmost,
           frontmost.processIdentifier != selfPID,
           !frontmost.isTerminated {
            tracker.update(frontmost)
        }
        applications.observeActivations { [weak self, weak tracker] app in
            guard app.processIdentifier != applications.currentProcessIdentifier else { return }
            tracker?.update(app)
            Task { await self?.handleActivation(app) }
        }
        if let frontmost = initialFrontmost,
           frontmost.processIdentifier != selfPID,
           !frontmost.isTerminated {
            Task { [weak self] in await self?.handleActivation(frontmost) }
        }
    }

    private func handleActivation(_ app: DesktopApplication) async {
        guard Self.geckoBundleIdentifiers.contains(app.bundleIdentifier ?? "") else { return }
        guard app.processIdentifier != applications.currentProcessIdentifier,
              !app.isTerminated else { return }
        let identity = ProcessIdentity(pid: app.processIdentifier, launchDate: app.launchDate)
        if preparedGecko.contains(identity) || warmingGecko.contains(identity) { return }
        let trusted = await access.isTrusted()
        guard trusted else { return }
        if preparedGecko.contains(identity) || warmingGecko.contains(identity) { return }
        let running = await access.runningApplications()
        var valid = Set(running.map { ProcessIdentity(pid: $0.processIdentifier, launchDate: $0.launchDate) })
        valid.insert(identity)
        preparedGecko.formIntersection(valid)
        warmingGecko.formIntersection(valid)
        if preparedGecko.contains(identity) || warmingGecko.contains(identity) { return }
        warmingGecko.insert(identity)
        let scope = await access.beginScope()
        let root = await access.applicationElement(processIdentifier: app.processIdentifier, in: scope)
        let role = await access.attribute("AXRole", of: root, in: scope)
        await access.endScope(scope)
        warmingGecko.remove(identity)
        if case .value(.string(let value)) = role, value == "AXApplication" {
            preparedGecko.insert(identity)
        }
    }

    public func readSelection() async -> SelectionReading {
        guard await access.isTrusted() else { return .permissionMissing }
        if secureInput.isEnabled { return .protectedField }
        let frontmost = await access.frontmostApplication()
        let currentPID = await access.currentProcessIdentifier()
        let app: DesktopApplication
        if let frontmost, frontmost.processIdentifier != currentPID {
            guard !frontmost.isTerminated else { return .unavailable }
            tracker.update(frontmost)
            app = frontmost
        } else if let remembered = tracker.value(),
                  remembered.processIdentifier != currentPID,
                  !remembered.isTerminated {
            app = remembered
        } else {
            return .empty
        }
        if app.processIdentifier == currentPID { return .empty }
        if app.isTerminated { return .unavailable }
        let launch = ProcessIdentity(pid: app.processIdentifier, launchDate: app.launchDate)
        let running = await access.runningApplications()
        var valid = Set(running.map { ProcessIdentity(pid: $0.processIdentifier, launchDate: $0.launchDate) })
        valid.insert(launch)
        wokenProcesses.formIntersection(valid)
        let scope = await access.beginScope()
        let result = await readWithinScope(app: app, launch: launch, scope: scope)
        await access.endScope(scope)
        return result
    }

    private func readWithinScope(
        app: DesktopApplication,
        launch: ProcessIdentity,
        scope: AccessibilityScope
    ) async -> SelectionReading {
        let root = await access.applicationElement(processIdentifier: app.processIdentifier, in: scope)
        let checkPageMarkers = Self.geckoBundleIdentifiers.contains(app.bundleIdentifier ?? "")
        let first = await probe(in: app, root: root, scope: scope, checkPageMarkers: checkPageMarkers)
        switch first {
        case .unconfirmedPage(let expected):
            return await copySelection(expected: expected, app: app, root: root, scope: scope)
        case .text(let text):
            return .text(text)
        case .empty:
            return .empty
        case .permissionMissing:
            return .permissionMissing
        case .protectedField:
            return .protectedField
        case .unavailable:
            break
        }
        if let kind = await wakeKind(for: app) {
            if wokenProcesses.contains(launch) {
                await clock.sleep(for: 0.07)
                let next = await probe(in: app, root: root, scope: scope, checkPageMarkers: checkPageMarkers)
                return await finish(next, app: app, root: root, scope: scope)
            }
            wokenProcesses.insert(launch)
            await wake(kind, root: root, scope: scope)
            let deadline = clock.now + DesktopTimeouts.retryTotal
            while true {
                if Task.isCancelled || app.isTerminated { return .unavailable }
                await clock.sleep(for: 0.18)
                let next = await probe(in: app, root: root, scope: scope, checkPageMarkers: checkPageMarkers)
                if case .unavailable = next {
                    if clock.now >= deadline {
                        return await finish(next, app: app, root: root, scope: scope)
                    }
                    continue
                }
                return await finish(next, app: app, root: root, scope: scope)
            }
        }
        if Task.isCancelled { return .unavailable }
        await clock.sleep(for: 0.07)
        let next = await probe(in: app, root: root, scope: scope, checkPageMarkers: checkPageMarkers)
        return await finish(next, app: app, root: root, scope: scope)
    }

    private func finish(
        _ probe: SelectionProbe,
        app: DesktopApplication,
        root: AccessibilityElement,
        scope: AccessibilityScope
    ) async -> SelectionReading {
        switch probe {
        case .text(let text):
            return .text(text)
        case .empty:
            return .empty
        case .permissionMissing:
            return .permissionMissing
        case .protectedField:
            return .protectedField
        case .unavailable:
            if Task.isCancelled { return .unavailable }
            return await copySelection(expected: nil, app: app, root: root, scope: scope)
        case .unconfirmedPage(let expected):
            return await copySelection(expected: expected, app: app, root: root, scope: scope)
        }
    }

    private func wakeKind(for app: DesktopApplication) async -> WakeKind? {
        if let bundleID = app.bundleIdentifier,
           Self.knownChromiumBundleIdentifiers.contains(bundleID) {
            return .enhanced
        }
        guard let url = app.bundleURL else { return nil }
        let contents = await access.bundleContents(at: url)
        if contents.contains(where: { $0.localizedCaseInsensitiveContains("Electron Framework.framework") }) {
            return .electron
        }
        if contents.contains(where: {
            $0.localizedCaseInsensitiveContains("Chromium Embedded Framework.framework")
                || $0.localizedCaseInsensitiveContains("Chromium Framework.framework")
                || $0.localizedCaseInsensitiveContains("Google Chrome Framework.framework")
        }) {
            return .enhanced
        }
        return nil
    }

    private func wake(
        _ kind: WakeKind,
        root: AccessibilityElement,
        scope: AccessibilityScope
    ) async {
        let primary = kind == .electron ? "AXManualAccessibility" : "AXEnhancedUserInterface"
        let secondary = kind == .electron ? "AXEnhancedUserInterface" : "AXManualAccessibility"
        let first = await access.setAttribute(primary, of: root, to: .bool(true), in: scope)
        if first == .success { return }
        _ = await access.setAttribute(secondary, of: root, to: .bool(true), in: scope)
    }

    private func probe(
        in app: DesktopApplication,
        root: AccessibilityElement,
        scope: AccessibilityScope,
        checkPageMarkers: Bool
    ) async -> SelectionProbe {
        let fieldResult = await access.attribute("AXFocusedUIElement", of: root, in: scope)
        if case .permissionDenied = fieldResult { return .permissionMissing }
        let windowResult = await access.attribute("AXFocusedWindow", of: root, in: scope)
        if case .permissionDenied = windowResult { return .permissionMissing }
        let window: AccessibilityElement?
        if case .value(.element(let value)) = windowResult {
            window = value
        } else {
            window = nil
        }
        if case .value(.element(let field)) = fieldResult {
            if await access.isProtectedField(field, in: scope) {
                return .protectedField
            }
            let role = await access.stringAttribute("AXRole", of: field, in: scope) ?? ""
            let isTextField = DesktopRoles.textFieldRoles.contains(role)
            let selectedResult = await access.attribute("AXSelectedText", of: field, in: scope)
            if case .permissionDenied = selectedResult { return .permissionMissing }
            if case .value(.string(let selected)) = selectedResult, !selected.isEmpty {
                return checkPageMarkers && !isTextField ? .unconfirmedPage(selected) : .text(selected)
            }
            var hasOnlyCaret = false
            if isTextField {
                let rangeResult = await access.attribute("AXSelectedTextRange", of: field, in: scope)
                if case .permissionDenied = rangeResult { return .permissionMissing }
                if case .value(.range(let range)) = rangeResult, range.location >= 0, range.length == 0 {
                    hasOnlyCaret = true
                }
                if case .value(.range(let range)) = rangeResult,
                   range.location >= 0, range.length >= 0,
                   range.length > 0 {
                    let parameterized = await access.parameterizedAttribute(
                        "AXStringForRange",
                        of: field,
                        parameter: .range(range),
                        in: scope
                    )
                    if case .permissionDenied = parameterized { return .permissionMissing }
                    if case .value(.string(let text)) = parameterized, !text.isEmpty {
                        return .text(text)
                    }
                    let fallback = await webSelection(in: field, scope: scope)
                    switch fallback {
                    case .text(let text):
                        return .text(text)
                    case .permissionMissing:
                        return .permissionMissing
                    case .empty, .unavailable:
                        return .unavailable
                    }
                }
            }
            if let window {
                var web = await access.containingWebArea(field, in: window, scope: scope)
                if web == nil {
                    web = await access.visibleWebArea(in: window, scope: scope)
                }
                if let web {
                    let page = await webSelection(in: web, scope: scope)
                    return mapPage(page, checkPageMarkers: checkPageMarkers)
                }
            }
            if isTextField {
                let fallback = await webSelection(in: field, scope: scope)
                switch fallback {
                case .text(let text):
                    return .text(text)
                case .permissionMissing:
                    return .permissionMissing
                case .empty:
                    return .empty
                case .unavailable:
                    return hasOnlyCaret ? .empty : .unavailable
                }
            }
            return .unavailable
        }
        guard let window else { return .unavailable }
        guard let web = await access.visibleWebArea(in: window, scope: scope) else {
            return .unavailable
        }
        let page = await webSelection(in: web, scope: scope)
        return mapPage(page, checkPageMarkers: checkPageMarkers)
    }

    private func mapPage(_ page: PageProbe, checkPageMarkers: Bool) -> SelectionProbe {
        switch page {
        case .text(let text):
            return checkPageMarkers ? .unconfirmedPage(text) : .text(text)
        case .empty:
            return .empty
        case .permissionMissing:
            return .permissionMissing
        case .unavailable:
            return .unavailable
        }
    }

    private func webSelection(
        in node: AccessibilityElement,
        scope: AccessibilityScope
    ) async -> PageProbe {
        let markerResult = await access.attribute("AXSelectedTextMarkerRange", of: node, in: scope)
        if case .permissionDenied = markerResult { return .permissionMissing }
        if case .value(let marker) = markerResult {
            let markerText = await access.parameterizedAttribute(
                "AXStringForTextMarkerRange",
                of: node,
                parameter: marker,
                in: scope
            )
            if case .permissionDenied = markerText { return .permissionMissing }
            if case .value(.string(let text)) = markerText {
                return text.isEmpty ? .empty : .text(text)
            }
        }
        let textResult = await access.attribute("AXSelectedText", of: node, in: scope)
        if case .permissionDenied = textResult { return .permissionMissing }
        if case .value(.string(let text)) = textResult {
            return text.isEmpty ? .empty : .text(text)
        }
        if case .noValue = markerResult { return .empty }
        if case .noValue = textResult { return .empty }
        return .unavailable
    }

    private func copySelection(
        expected: String?,
        app: DesktopApplication,
        root: AccessibilityElement,
        scope: AccessibilityScope
    ) async -> SelectionReading {
        if secureInput.isEnabled { return .protectedField }
        if clipboard.pasteboard.isAccessRestricted { return .unavailable }
        guard let window = await access.elementAttribute("AXFocusedWindow", of: root, in: scope),
              let field = await access.elementAttribute("AXFocusedUIElement", of: root, in: scope) else {
            return .unavailable
        }
        if await access.isProtectedField(field, in: scope) { return .protectedField }
        let selectedRange = await access.selectedRange(field, in: scope)
        if expected != nil {
            guard await access.containingWebArea(field, in: window, scope: scope) != nil else {
                return .unavailable
            }
        } else {
            guard let selectedRange, selectedRange.location >= 0, selectedRange.length > 0 else {
                return .unavailable
            }
        }
        guard let copyItem = await access.editMenuItem(key: "C", in: root, scope: scope) else {
            return .unavailable
        }
        let access = self.access
        let clipboard = self.clipboard
        let tracker = self.tracker
        let whileFocused: @Sendable () async -> Bool = {
            guard let frontmost = await access.frontmostApplication() else { return false }
            let currentPID = await access.currentProcessIdentifier()
            if frontmost.processIdentifier == app.processIdentifier {
                guard frontmost.launchDate == app.launchDate,
                      !frontmost.isTerminated else { return false }
            } else if frontmost.processIdentifier == currentPID {
                guard tracker.matches(
                    processIdentifier: app.processIdentifier,
                    launchDate: app.launchDate
                ) else { return false }
            } else {
                return false
            }
            guard let liveWindow = await access.elementAttribute("AXFocusedWindow", of: root, in: scope),
                  liveWindow == window else { return false }
            guard let current = await access.elementAttribute("AXFocusedUIElement", of: root, in: scope),
                  current == field else { return false }
            guard expected == nil else { return true }
            return await access.selectedRange(current, in: scope) == selectedRange
        }
        let copyAction: @Sendable () async -> Bool = {
            await access.performAction("AXPress", on: copyItem, in: scope)
        }
        let captured = await clipboard.enqueueCapture(
            expected: expected,
            whileFocused: whileFocused,
            copy: copyAction
        )
        switch captured {
        case .text(let text):
            return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .unavailable : .text(text)
        case .protected, .snapshotFailed, .failed:
            return .unavailable
        }
    }

    private static let knownChromiumBundleIdentifiers: Set<String> = [
        "net.imput.helium",
        "org.chromium.Chromium",
        "com.google.Chrome",
        "com.google.Chrome.beta",
        "com.google.Chrome.canary",
        "com.google.Chrome.dev",
        "com.brave.Browser",
        "com.microsoft.edgemac",
        "company.thebrowser.Browser",
        "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera"
    ]

    private static let geckoBundleIdentifiers: Set<String> = [
        "app.zen-browser.zen",
        "org.mozilla.firefox",
        "org.mozilla.firefoxdeveloperedition",
        "org.mozilla.nightly"
    ]
}
