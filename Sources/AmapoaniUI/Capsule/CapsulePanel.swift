import AppKit
import AmapoaniCore
import Foundation

@MainActor
public final class CapsuleChromeView: NSView {
    public let capsuleView: CapsuleView

    public init(capsuleView: CapsuleView) {
        self.capsuleView = capsuleView
        super.init(frame: NSRect(origin: .zero, size: CGSize(width: capsuleView.displaySize.width + 2 * CapsulePanel.shadowInset, height: capsuleView.displaySize.height + 2 * CapsulePanel.shadowInset)))
        addSubview(capsuleView)
    }

    public required init?(coder: NSCoder) {
        nil
    }

    public override var isFlipped: Bool {
        true
    }

    public override var isOpaque: Bool {
        false
    }

    public func fit() {
        let inset = CapsulePanel.shadowInset
        let viewSize = capsuleView.displaySize
        let target = CGSize(width: viewSize.width + 2 * inset, height: viewSize.height + 2 * inset)
        if abs(bounds.width - target.width) > 0.01 || abs(bounds.height - target.height) > 0.01 {
            setFrameSize(target)
        }
        capsuleView.frame = NSRect(x: inset, y: inset, width: viewSize.width, height: viewSize.height)
        needsLayout = true
    }

    public override func layout() {
        super.layout()
        let inset = CapsulePanel.shadowInset
        let size = capsuleView.displaySize
        capsuleView.frame = NSRect(x: inset, y: inset, width: size.width, height: size.height)
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current else { return }
        let palette = capsuleView.palette
        let inset = CapsulePanel.shadowInset
        let cardRect = NSRect(x: inset, y: inset, width: bounds.width - 2 * inset, height: bounds.height - 2 * inset)
        guard cardRect.width > 0, cardRect.height > 0 else { return }
        for layer in palette.shadows {
            context.saveGraphicsState()
            context.cgContext.setShadow(
                offset: CGSize(width: 0, height: layer.offsetY),
                blur: layer.blurRadius,
                color: layer.color.nsColor.cgColor
            )
            let spreadRect = cardRect.insetBy(dx: -layer.spread, dy: -layer.spread)
            palette.background.nsColor.setFill()
            let radius = CapsuleMetrics.cornerRadius * capsuleView.displayScale
            NSBezierPath(roundedRect: spreadRect, xRadius: radius, yRadius: radius).fill()
            context.restoreGraphicsState()
        }
    }
}

@MainActor
public final class CapsulePanel: NSPanel {
    public static let shadowInset: CGFloat = CapsuleMetrics.shadowInset
    public let capsuleView: CapsuleView
    public private(set) var allowsKeyFocus: Bool = false
    private var stateAllowsKeyFocus: Bool = false
    private var currentState: CapsuleViewState?
    public var allowsNonEditingKeyFocus: Bool = false {
        didSet {
            updateKeyFocusAllowance()
        }
    }
    private let chromeView: CapsuleChromeView
    private var previousApplication: NSRunningApplication?
    var commandHeldSinceFocus = false
    public var globalCommands: Set<CapsuleCommand> = []
    public var globalEscape = false
    public var onToggleKey: ((CapsuleToggleKey) -> Void)?
    private var actionForwarder: ((CapsuleAction) -> Void)?

    public var onAction: ((CapsuleAction) -> Void)? {
        get { actionForwarder }
        set {
            actionForwarder = newValue
            capsuleView.onAction = newValue
        }
    }

