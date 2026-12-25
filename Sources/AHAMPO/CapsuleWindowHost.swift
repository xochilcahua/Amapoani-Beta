import AppKit
import AmapoaniCore
import AmapoaniFeatures
import AmapoaniUI

@MainActor
final class CapsuleWindowHost: NSObject, NSWindowDelegate, CapsulePresenting {
    let panel: CapsulePanel
    let capsuleView: CapsuleView
    let placement: CapsulePlacementController
    private let defaults: UserDefaults
    private let headless: Bool
    var headlessHasKeyboard = false
    private var lastRenderedState: CapsuleViewState?
    private var appliedFrame: NSRect?
    private var dragTimer: Timer?
    private var appearanceObservation: NSKeyValueObservation?
    private var eventMonitor: Any?
    private var outsideClickMonitor: Any?
    private var moveCount: UInt64 = 0
    private var lastFrontmostProcess: pid_t?
    private var focusCheckTask: Task<Void, Never>?
    private var lastEffectiveDark: Bool?
    private(set) var focusLossCount: UInt64 = 0
    var onAction: ((CapsuleAction) -> Void)?
    var onAppearanceChanged: (() -> Void)?
    var onBrandIconRefreshed: (() -> Void)?
    var onDidBecomeKey: (() -> Void)?
    var onToggleKey: ((CapsuleToggleKey) -> Void)? {
        get { panel.onToggleKey }
        set { panel.onToggleKey = newValue }
    }
    var onDidResignKey: (() -> Void)?
    var onModelMessageActivated: (() -> Bool)?