    public init(capsuleView: CapsuleView = CapsuleView()) {
        self.capsuleView = capsuleView
        chromeView = CapsuleChromeView(capsuleView: capsuleView)
        let viewSize = capsuleView.displaySize
        let contentSize = CGSize(width: viewSize.width + 2 * Self.shadowInset, height: viewSize.height + 2 * Self.shadowInset)
        super.init(
            contentRect: NSRect(origin: .zero, size: contentSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        contentView = chromeView
        chromeView.frame = NSRect(origin: .zero, size: contentSize)
        chromeView.fit()
    }

    public required init?(coder: NSCoder) {
        nil
    }

    public override var canBecomeKey: Bool {
        allowsKeyFocus
    }

    public override var canBecomeMain: Bool {
        false
    }

    public var capsuleFrame: NSRect {
        frame.insetBy(dx: Self.shadowInset, dy: Self.shadowInset)
    }

    public func setCapsuleFrame(_ rect: NSRect, display: Bool) {
        setFrame(rect.insetBy(dx: -Self.shadowInset, dy: -Self.shadowInset), display: display)
        chromeView.needsLayout = true
    }

    public func update(_ state: CapsuleViewState) {
        currentState = state
        capsuleView.update(state)
        fitToCapsule()
        setAllowsKeyFocus(CapsuleFocusPolicy.allowsPanelKeyFocus(state))
    }

    public func setDisplayScale(_ scale: CGFloat) {
        guard capsuleView.displayScale != scale else { return }
        capsuleView.displayScale = scale
        fitToCapsule()
        chromeView.needsDisplay = true
    }

    private func fitToCapsule() {
        let size = capsuleView.displaySize
        let contentSize = CGSize(width: size.width + 2 * Self.shadowInset, height: size.height + 2 * Self.shadowInset)
        if abs(frame.width - contentSize.width) > 0.01 || abs(frame.height - contentSize.height) > 0.01 {
            let newFrame = NSRect(origin: frame.origin, size: contentSize)
            setFrame(newFrame, display: false)
        }
        chromeView.fit()
        chromeView.layoutSubtreeIfNeeded()
    }

    func setAllowsKeyFocus(_ allows: Bool) {
        stateAllowsKeyFocus = allows
        updateKeyFocusAllowance()
    }

    private func updateKeyFocusAllowance() {
        let allowed = stateAllowsKeyFocus || allowsNonEditingKeyFocus
        allowsKeyFocus = allowed
        if !allowed, isKeyWindow {
            makeFirstResponder(nil)
            resignKeyWindowSafely()
        }
    }

    public func beginInlineEditing() {
        guard stateAllowsKeyFocus else { return }
        rememberPreviousApplication()
        NSApp.activate()
        makeKey()
        makeFirstResponder(capsuleView.editor)
    }

    public func focusPanel() {
        guard allowsKeyFocus else { return }
        rememberPreviousApplication()
        commandHeldSinceFocus = NSEvent.modifierFlags.contains(.command)
        makeKey()
        makeFirstResponder(stateAllowsKeyFocus ? capsuleView.editor : capsuleView)
    }

    private func rememberPreviousApplication() {
        guard !NSApp.isActive,
              let frontmost = NSWorkspace.shared.frontmostApplication,
              frontmost.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            return
        }
        previousApplication = frontmost
    }

    public func releaseKeyboard() {
        if firstResponder !== nil {
            makeFirstResponder(nil)
        }
        if isKeyWindow {
            resignKeyWindowSafely()
        }
        if NSApp.isActive, let previous = previousApplication {
            previousApplication = nil
            if !previous.isTerminated {
                previous.activate()
            }
        } else {
            previousApplication = nil
        }
    }

    public func endInlineEditing() {
        makeFirstResponder(nil)
        if isKeyWindow {
            resignKeyWindowSafely()
        }
    }

    private func resignKeyWindowSafely() {
        guard isKeyWindow else { return }
        let wasVisible = isVisible
        let savedAllowsKeyFocus = allowsKeyFocus
        allowsKeyFocus = false
        defer { allowsKeyFocus = savedAllowsKeyFocus }
        if wasVisible {
            NSAnimationContext.beginGrouping()
            NSAnimationContext.current.duration = 0
            let savedAnimationBehavior = animationBehavior
            animationBehavior = .none
            orderOut(nil)
            orderFrontRegardless()
            animationBehavior = savedAnimationBehavior
            NSAnimationContext.endGrouping()
        } else {
            orderOut(nil)
        }
    }

    public func focusEditorIfEditable() {
        capsuleView.focusEditorIfEditable()
    }

    public func handleCommandKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown,
              let state = currentState,
              let input = keyInput(for: event) else {
            return false
        }
        if event.modifierFlags.contains(.command), !input.modifiers.contains(.command) {
            if routeToggleKey(input) { return true }
            return capsuleView.handleKey(input) != nil
        }
        guard case .intercept = CapsuleCommandKeyInterception.decide(
            key: input.key,
            keyCode: input.keyCode,
            modifiers: input.modifiers,
            state: state,
            shortcuts: capsuleView.shortcuts
        ) else {
            return false
        }
        _ = capsuleView.handleKey(input)
        return true
    }

    public override func sendEvent(_ event: NSEvent) {
        if event.type == .flagsChanged, !event.modifierFlags.contains(.command) {
            commandHeldSinceFocus = false
        }
        if event.type == .keyDown {
            if isGlobalCommand(event) { return }
            if let input = keyInput(for: event) {
                if routeToggleKey(input) { return }
                if shouldRouteKey(event, input: input) {
                    if capsuleView.handleKey(input) != nil {
                        return
                    }
                }
            }
        }
        super.sendEvent(event)
    }

    private func routeToggleKey(_ input: CapsuleKeyInput) -> Bool {
        guard let key = CapsuleKeyRouter.toggleKey(for: input, shortcuts: capsuleView.shortcuts) else {
            return false
        }
        if input.isComposing {
            if key == .escape { return false }
            if input.isRepeat { return true }
            commitComposition()
        }
        if input.isRepeat { return true }
        if let onToggleKey {
            onToggleKey(key)
        } else {
            _ = capsuleView.handleKey(CapsuleKeyInput(
                key: input.key,
                keyCode: input.keyCode,
                modifiers: input.modifiers
            ))
        }
        return true
    }

    public func commitComposition() {
        let editor = capsuleView.editor
        guard editor.hasMarkedText() else { return }
        editor.unmarkText()
        editor.inputContext?.discardMarkedText()
    }

    private func isGlobalCommand(_ event: NSEvent) -> Bool {
        if globalEscape, event.keyCode == 53, modifiers(from: event.modifierFlags).isEmpty { return true }
        guard !globalCommands.isEmpty else { return false }
        let pressed = CapsuleShortcutEvent(
            keyCode: event.keyCode,
            key: event.charactersIgnoringModifiers ?? "",
            modifiers: modifiers(from: event.modifierFlags),
            isRepeat: event.isARepeat
        )
        guard let command = capsuleView.shortcuts.command(for: pressed) else { return false }
        return globalCommands.contains(command)
    }

    private func keyInput(for event: NSEvent) -> CapsuleKeyInput? {
        let editor = capsuleView.editor
        let chars = event.charactersIgnoringModifiers ?? ""
        let key: String
        switch event.keyCode {
        case 123: key = "left"
        case 124: key = "right"
        case 36, 76: key = "\r"
        case 53: key = "\u{1b}"
        case 49: key = " "
        default: key = chars.lowercased()
        }
        return CapsuleKeyInput(
            key: key,
            keyCode: event.keyCode,
            modifiers: Self.effectiveModifiers(
                modifiers(from: event.modifierFlags),
                commandHeldSinceFocus: commandHeldSinceFocus),
            isRepeat: event.isARepeat,
            isComposing: editor.hasMarkedText(),
            isEditingText: editor.isEditable && firstResponder === editor
        )
    }

    static func effectiveModifiers(
        _ modifiers: CapsuleModifiers,
        commandHeldSinceFocus: Bool
    ) -> CapsuleModifiers {
        guard commandHeldSinceFocus,
              modifiers.contains(.command),
              modifiers.contains(.control) || modifiers.contains(.option) else {
            return modifiers
        }
        return modifiers.subtracting(.command)
    }

    private func shouldRouteKey(_ event: NSEvent, input: CapsuleKeyInput) -> Bool {
        let editor = capsuleView.editor
        let editing = editor.isEditable && firstResponder === editor
        guard editing else { return true }
        if input.isComposing { return false }
        if input.modifiers.contains(.command) || input.modifiers.contains(.control) {
            return true
        }
        if input.modifiers.contains(.option) || input.modifiers.contains(.shift) {
            if input.key == " " { return true }
        }
        switch input.key {
        case "\r", " ", "left", "right":
            return false
        default:
            if input.key == "\u{1b}" { return true }
            return false
        }
    }

    private func modifiers(from flags: NSEvent.ModifierFlags) -> CapsuleModifiers {
        var result: CapsuleModifiers = []
        if flags.contains(.control) { result.insert(.control) }
        if flags.contains(.option) { result.insert(.option) }
        if flags.contains(.shift) { result.insert(.shift) }
        if flags.contains(.command) { result.insert(.command) }
        return result
    }
}