    init(
        defaults: UserDefaults,
        focusPolicy: AmapoaniFeatures.CapsuleFocusPolicy = .afterShortcut,
        headless: Bool = false
    ) {
        self.defaults = defaults
        self.headless = headless
        let view = CapsuleView()
        view.shortcuts = CapsuleShortcuts(defaults: defaults)
        self.capsuleView = view
        self.panel = CapsulePanel(capsuleView: view)
        self.panel.allowsNonEditingKeyFocus = (focusPolicy == .afterShortcut)
        let prefs = Preferences(defaults: defaults)
        self.placement = CapsulePlacementController(
            position: prefs.capsulePosition,
            preferredExpansion: prefs.capsuleExpansion
        )
        super.init()
        applyScale(prefs)
        if let saved = prefs.capsuleOrigin {
            placement.setAnchor(CGPoint(x: saved.x, y: saved.y))
        }
        panel.delegate = self
        panel.onAction = { [weak self] action in
            self?.onAction?(action)
        }
        capsuleView.onSizeChange = { [weak self] _ in
            self?.applyPlacement()
        }
        lastEffectiveDark = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        appearanceObservation = view.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, change in
            let isDark = change.newValue?.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            Task { @MainActor [weak self] in
                guard let self, self.lastEffectiveDark != isDark else { return }
                self.lastEffectiveDark = isDark
                self.onAppearanceChanged?()
            }
        }
    }

    var isKeyWindow: Bool {
        headless ? headlessHasKeyboard : panel.isKeyWindow
    }

    var userMoveCount: UInt64 {
        noteFrontmostApplication()
        return moveCount
    }

    private func noteFrontmostApplication() {
        guard !headless,
              let frontmost = NSWorkspace.shared.frontmostApplication,
              frontmost.activationPolicy == .regular,
              frontmost.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              frontmost.processIdentifier != lastFrontmostProcess else { return }
        if lastFrontmostProcess != nil {
            moveCount &+= 1
        }
        lastFrontmostProcess = frontmost.processIdentifier
    }

    var isPanelVisible: Bool? {
        headless ? nil : panel.isVisible
    }

    func render(_ state: CapsuleViewState) {
        lastRenderedState = state
        panel.update(state)
        applyPlacement()
    }

    func updateMenu(_ menu: ShellMenuState) {
        capsuleView.menuModel = CapsuleMenuModel(
            voices: menu.voices,
            selectedVoice: menu.selectedVoice,
            speedPercent: menu.speedPercent,
            language: menu.language,
            textMode: menu.textMode,
            settingsEnabled: menu.settingsEnabled
        )
    }

    func show(place: Bool) {
        if place {
            let prefs = Preferences(defaults: defaults)
            apply(prefs)
            if let saved = prefs.capsuleOrigin {
                placement.setAnchor(CGPoint(x: saved.x, y: saved.y))
            } else {
                placement.resetAnchor()
            }
            applyPlacement()
        }
        guard !headless else { return }
        installEventMonitorIfNeeded()
        panel.orderFrontRegardless()
    }

    func hide() {
        dragTimer?.invalidate()
        dragTimer = nil
        removeEventMonitor()
        cancelFocusCheck()
        guard !headless else { return }
        panel.orderOut(nil)
    }

    private func installEventMonitorIfNeeded() {
        guard eventMonitor == nil else { return }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            self?.moveCount &+= 1
        }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
            guard let self, self.panel.isVisible else { return event }
            if event.type == .keyDown {
                if self.panel.isKeyWindow, self.panel.handleCommandKey(event) {
                    return nil
                }
                if self.panel.isKeyWindow, (event.keyCode == 36 || event.keyCode == 76) {
                    if self.onModelMessageActivated?() == true {
                        return nil
                    }
                }
            } else if event.type == .leftMouseDown, event.window === self.panel {
                let hit = self.capsuleView.superview.flatMap { container in
                    self.capsuleView.hitTest(container.convert(event.locationInWindow, from: nil))
                }
                if !(hit is NSControl), self.onModelMessageActivated?() == true {
                    return nil
                }
            } else if event.type == .leftMouseDown {
                self.moveCount &+= 1
            }
            return event
        }
    }

    private func removeEventMonitor() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
    }

    func setGlobalCommands(_ commands: Set<CapsuleCommand>) {
        panel.globalCommands = commands
    }

    func setGlobalEscape(_ isBound: Bool) {
        panel.globalEscape = isBound
    }

    func commitComposition() {
        panel.commitComposition()
    }

    func releaseKeyboard() {
        cancelFocusCheck()
        guard !headless else { return }
        panel.releaseKeyboard()
    }

    func focusPanel() {
        guard !headless else { return }
        panel.focusPanel()
        checkFocus()
    }

    private func checkFocus() {
        cancelFocusCheck()
        let moves = userMoveCount
        focusCheckTask = Task { @MainActor [weak self] in
            for delay in [30, 80, 150] {
                try? await Task.sleep(for: .milliseconds(delay))
                guard let self, !Task.isCancelled, self.panel.isVisible else { return }
                guard self.userMoveCount == moves else { return }
                if !self.panel.isKeyWindow {
                    AppLog.capsule.notice("keyboard not held, asking again")
                    self.panel.focusPanel()
                }
            }
            guard let self, !Task.isCancelled else { return }
            AppLog.capsule.notice("keyboard held \(self.panel.isKeyWindow, privacy: .public)")
        }
    }

    private func cancelFocusCheck() {
        focusCheckTask?.cancel()
        focusCheckTask = nil
    }

    func focusEditorIfEditable() {
        guard !headless else { return }
        panel.focusEditorIfEditable()
    }

    func applyAppearance(_ appearance: AppearancePreference) {
        switch appearance {
        case .system:
            panel.appearance = nil
            capsuleView.appearanceOverride = nil
        case .light:
            panel.appearance = NSAppearance(named: .aqua)
            capsuleView.appearanceOverride = CapsuleAppearance.system(isDark: false)
        case .dark:
            panel.appearance = NSAppearance(named: .darkAqua)
            capsuleView.appearanceOverride = CapsuleAppearance.system(isDark: true)
        }
    }

    func refreshBrandIcon() {
        defer { onBrandIconRefreshed?() }
        if headless {
            _ = BrandIcon.image(appearance: capsuleView.effectiveAppearance, defaults: defaults)
            return
        }
        BrandIcon.apply(appearance: capsuleView.effectiveAppearance, defaults: defaults)
    }

    func resetPosition() {
        let prefs = Preferences(defaults: defaults)
        apply(prefs)
        placement.resetAnchor()
        applyPlacement()
    }

    func refreshPlacementPreferences() {
        let prefs = Preferences(defaults: defaults)
        apply(prefs)
        applyPlacement()
    }

    private func apply(_ prefs: Preferences) {
        placement.position = prefs.capsulePosition
        placement.preferredExpansion = prefs.capsuleExpansion
        applyScale(prefs)
    }

    private func applyScale(_ prefs: Preferences) {
        let requested = CapsuleScale.requested(percent: prefs.capsuleSizePercent)
        let scale = CapsuleScale.fitting(requested, screens: placement.screensProvider())
        guard placement.scale != scale else { return }
        placement.scale = scale
        if prefs.capsuleOrigin == nil {
            placement.resetAnchor()
        }
        appliedFrame = nil
        panel.setDisplayScale(scale)
    }

    func handleScreensChanged() {
        applyScale(Preferences(defaults: defaults))
        applyPlacement()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard notification.object as? NSWindow === panel else { return }
        AppLog.capsule.notice("panel became key")
        onDidBecomeKey?()
    }

    func windowDidResignKey(_ notification: Notification) {
        guard notification.object as? NSWindow === panel else { return }
        AppLog.capsule.notice("panel resigned key")
        focusLossCount &+= 1
        onDidResignKey?()
    }

    func windowDidMove(_ notification: Notification) {
        guard notification.object as? NSWindow === panel,
              panel.isVisible,
              let appliedFrame,
              abs(panel.capsuleFrame.minX - appliedFrame.minX) > 1
                || abs(panel.capsuleFrame.minY - appliedFrame.minY) > 1 else {
            return
        }
        let frame = panel.capsuleFrame
        self.appliedFrame = frame
        let anchorY: CGFloat
        if placement.lastLayout?.expansion == .downward {
            anchorY = frame.maxY - placement.compactHeight
        } else {
            anchorY = frame.minY
        }
        var prefs = Preferences(defaults: defaults)
        prefs.capsuleOrigin = CapsuleOrigin(x: Double(frame.minX), y: Double(anchorY))
        placement.setAnchor(CGPoint(x: frame.minX, y: anchorY))
        scheduleDragSettlement()
    }

    private func scheduleDragSettlement() {
        dragTimer?.invalidate()
        dragTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.dragTimer = nil
                guard self.panel.isVisible else { return }
                if NSEvent.pressedMouseButtons & 1 == 0 {
                    self.applyPlacement()
                } else {
                    self.scheduleDragSettlement()
                }
            }
        }
    }

    private func applyPlacement() {
        let size = capsuleView.displaySize
        guard size.width > 0, size.height > 0 else { return }
        let anchorWidth = lastRenderedState.map {
            CapsuleLayout.width(for: $0) * placement.scale
        }
        guard let result = placement.place(size: size, anchorWidth: anchorWidth) else { return }
        capsuleView.expansion = result.expansion
        let origin = result.visibleFrame.origin
        let target = NSRect(
            origin: NSPoint(x: origin.x.rounded(.down), y: origin.y.rounded(.down)),
            size: result.visibleFrame.size)
        appliedFrame = target
        if panel.capsuleFrame != target {
            panel.setCapsuleFrame(target, display: !headless)
        }
    }
}
