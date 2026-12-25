import AppKit
import AmapoaniCore
import Foundation

@MainActor
public final class CapsuleView: NSView, NSTextViewDelegate {
    public var onAction: ((CapsuleAction) -> Void)?
    public var onSizeChange: ((CGSize) -> Void)?
    public var menuModel: CapsuleMenuModel {
        didSet {
            menuController.update(menuModel)
            menu = menuController.menu
        }
    }
    public var appearanceOverride: CapsuleAppearance? {
        didSet {
            guard oldValue != appearanceOverride else { return }
            refreshAppearance()
        }
    }
    public var expansion: CapsuleExpansion = .upward {
        didSet {
            guard oldValue != expansion else { return }
            refreshForExpansion()
        }
    }
    public var displayScale: CGFloat = 1 {
        didSet {
            guard oldValue != displayScale else { return }
            applySize(bounds.size)
            needsDisplay = true
        }
    }
    public var displaySize: CGSize {
        displaySize(for: bounds.size)
    }
    public private(set) var lastAppliedState: CapsuleViewState?
    public var clock: () -> TimeInterval
    public var shortcuts: CapsuleShortcuts
    public let menuController: CapsuleMenuController
    let editorScrollView = CapsuleEditorScrollView()
    let editor = CapsuleTextView()
    let scrubber = CapsuleScrubberView()
    let messageLabel = NSTextField(labelWithString: "")
    let timerLabel = NSTextField(labelWithString: "")
    let placeholderLabel = NSTextField(labelWithString: "")
    let topTextMask = CapsuleMaskView()
    let bottomTextMask = CapsuleMaskView()
    let borderOverlay = CapsuleBorderOverlayView()
    var buttons: [CapsuleControl: CapsuleButton] = [:]

    private var pendingStates: [CapsuleViewState] = []
    private var isApplyingState = false
    private var appliedEditorText: String?
    private var appliedEditorMode: EditorMode = .hidden
    private var appliedSpokenPrefixEnd = 0
    private var appliedSpokenRange: AmapoaniCore.TextRange?
    private var lastUserScrollTime: TimeInterval?
    private var isUserEditing = false
    private var isProgrammaticScroll = false
    private var isAutoScrolling = false
    private var pendingFocusAfterClick = false
    private var pendingEditorTextApply = false
    private var heldWords: HeldWords?
    private var pendingAutoScroll = false
    private var pendingChangeTexts: [String] = []
    private var lastMenuPalette: CapsulePalette?

    private enum EditorMode: Equatable {
        case hidden
        case followAlong
        case editable
        case readOnly
    }

    private struct ButtonSpec {
        let control: CapsuleControl
        let kind: CapsuleIconKind
        let tone: CapsuleButtonTone
        let label: String
        let help: String?
        let visible: Bool
        let enabled: Bool
    }

    private static let buttonControls: [CapsuleControl] = [
        .microphone, .paste, .speaker, .playPause, .stop, .expandCollapse, .copy, .clear, .retry, .discard,
    ]

    public override init(frame frameRect: NSRect) {
        menuModel = CapsuleMenuModel()
        clock = { ProcessInfo.processInfo.systemUptime }
        shortcuts = CapsuleShortcuts()
        menuController = CapsuleMenuController()
        super.init(frame: frameRect)
        configureView()
    }

    public convenience init() {
        self.init(frame: .zero)
    }

    public required init?(coder: NSCoder) {
        nil
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    public override var isFlipped: Bool {
        true
    }

    public override var isOpaque: Bool {
        false
    }

    public override var acceptsFirstResponder: Bool {
        false
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    public var capsuleAppearance: CapsuleAppearance {
        if let appearanceOverride {
            return appearanceOverride
        }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return CapsuleAppearance.system(isDark: dark)
    }

    public var palette: CapsulePalette {
        CapsulePalette.palette(for: capsuleAppearance)
    }

    private func configureView() {
        let palette = self.palette
        for control in Self.buttonControls {
            let button = CapsuleButton(control: control, kind: kind(for: control), palette: palette)
            button.translatesAutoresizingMaskIntoConstraints = true
            button.onActivate = { [weak self, weak button] in
                guard let self, let button, let control = button.control else { return }
                self.buttonPressed(control)
            }
            button.isHidden = true
            buttons[control] = button
            addSubview(button)
        }

        editor.delegate = self
        editor.isRichText = false
        editor.allowsUndo = false
        editor.drawsBackground = false
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.isEditable = false
        editor.isSelectable = true
        editor.autoresizingMask = [.width]
        editor.textContainerInset = NSSize(width: CapsuleMetrics.textHorizontalInset, height: CapsuleMetrics.textVerticalInset)
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.heightTracksTextView = false
        editor.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.isContinuousSpellCheckingEnabled = false
        editor.isGrammarCheckingEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.setAccessibilityRole(.textArea)
        editor.onRequestFocus = { [weak self] in self?.requestEditorFocus() }
        editor.onPasteAction = { [weak self] in
            guard let self, let state = self.lastAppliedState,
                  let mode = CapsulePasteRouting.mode(for: state) else { return }
            self.emit(mode == .replaceDraft ? .pasteDraft : .pasteAtCursor)
        }
        editor.onCompositionEnd = { [weak self] in self?.finishComposition() }
        editor.onUndoAction = { [weak self] in self?.emit(.undoDraft) }
        editor.onRedoAction = { [weak self] in self?.emit(.redoDraft) }

        editorScrollView.drawsBackground = false
        editorScrollView.borderType = .noBorder
        editorScrollView.hasVerticalScroller = true
        editorScrollView.autohidesScrollers = true
        editorScrollView.scrollerStyle = .overlay
        editorScrollView.verticalScrollElasticity = .none
        editorScrollView.documentView = editor
        editorScrollView.contentView.postsBoundsChangedNotifications = true
        editorScrollView.isHidden = true
        editorScrollView.onUserScroll = { [weak self] in self?.recordUserScroll() }
        addSubview(editorScrollView)
        topTextMask.fillColor = palette.background.nsColor
        bottomTextMask.fillColor = palette.background.nsColor
        topTextMask.isHidden = true
        bottomTextMask.isHidden = true
        addSubview(topTextMask)
        addSubview(bottomTextMask)
        NotificationCenter.default.addObserver(self, selector: #selector(clipBoundsChanged(_:)), name: NSView.boundsDidChangeNotification, object: editorScrollView.contentView)

        scrubber.onSeek = { [weak self] milliseconds in
            self?.emit(.seek(toMilliseconds: milliseconds))
        }
        scrubber.isHidden = true
        addSubview(scrubber)

        messageLabel.font = CapsuleTextStyle.messageFont()
        messageLabel.textColor = palette.mutedForeground.nsColor
        messageLabel.lineBreakMode = .byWordWrapping
        messageLabel.maximumNumberOfLines = CapsuleTextStyle.maximumMessageLines
        messageLabel.usesSingleLineMode = false
        messageLabel.cell?.wraps = true
        messageLabel.cell?.truncatesLastVisibleLine = false
        messageLabel.cell?.isScrollable = false
        messageLabel.isEditable = false
        messageLabel.isSelectable = false
        messageLabel.drawsBackground = false
        messageLabel.isBordered = false
        messageLabel.isHidden = true
        messageLabel.setAccessibilityLabel("Message")
        messageLabel.setAccessibilityRole(.staticText)
        addSubview(messageLabel)

        timerLabel.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        timerLabel.textColor = palette.mutedForeground.nsColor
        timerLabel.lineBreakMode = .byTruncatingTail
        timerLabel.isEditable = false
        timerLabel.isSelectable = false
        timerLabel.drawsBackground = false
        timerLabel.isBordered = false
        timerLabel.isHidden = true
        timerLabel.setAccessibilityLabel("Timer")
        timerLabel.setAccessibilityRole(.staticText)
        addSubview(timerLabel)

        placeholderLabel.font = .systemFont(ofSize: 14)
        placeholderLabel.textColor = palette.mutedForeground.nsColor
        placeholderLabel.lineBreakMode = .byTruncatingTail
        placeholderLabel.isEditable = false
        placeholderLabel.isSelectable = false
        placeholderLabel.drawsBackground = false
        placeholderLabel.isBordered = false
        placeholderLabel.isHidden = true
        placeholderLabel.setAccessibilityElement(false)
        addSubview(placeholderLabel)

        borderOverlay.borderColor = palette.border.nsColor
        addSubview(borderOverlay)

        menuController.onCommand = { [weak self] command in
            self?.handleMenuCommand(command)
        }
        menu = menuController.menu
        applyEditorFontAndColors(palette)
    }

    private func kind(for control: CapsuleControl) -> CapsuleIconKind {
        switch control {
        case .microphone: return .microphone
        case .paste: return .paste
        case .speaker: return .speaker
        case .playPause: return .play
        case .stop: return .stop
        case .expandCollapse: return .chevronUp
        case .copy: return .copy
        case .clear: return .clear
        case .retry: return .retry
        case .discard: return .discard
        case .textEditor, .seek, .cancel: return .play
        }
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if appearanceOverride == nil {
            refreshAppearance()
        }
    }

    private func refreshAppearance() {
        let palette = self.palette
        for button in buttons.values {
            button.palette = palette
        }
        scrubber.palette = palette
        borderOverlay.borderColor = palette.border.nsColor
        messageLabel.textColor = palette.mutedForeground.nsColor
        placeholderLabel.textColor = palette.mutedForeground.nsColor
        topTextMask.fillColor = palette.background.nsColor
        bottomTextMask.fillColor = palette.background.nsColor
        applyEditorFontAndColors(palette)
        if let state = lastAppliedState {
            if isFollowAlong(state) {
                if let text = appliedEditorText {
                    installFollowAlongText(text: text, state: state)
                }
            } else if appliedEditorMode == .editable || appliedEditorMode == .readOnly {
                if let text = appliedEditorText {
                    let savedMarked = editor.hasMarkedText()
                    let savedSelection = editor.selectedRange()
                    let savedOrigin = editorScrollView.contentView.bounds.origin
                    if !savedMarked {
                        applyPlainAttributedText(text, editable: appliedEditorMode == .editable, state: state, selection: selectedRange(from: state, text: text), preserveOrigin: savedOrigin)
                        if state.selection == nil, state.cursor == nil {
                            setEditorSelection(savedSelection, textLength: text.utf16.count)
                        }
                    }
                }
            }
            updateTimerLabel(for: state, palette: palette)
            updatePreview(for: state)
            for control in Self.buttonControls {
                if let button = buttons[control] {
                    button.palette = palette
                    if let spec = buttonSpecs(for: state).first(where: { $0.control == control }) {
                        button.tone = spec.tone
                    }
                }
            }
        }
        needsDisplay = true
    }

    private func refreshForExpansion() {
        if let state = lastAppliedState {
            updateButtons(for: state)
            applyLayout(for: state)
            layoutSubtreeIfNeeded()
        }
        needsDisplay = true
    }

    private func applyEditorFontAndColors(_ palette: CapsulePalette) {
        editor.textColor = palette.foreground.nsColor
        editor.insertionPointColor = palette.foreground.nsColor
        editor.typingAttributes = textAttributes(palette)
        editor.selectedTextAttributes = [.backgroundColor: palette.blue.withAlpha(0.22).nsColor]
    }

    private var bodyFont: NSFont {
        CapsuleTextStyle.bodyFont()
    }

    private var bodyParagraphStyle: NSParagraphStyle {
        CapsuleTextStyle.bodyParagraphStyle()
    }

    private func textAttributes(_ palette: CapsulePalette) -> [NSAttributedString.Key: Any] {
        [
            .font: bodyFont,
            .foregroundColor: palette.foreground.nsColor,
            .paragraphStyle: bodyParagraphStyle,
        ]
    }

    private func followAlongBaseAttributes(_ palette: CapsulePalette) -> [NSAttributedString.Key: Any] {
        [
            .font: bodyFont,
            .foregroundColor: palette.foreground.withAlpha(palette.unspokenOpacity).nsColor,
            .paragraphStyle: bodyParagraphStyle,
        ]
    }

    public func update(_ state: CapsuleViewState) {
        if isApplyingState {
            pendingStates.append(state)
            return
        }
        isApplyingState = true
        var next: CapsuleViewState? = state
        var guardCount = 0
        while let current = next, guardCount < 128 {
            pendingStates.removeAll()
            apply(current)
            next = pendingStates.last
            guardCount += 1
        }
        pendingStates.removeAll()
        isApplyingState = false
    }

    private func displaySize(for size: CGSize) -> CGSize {
        guard displayScale != 1 else { return size }
        return CGSize(
            width: (size.width * displayScale).rounded(.up),
            height: (size.height * displayScale).rounded(.up))
    }

    private func applySize(_ size: CGSize) {
        setFrameSize(displaySize(for: size))
        if bounds.size != size {
            setBoundsSize(size)
        }
    }

    private func apply(_ state: CapsuleViewState) {
        if !pendingChangeTexts.isEmpty {
            if let last = pendingChangeTexts.last, state.text != last, pendingChangeTexts.contains(state.text) {
                return
            }
            pendingChangeTexts.removeAll()
        }
        let old = lastAppliedState
        guard old != state || pendingEditorTextApply else { return }
        lastAppliedState = state

        if let old,
           old != state,
           !pendingEditorTextApply,
           old.text == state.text,
           old.state == state.state,
           old.phase == state.phase,
           old.expandedTextMode == state.expandedTextMode,
           old.message == state.message,
           old.enabledControls == state.enabledControls,
           old.destinationLabel == state.destinationLabel,
           old.canUndo == state.canUndo,
           old.canRedo == state.canRedo,
           old.isVisible == state.isVisible,
           old.cursor == state.cursor,
           old.selection == state.selection,
           old.previewText == state.previewText,
           old.previewLocation == state.previewLocation,
           old.readingSource == state.readingSource {
            updateRealtime(from: old, to: state)
            return
        }

        let mode = editorMode(for: state)
        let showsEditor = mode != .hidden
        let editable = mode == .editable
        let followAlong = mode == .followAlong

        if !showsEditor {
            isUserEditing = false
        } else if !editable {
            if old?.state != state.state || old?.expandedTextMode != state.expandedTextMode {
                isUserEditing = false
            }
        }

        updateEditor(for: state, old: old, mode: mode)
        updatePreview(for: state)
        updateScrubber(for: state)
        updateLabels(for: state)
        updateButtons(for: state)

        let desiredSize = requiredSize(for: state)
        if abs(bounds.width - desiredSize.width) > 0.01 || abs(bounds.height - desiredSize.height) > 0.01 {
            applySize(desiredSize)
            onSizeChange?(desiredSize)
        }
        applyLayout(for: state)
        layoutSubtreeIfNeeded()
        if pendingAutoScroll {
            pendingAutoScroll = false
            scrollFollowAlongIfNeeded(for: state, force: true)
        }

        if pendingFocusAfterClick, editable {
            pendingFocusAfterClick = false
            requestEditorFocus()
        } else if old?.state != state.state || old?.expandedTextMode != state.expandedTextMode || old?.phase != state.phase {
            if !followAlong {
                pendingFocusAfterClick = false
            }
        }

        if old?.message != state.message, !state.message.isEmpty, window != nil {
            NSAccessibility.post(
                element: self,
                notification: .announcementRequested,
                userInfo: [
                    .announcement: state.message,
                    .priority: NSAccessibilityPriorityLevel.medium.rawValue,
                ]
            )
        }
        if let panel = window as? CapsulePanel {
            panel.setAllowsKeyFocus(CapsuleFocusPolicy.allowsPanelKeyFocus(state))
        }
        needsDisplay = true
    }

    private func updateRealtime(from old: CapsuleViewState, to state: CapsuleViewState) {
        if isFollowAlong(state) {
            updateFollowAlongHighlight(from: old, to: state)
        }
        updatePreview(for: state)
        updateTimerLabel(for: state, palette: palette)
        updateScrubber(for: state)
    }

    private func editorMode(for state: CapsuleViewState) -> EditorMode {
        switch state.state {
        case .idle, .compactDictation, .compactPlayback:
            return .hidden
        case .expandedText:
            if state.expandedTextMode == .followAlong { return .followAlong }
            return CapsuleFocusPolicy.textEditorIsEditable(state) ? .editable : .readOnly
        case .expandedDictation:
            return CapsuleFocusPolicy.textEditorIsEditable(state) ? .editable : .readOnly
        }
    }

    private func isFollowAlong(_ state: CapsuleViewState) -> Bool {
        state.state == .expandedText && state.expandedTextMode == .followAlong
    }

    private func updateEditor(for state: CapsuleViewState, old: CapsuleViewState?, mode: EditorMode) {
        guard mode != .hidden else {
            editorScrollView.isHidden = true
            editor.isEditable = false
            editor.isSelectable = false
            appliedEditorMode = .hidden
            pendingEditorTextApply = false
            heldWords = nil
            editor.onFollowAlongClick = nil
            placeholderLabel.isHidden = true
            if editor.hasMarkedText() == false {
                clearTemporaryHighlight()
            }
            return
        }
        editorScrollView.isHidden = false
        let editable = mode == .editable
        let followAlong = mode == .followAlong
        editor.isEditable = editable
        editor.isSelectable = true
        editor.onFollowAlongClick = followAlong ? { [weak self] in self?.handleFollowAlongClick() } : nil

        let label: String
        switch mode {
        case .followAlong:
            label = "Follow Along"
        case .editable, .readOnly:
            label = state.state == .expandedText ? "Draft" : "Live Transcript"
        case .hidden:
            label = ""
        }
        editor.setAccessibilityLabel(label)

        let text = state.text
        let modeChanged = appliedEditorMode != mode
        let textChanged = appliedEditorText != text
        let viewTextChanged = editor.string != text
        let marked = editor.hasMarkedText()

        if marked && editable && old != nil {
            appliedEditorMode = mode
            pendingEditorTextApply = true
            holdWords(from: state, old: old)
            updatePlaceholder(for: state, editable: editable, text: editor.string)
            return
        }
        heldWords = nil

        if viewTextChanged || modeChanged {
            pendingEditorTextApply = false
            isProgrammaticScroll = true
            if followAlong {
                installFollowAlongText(text: text, state: state)
                resetEditorScrollToTop()
            } else {
                let selection = selectedRange(from: state, text: text)
                let preserveOrigin = editable && old != nil ? editorScrollView.contentView.bounds.origin : nil
                applyPlainAttributedText(text, editable: editable, state: state, selection: selection, preserveOrigin: preserveOrigin)
            }
            appliedEditorText = text
            appliedEditorMode = mode
            appliedSpokenRange = state.spokenWordRange
            isProgrammaticScroll = false
            if followAlong {
                pendingAutoScroll = true
            }
        } else {
            pendingEditorTextApply = false
            appliedEditorText = text
            appliedEditorMode = mode
            if followAlong {
                updateFollowAlongHighlight(from: old, to: state)
            } else if editable || mode == .readOnly {
                let selectionChanged = old != nil && (old?.cursor != state.cursor || old?.selection != state.selection)
                let dictationStarted = state.state == .expandedDictation && old?.state != .expandedDictation
                if old == nil || dictationStarted || (textChanged && !isEditorActivelyEditing) || (selectionChanged && !isEditorActivelyEditing) {
                    let target = selectedRange(from: state, text: text)
                    if let target {
                        setEditorSelection(NSRange(location: target.location, length: target.length), textLength: text.utf16.count)
                    }
                }
            }
        }
        updatePlaceholder(for: state, editable: editable, text: editor.string)
    }

    private func holdWords(from state: CapsuleViewState, old: CapsuleViewState?) {
        let shown = editor.string
        if let held = heldWords, (held.inserted(into: shown) as NSString).isEqual(to: state.text) {
            heldWords?.base = shown
            heldWords?.place = held.location(in: shown.utf16.count)
            return
        }
        guard let base = heldWords?.base ?? old?.text,
              let place = heldWords?.place ?? old?.previewLocation else { return }
        heldWords = HeldWords(base: base, place: place, shown: shown, marked: editor.markedRange(), arrived: state.text)
    }

    private func applyHeldWords() {
        guard heldWords != nil, !isApplyingState, !editor.hasMarkedText(), let state = lastAppliedState else { return }
        heldWords = nil
        update(state)
    }

    private func finishComposition() {
        guard let heldWords, !isApplyingState else { return }
        if editor.string == heldWords.base {
            applyHeldWords()
        } else {
            sendEditorChange()
        }
    }

    private func installFollowAlongText(text: String, state: CapsuleViewState) {
        let palette = self.palette
        clearTemporaryHighlight()
        let attributes = followAlongBaseAttributes(palette)
        let attributed = NSAttributedString(string: text, attributes: attributes)
        editor.textStorage?.setAttributedString(attributed)
        editor.typingAttributes = attributes
        editor.isEditable = false
        editor.isSelectable = true
        appliedSpokenPrefixEnd = 0
        let length = text.utf16.count
        let prefix = spokenPrefixEnd(for: state, textLength: length)
        applySpokenPrefix(to: prefix, textLength: length)
    }

    private func applyPlainAttributedText(_ text: String, editable: Bool, state: CapsuleViewState, selection: AmapoaniCore.TextRange?, preserveOrigin: NSPoint?) {
        let palette = self.palette
        clearTemporaryHighlight()
        let attributes = textAttributes(palette)
        let attributed = NSAttributedString(string: text, attributes: attributes)
        editor.isEditable = editable
        editor.isSelectable = true
        editor.textColor = palette.foreground.nsColor
        editor.typingAttributes = attributes
        editor.textStorage?.setAttributedString(attributed)
        appliedSpokenPrefixEnd = 0
        if let selection {
            setEditorSelection(NSRange(location: selection.location, length: selection.length), textLength: text.utf16.count)
        } else {
            let current = editor.selectedRange()
            if current.location > text.utf16.count || current.location + current.length > text.utf16.count {
                setEditorSelection(NSRange(location: min(current.location, text.utf16.count), length: 0), textLength: text.utf16.count)
            }
        }
        if let preserveOrigin {
            applyLayout(for: state)
            sizeEditorDocument()
            restoreScrollOrigin(preserveOrigin)
        }
    }

    private func clearTemporaryHighlight() {
        let length = editor.string.utf16.count
        guard length > 0, let layoutManager = editor.layoutManager else {
            appliedSpokenPrefixEnd = 0
            return
        }
        layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: NSRange(location: 0, length: length))
        appliedSpokenPrefixEnd = 0
    }

    private func spokenPrefixEnd(for state: CapsuleViewState, textLength: Int) -> Int {
        guard let range = state.spokenWordRange else { return 0 }
        return range.clamped(toUTF16Count: textLength).end
    }

    private func applySpokenPrefix(to newEnd: Int, textLength: Int) {
        let clamped = min(max(newEnd, 0), textLength)
        guard let layoutManager = editor.layoutManager else {
            appliedSpokenPrefixEnd = clamped
            return
        }
        let palette = self.palette
        if clamped > appliedSpokenPrefixEnd {
            let range = NSRange(location: appliedSpokenPrefixEnd, length: clamped - appliedSpokenPrefixEnd)
            if range.length > 0 {
                layoutManager.addTemporaryAttribute(.foregroundColor, value: palette.foreground.nsColor, forCharacterRange: range)
            }
        } else if clamped < appliedSpokenPrefixEnd {
            let range = NSRange(location: clamped, length: appliedSpokenPrefixEnd - clamped)
            if range.length > 0 {
                layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
            }
        }
        appliedSpokenPrefixEnd = clamped
    }

    private func updateFollowAlongHighlight(from old: CapsuleViewState?, to state: CapsuleViewState) {
        let length = state.text.utf16.count
        let target = spokenPrefixEnd(for: state, textLength: length)
        if appliedEditorText != state.text || appliedEditorMode != .followAlong {
            return
        }
        applySpokenPrefix(to: target, textLength: length)
        updateFollowAlongScroll(from: old, to: state)
    }

    private func updateFollowAlongScroll(from old: CapsuleViewState?, to state: CapsuleViewState) {
        guard let range = state.spokenWordRange else {
            appliedSpokenRange = nil
            return
        }
        if old?.spokenWordRange == state.spokenWordRange {
            return
        }
        appliedSpokenRange = range
        scrollFollowAlongIfNeeded(for: state, force: old == nil)
    }

    private func scrollFollowAlongIfNeeded(for state: CapsuleViewState, force: Bool) {
        guard let range = state.spokenWordRange else { return }
        if !force, let last = lastUserScrollTime, clock() - last < CapsuleMetrics.followAlongUserScrollGrace {
            return
        }
        let length = state.text.utf16.count
        guard length > 0, let layoutManager = editor.layoutManager, let container = editor.textContainer else { return }
        let clamped = range.clamped(toUTF16Count: length)
        guard clamped.length > 0 else { return }
        layoutManager.ensureLayout(for: container)
        let charIndex = min(max(clamped.location, 0), length - 1)
        let glyphIndex = layoutManager.glyphIndexForCharacter(at: charIndex)
        let spokenFragment = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
        let inset = editor.textContainerInset.height
        let visibleHeight = editorScrollView.contentView.bounds.height
        guard visibleHeight > inset * 2 + spokenFragment.height else { return }
        let documentHeight = max(editor.frame.height, editorScrollView.contentSize.height)
        let maxOriginY = max(0, documentHeight - visibleHeight)
        let currentOrigin = editorScrollView.contentView.bounds.origin
        let spokenTop = spokenFragment.minY + inset
        let spokenBottom = spokenTop + spokenFragment.height

        if spokenTop >= currentOrigin.y + inset - 0.5 && spokenBottom <= currentOrigin.y + visibleHeight - inset + 0.5 {
            return
        }

        let paragraph = (state.text as NSString).paragraphRange(for: NSRange(location: charIndex, length: 0))
        let paragraphGlyphs = layoutManager.glyphRange(forCharacterRange: paragraph, actualCharacterRange: nil)
        let paragraphBounds = layoutManager.boundingRect(forGlyphRange: paragraphGlyphs, in: container)
        let paragraphFits = paragraphBounds.height <= visibleHeight - 2 * inset + 0.5
        let targetFragment: NSRect
        if paragraphFits, paragraphGlyphs.length > 0 {
            targetFragment = layoutManager.lineFragmentRect(forGlyphAt: paragraphGlyphs.location, effectiveRange: nil)
        } else {
            targetFragment = spokenFragment
        }
        var targetOrigin = targetFragment.minY
        targetOrigin = min(max(targetOrigin, 0), maxOriginY)
        if abs(targetOrigin - currentOrigin.y) > 0.5 {
            isAutoScrolling = true
            editorScrollView.contentView.scroll(to: NSPoint(x: currentOrigin.x, y: targetOrigin))
            editorScrollView.reflectScrolledClipView(editorScrollView.contentView)
            isAutoScrolling = false
        }
    }

    private func resetEditorScrollToTop() {
        isProgrammaticScroll = true
        editorScrollView.contentView.scroll(to: .zero)
        editorScrollView.reflectScrolledClipView(editorScrollView.contentView)
        isProgrammaticScroll = false
    }

    private func selectedRange(from state: CapsuleViewState, text: String) -> AmapoaniCore.TextRange? {
        if let selection = state.selection {
            return selection.clamped(to: text)
        }
        if let cursor = state.cursor {
            let offset = TextEditing.clampedOffset(cursor, in: text)
            return AmapoaniCore.TextRange(location: offset, length: 0)
        }
        return nil
    }

    private func setEditorSelection(_ range: NSRange, textLength: Int) {
        let location = min(max(range.location, 0), textLength)
        let length = min(max(range.length, 0), textLength - location)
        let target = NSRange(location: location, length: length)
        if editor.selectedRange() != target {
            editor.setSelectedRange(target)
        }
    }

    private func updatePreview(for state: CapsuleViewState) {
        let expanded = state.state == .expandedText || state.state == .expandedDictation
        let showPreview = expanded && !state.previewText.isEmpty
        let text = showPreview ? state.previewText : ""
        let location = showPreview ? (state.previewLocation ?? state.text.utf16.count) : nil
        let color = palette.mutedForeground.nsColor
        let changed = editor.previewText != text || editor.previewLocation != location || editor.previewColor != color
        editor.previewText = text
        editor.previewLocation = location
        editor.previewColor = color
        editor.previewFont = bodyFont
        editor.previewParagraphStyle = bodyParagraphStyle
        if changed {
            editor.needsDisplay = true
        }
        if !editorScrollView.isHidden, editor.isEditable {
            updatePlaceholder(for: state, editable: true, text: editor.string)
        }
    }

    private func updatePlaceholder(for state: CapsuleViewState, editable: Bool, text: String) {
        guard editable else {
            placeholderLabel.isHidden = true
            return
        }
        if (state.state == .expandedText || state.state == .expandedDictation), !state.previewText.isEmpty {
            placeholderLabel.isHidden = true
            return
        }
        let placeholder: String
        if state.state == .expandedText {
            placeholder = "Type or paste text to read aloud..."
        } else if state.state == .expandedDictation, state.phase == .recording || state.phase == .paused {
            placeholder = "Listening..."
        } else {
            placeholder = ""
        }
        placeholderLabel.stringValue = placeholder
        placeholderLabel.isHidden = text.isEmpty == false || placeholder.isEmpty
    }

    private var isEditorActivelyEditing: Bool {
        isUserEditing || editor.hasMarkedText() || (window?.firstResponder === editor && window?.isKeyWindow == true)
    }

    private func updateButtons(for state: CapsuleViewState) {
        let palette = self.palette
        let specs = buttonSpecs(for: state)
        let visibleControls = Set(specs.filter(\.visible).map(\.control))
        for control in Self.buttonControls {
            guard let button = buttons[control] else { continue }
            let visible = visibleControls.contains(control)
            button.isHidden = !visible
            guard let spec = specs.first(where: { $0.control == control }) else { continue }
            button.tone = spec.tone
            button.configure(
                control: control,
                kind: spec.kind,
                palette: palette,
                label: spec.label,
                help: spec.help,
                enabled: spec.enabled
            )
        }
        updateKeyViewLoop(for: state, visibleControls: visibleControls)
    }

    private func updateKeyViewLoop(for state: CapsuleViewState, visibleControls: Set<CapsuleControl>) {
        let orderedControls = logicalButtonOrder(for: state).filter { visibleControls.contains($0) }
        var views: [NSView] = []
        for control in orderedControls {
            if let button = buttons[control], !button.isHidden {
                views.append(button)
            }
        }
        if !scrubber.isHidden {
            views.append(scrubber)
        }
        for (index, view) in views.enumerated() {
            view.nextKeyView = views[(index + 1) % views.count]
        }
        for control in Self.buttonControls {
            guard let button = buttons[control], button.isHidden else { continue }
            button.nextKeyView = nil
        }
        if scrubber.isHidden {
            scrubber.nextKeyView = nil
        }
    }

    private func logicalButtonOrder(for state: CapsuleViewState) -> [CapsuleControl] {
        let isExpanded = state.state == .expandedText || state.state == .expandedDictation
        let isDictation = state.state == .compactDictation || state.state == .expandedDictation
        if state.state == .idle {
            return [.microphone, .paste, .speaker]
        }
        if isDictation, state.phase == .failed {
            return [.retry, .discard, .expandCollapse]
        }
        if state.state == .expandedText {
            return [.playPause, .stop, .copy, .clear, .expandCollapse]
        }
        if isExpanded {
            return [.playPause, .stop, .expandCollapse]
        }
        return [.playPause, .stop, .expandCollapse]
    }

    private func buttonSpecs(for state: CapsuleViewState) -> [ButtonSpec] {
        let dictation = state.state == .compactDictation || state.state == .expandedDictation
        let expanded = state.state == .expandedText || state.state == .expandedDictation
        let failed = dictation && state.phase == .failed
        var specs: [ButtonSpec] = []
        let hintDictate = shortcuts.hint(for: .dictate)
        let hintRead = shortcuts.hint(for: .read)
        let hintToggle = shortcuts.hint(for: .toggleDraft)
        let hintCopy = shortcuts.hint(for: .copyDraft)
        let hintClear = shortcuts.hint(for: .clearDraft)

        func add(_ control: CapsuleControl, kind: CapsuleIconKind, tone: CapsuleButtonTone, label: String, help: String?, visible: Bool, enabled: Bool? = nil) {
            specs.append(ButtonSpec(
                control: control,
                kind: kind,
                tone: tone,
                label: label,
                help: help,
                visible: visible,
                enabled: enabled ?? state.isEnabled(control)
            ))
        }

        let idle = state.state == .idle
        add(.microphone, kind: .microphone, tone: .primary, label: "Dictate", help: "Start Dictation (\(hintDictate))", visible: idle)
        add(.paste, kind: .paste, tone: .primary, label: "Paste and open drafting", help: "Paste the clipboard into the Draft", visible: idle)
        add(.speaker, kind: .speaker, tone: .primary, label: "Read aloud", help: "Read the Selection or Draft aloud (\(hintRead))", visible: idle)

        if idle {
            add(.playPause, kind: .play, tone: .primary, label: "Pause", help: nil, visible: false)
            add(.stop, kind: .stop, tone: .primary, label: "Stop", help: nil, visible: false)
            add(.expandCollapse, kind: .chevronUp, tone: .muted, label: "Expand", help: nil, visible: false)
            add(.copy, kind: .copy, tone: .muted, label: "Copy Draft", help: nil, visible: false)
            add(.clear, kind: .clear, tone: .muted, label: "Clear Draft", help: nil, visible: false)
            add(.retry, kind: .retry, tone: .primary, label: "Retry Transcription", help: nil, visible: false)
            add(.discard, kind: .discard, tone: .muted, label: "Discard Recording", help: nil, visible: false)
            return specs
        }

        let playPauseVisible = !failed
        let playPauseKind: CapsuleIconKind
        let playPauseLabel: String
        let playPauseHelp: String?
        if dictation {
            let paused = state.phase == .paused
            playPauseKind = paused ? .play : .pause
            playPauseLabel = paused ? "Resume Dictation" : "Pause Dictation"
            playPauseHelp = playPauseLabel
        } else if state.state == .expandedText, state.phase == .idle {
            playPauseKind = .play
            playPauseLabel = "Read Draft"
            playPauseHelp = "Read the Draft aloud"
        } else {
            let paused = state.phase == .paused
            playPauseKind = paused ? .play : .pause
            playPauseLabel = paused ? "Resume Playback" : "Pause Playback"
            playPauseHelp = playPauseLabel
        }
        add(.playPause, kind: playPauseKind, tone: .primary, label: playPauseLabel, help: playPauseHelp, visible: playPauseVisible)

        let stopLabel = dictation ? "Finish Dictation" : "Stop Playback"
        var stopHelp = stopLabel
        if dictation, let destination = state.destinationLabel, !destination.isEmpty {
            stopHelp = "Finish Dictation · \(destination)"
        }
        stopHelp += " (\(dictation ? hintDictate : hintRead))"
        add(.stop, kind: .stop, tone: .primary, label: stopLabel, help: stopHelp, visible: !failed)

        let collapseLabel = expanded ? "Collapse" : (dictation ? "Expand live transcript" : "Expand Read-Along or Draft")
        let chevronPointsUp = (expansion == .upward) != expanded
        add(.expandCollapse, kind: chevronPointsUp ? .chevronUp : .chevronDown, tone: .muted, label: collapseLabel, help: "\(collapseLabel) (\(hintToggle))", visible: true)

        add(.copy, kind: .copy, tone: .muted, label: "Copy Draft", help: "Copy Draft (\(hintCopy))", visible: state.state == .expandedText)
        add(.clear, kind: .clear, tone: .muted, label: "Clear Draft", help: "Clear Draft (\(hintClear))", visible: state.state == .expandedText)
        add(.retry, kind: .retry, tone: .primary, label: "Retry Transcription", help: "Retry Transcription", visible: failed)
        add(.discard, kind: .discard, tone: .muted, label: "Discard Recording", help: "Discard Recording", visible: failed)
        return specs
    }

    private func updateLabels(for state: CapsuleViewState) {
        let palette = self.palette
        updateTimerLabel(for: state, palette: palette)
        if let layout = CapsuleLayout.messageLayout(for: state) {
            messageLabel.isHidden = false
            messageLabel.font = CapsuleTextStyle.messageFont(size: layout.fontSize)
            messageLabel.lineBreakMode = .byWordWrapping
            messageLabel.maximumNumberOfLines = CapsuleTextStyle.maximumMessageLines
            messageLabel.cell?.wraps = true
            messageLabel.cell?.truncatesLastVisibleLine = false
            messageLabel.stringValue = layout.text
            messageLabel.toolTip = layout.text
            messageLabel.setAccessibilityValue(layout.text)
            messageLabel.setAccessibilityLabel("Message")
        } else {
            messageLabel.isHidden = true
            messageLabel.stringValue = ""
        }
        for control in Self.buttonControls {
            if let button = buttons[control],
               let spec = buttonSpecs(for: state).first(where: { $0.control == control }) {
                button.tone = spec.tone
            }
        }
    }

    private func updateTimerLabel(for state: CapsuleViewState, palette: CapsulePalette) {
        let failed = (state.state == .compactDictation || state.state == .expandedDictation) && state.phase == .failed
        let visible: Bool
        if state.state == .idle || failed {
            visible = false
        } else {
            visible = true
        }
        timerLabel.isHidden = !visible
        guard visible else {
            timerLabel.stringValue = ""
            return
        }
        let dictation = state.state == .compactDictation || state.state == .expandedDictation
        let text: String
        var muted = false
        if state.phase == .loading {
            text = "Loading…"
            muted = true
        } else if dictation, state.phase == .finishing {
            text = "Finishing…"
            muted = true
        } else if dictation, state.phase == .delivering {
            text = "Delivering…"
            muted = true
        } else if dictation {
            text = Self.time(state.elapsedMilliseconds)
        } else {
            text = "\(Self.time(state.elapsedMilliseconds)) / \(Self.time(state.totalMilliseconds))"
            if state.phase == .idle {
                muted = true
            }
        }
        if timerLabel.stringValue != text {
            timerLabel.stringValue = text
        }
        timerLabel.textColor = (muted ? palette.mutedForeground : palette.foreground).nsColor
        let label = dictation ? "Elapsed time" : "Playback time"
        if timerLabel.accessibilityLabel() != label {
            timerLabel.setAccessibilityLabel(label)
        }
        timerLabel.setAccessibilityValue(text)
    }

    private static func time(_ milliseconds: UInt64) -> String {
        let seconds = milliseconds / 1_000
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    private func showsProgress(for state: CapsuleViewState) -> Bool {
        guard state.totalMilliseconds > 0 else { return false }
        switch state.state {
        case .compactPlayback:
            return state.phase == .playing || state.phase == .paused || state.phase == .loading
        case .expandedText:
            return state.phase == .playing || state.phase == .paused || state.phase == .loading
        default:
            return false
        }
    }

    private func updateScrubber(for state: CapsuleViewState) {
        let visible = showsProgress(for: state)
        scrubber.isHidden = !visible
        guard visible else { return }
        scrubber.update(
            elapsedMilliseconds: state.elapsedMilliseconds,
            totalMilliseconds: state.totalMilliseconds,
            enabled: state.isEnabled(.seek),
            palette: palette
        )
    }

    public func requiredSize(for state: CapsuleViewState) -> CGSize {
        let measured: CGFloat?
        if state.state == .expandedDictation {
            measured = measuredDictationTextHeight(for: state)
        } else {
            measured = nil
        }
        return CapsuleLayout.size(for: state, measuredDictationTextHeight: measured)
    }

    private func visualText(for state: CapsuleViewState) -> String {
        let expanded = state.state == .expandedText || state.state == .expandedDictation
        guard expanded, !state.previewText.isEmpty else { return state.text }
        let ns = state.text as NSString
        let location = min(max(state.previewLocation ?? ns.length, 0), ns.length)
        return ns.substring(to: location) + state.previewText + ns.substring(from: location)
    }

    private func measuredDictationTextHeight(for state: CapsuleViewState) -> CGFloat {
        let width = CapsuleMetrics.expandedWidth - 2 * CapsuleMetrics.borderWidth - CapsuleLayout.horizontalInset(for: state) - 2 * CapsuleMetrics.textHorizontalInset
        let measured = CapsuleTextStyle.measuredTextHeight(
            visualText(for: state),
            width: max(1, width),
            font: bodyFont,
            paragraphStyle: bodyParagraphStyle
        )
        let content = measured + 2 * CapsuleMetrics.textVerticalInset
        return CapsuleLayout.dictationTextHeight(for: state, measuredContentHeight: content)
    }

    public override func layout() {
        super.layout()
        if let state = lastAppliedState {
            applyLayout(for: state)
        }
    }

    private func applyLayout(for state: CapsuleViewState) {
        let width = bounds.width
        let height = bounds.height
        guard width > 0, height > 0 else { return }
        let border = CapsuleMetrics.borderWidth
        let leftInset = CapsuleLayout.horizontalInset(for: state)
        let innerX = border + leftInset
        let innerWidth = max(0, width - 2 * border - leftInset)
        let rowHeight = CapsuleMetrics.rowHeight
        let expanded = state.state == .expandedText || state.state == .expandedDictation
        let messageInfo = CapsuleLayout.messageLayout(for: state)
        let messageVisible = messageInfo != nil
        let downward = expansion == .downward
        let hasExtraSection = expanded || messageVisible
        let rowY: CGFloat = (downward && hasExtraSection) ? border : (height - border - rowHeight)
        var textAreaFrame: CGRect?
        var messageY = border
        if expanded {
            let textHeight: CGFloat
            if state.state == .expandedDictation {
                textHeight = measuredDictationTextHeight(for: state)
            } else {
                textHeight = CapsuleLayout.expandedTextHeight(for: state)
            }
            let textY: CGFloat = downward ? (border + rowHeight + CapsuleMetrics.dividerHeight) : border
            let area = CGRect(x: innerX, y: textY, width: innerWidth, height: textHeight)
            textAreaFrame = area
            editorScrollView.frame = area
            let maskHeight = CapsuleMetrics.textVerticalInset
            topTextMask.isHidden = false
            bottomTextMask.isHidden = false
            topTextMask.fillColor = palette.background.nsColor
            bottomTextMask.fillColor = palette.background.nsColor
            topTextMask.frame = NSRect(x: area.minX, y: area.minY, width: area.width, height: maskHeight)
            bottomTextMask.frame = NSRect(x: area.minX, y: area.maxY - maskHeight, width: area.width, height: maskHeight)
            let contentClip = innerRoundedPath()
            topTextMask.clipPath = contentClip.translated(byX: -topTextMask.frame.minX, byY: -topTextMask.frame.minY)
            bottomTextMask.clipPath = contentClip.translated(byX: -bottomTextMask.frame.minX, byY: -bottomTextMask.frame.minY)
            topTextMask.needsDisplay = true
            bottomTextMask.needsDisplay = true
            messageY = area.maxY
            if let messageInfo {
                let labelInset = CapsuleMetrics.textHorizontalInset - CapsuleTextStyle.messageCellHorizontalPadding / 2
                let labelWidth = min(messageInfo.labelWidth, max(0, innerWidth - 2 * labelInset))
                messageLabel.frame = NSRect(x: innerX + labelInset, y: messageY + 3, width: max(0, labelWidth), height: max(14, messageInfo.textHeight))
            } else {
                messageLabel.frame = .zero
            }
            placeholderLabel.frame = NSRect(
                x: area.minX + CapsuleMetrics.textHorizontalInset,
                y: area.minY + CapsuleMetrics.textVerticalInset,
                width: max(0, area.width - 2 * CapsuleMetrics.textHorizontalInset),
                height: 20
            )
            sizeEditorDocument()
        } else {
            editorScrollView.frame = .zero
            placeholderLabel.frame = .zero
            topTextMask.isHidden = true
            bottomTextMask.isHidden = true
            topTextMask.frame = .zero
            bottomTextMask.frame = .zero
            if let messageInfo {
                messageY = downward ? (border + rowHeight + CapsuleMetrics.dividerHeight) : border
                let labelInset = CapsuleMetrics.textHorizontalInset - CapsuleTextStyle.messageCellHorizontalPadding / 2
                let labelWidth = min(messageInfo.labelWidth, max(0, innerWidth - 2 * labelInset))
                messageLabel.frame = NSRect(x: innerX + labelInset, y: messageY + 3, width: max(0, labelWidth), height: max(14, messageInfo.textHeight))
            } else {
                messageLabel.frame = .zero
            }
        }

        let rowMaxX = innerX + innerWidth
        let rowButtonY = rowY + ((state.state == .compactPlayback || state.state == .expandedText) ? 3 : 4)
        let buttonSize = CapsuleMetrics.iconButtonSize
        var frames: [CapsuleControl: CGRect] = [:]
        var timerFrame = CGRect.zero

        func place(_ control: CapsuleControl, x: CGFloat) {
            frames[control] = CGRect(x: x, y: rowButtonY, width: buttonSize, height: buttonSize)
        }

        switch state.state {
        case .idle:
            let padding: CGFloat = 8
            let available = innerWidth - 2 * padding
            let gap = max(0, (available - 3 * buttonSize) / 2)
            let start = innerX + padding
            place(.microphone, x: start)
            place(.paste, x: start + buttonSize + gap)
            place(.speaker, x: start + 2 * (buttonSize + gap))
        case .compactDictation:
            if state.phase == .failed {
                let start = innerX + 12
                place(.retry, x: start)
                place(.discard, x: start + buttonSize + 2)
                place(.expandCollapse, x: rowMaxX - 8 - buttonSize)
            } else {
                let start = innerX + 12
                place(.playPause, x: start)
                place(.stop, x: start + buttonSize + 2)
                let timerX = start + 2 * buttonSize + 2 + 8
                place(.expandCollapse, x: rowMaxX - 8 - buttonSize)
                timerFrame = CGRect(x: timerX, y: rowButtonY + 6, width: max(0, rowMaxX - 8 - buttonSize - 4 - timerX), height: 16)
            }
        case .compactPlayback:
            let start = innerX + 8
            place(.playPause, x: start)
            place(.stop, x: start + buttonSize + 2)
            let timerX = start + 2 * buttonSize + 2 + 8
            place(.expandCollapse, x: rowMaxX - 8 - buttonSize)
            timerFrame = CGRect(x: timerX, y: rowButtonY + 6, width: max(0, rowMaxX - 8 - buttonSize - 4 - timerX), height: 16)
        case .expandedDictation:
            if state.phase == .failed {
                let start = innerX + 8
                place(.retry, x: start)
                place(.discard, x: start + buttonSize + 2)
                place(.expandCollapse, x: rowMaxX - 8 - buttonSize)
            } else {
                let start = innerX + 8
                place(.playPause, x: start)
                place(.stop, x: start + buttonSize + 2)
                let timerX = start + 2 * buttonSize + 2 + 8
                place(.expandCollapse, x: rowMaxX - 8 - buttonSize)
                timerFrame = CGRect(x: timerX, y: rowButtonY + 6, width: max(0, rowMaxX - 8 - buttonSize - 4 - timerX), height: 16)
            }
        case .expandedText:
            let start = innerX + 8
            place(.playPause, x: start)
            place(.stop, x: start + buttonSize + 2)
            let timerX = start + 2 * buttonSize + 2 + 8
            let expandX = rowMaxX - 8 - buttonSize
            place(.expandCollapse, x: expandX)
            place(.clear, x: expandX - 2 - buttonSize)
            place(.copy, x: expandX - 2 - buttonSize - 2 - buttonSize)
            timerFrame = CGRect(x: timerX, y: rowButtonY + 6, width: max(0, expandX - 2 * buttonSize - 4 - 4 - timerX), height: 16)
        }
        for control in Self.buttonControls {
            guard let button = buttons[control] else { continue }
            if let frame = frames[control], !button.isHidden {
                button.frame = frame
            }
        }
        timerLabel.frame = timerLabel.isHidden ? .zero : timerFrame
        if !messageVisible {
            messageLabel.frame = .zero
        }
        if !scrubber.isHidden {
            let scrubberAtBottom = !(downward && hasExtraSection)
            scrubber.clipsBottomCorners = scrubberAtBottom
            let scrubberY = rowY + rowHeight - CapsuleMetrics.progressHeight
            scrubber.frame = NSRect(x: border, y: scrubberY, width: max(0, width - 2 * border), height: CapsuleMetrics.progressHeight)
        } else {
            scrubber.frame = .zero
        }
        if state.state != .expandedText && state.state != .expandedDictation {
            editorScrollView.frame = .zero
            placeholderLabel.frame = .zero
        }
        if let textAreaFrame {
            editorScrollView.frame = textAreaFrame
        }
        borderOverlay.frame = bounds
        borderOverlay.isHidden = !expanded
        needsDisplay = true
    }

    private func innerRoundedPath() -> NSBezierPath {
        let innerRect = bounds.insetBy(dx: CapsuleMetrics.borderWidth, dy: CapsuleMetrics.borderWidth)
        let radius = max(0, CapsuleMetrics.cornerRadius - CapsuleMetrics.borderWidth)
        return NSBezierPath(roundedRect: innerRect, xRadius: radius, yRadius: radius)
    }

    private func sizeEditorDocument() {
        guard !editorScrollView.isHidden else { return }
        guard let layoutManager = editor.layoutManager, let container = editor.textContainer else { return }
        let scrollSize = editorScrollView.contentSize
        let width = max(0, scrollSize.width)
        guard width > 0 else { return }
        editor.minSize = NSSize(width: width, height: scrollSize.height)
        editor.maxSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        let currentSize = editor.frame.size
        let frameWidth = currentSize.width == width ? width : width
        if currentSize.width != frameWidth || currentSize.height < scrollSize.height {
            editor.setFrameSize(NSSize(width: frameWidth, height: max(currentSize.height, scrollSize.height)))
        }
        layoutManager.ensureLayout(for: container)
        let used = layoutManager.usedRect(for: container)
        let extra = layoutManager.extraLineFragmentRect.maxY
        let lineSpacing = bodyParagraphStyle.lineSpacing
        let trailingAdjustment = max(used.maxY, extra) > 0 ? lineSpacing : 0
        var contentHeight = max(used.maxY, extra) - trailingAdjustment + 2 * editor.textContainerInset.height + lineSpacing
        if let visualHeight = editor.visualContentHeight(forWidth: width) {
            contentHeight = max(contentHeight, visualHeight)
        }
        let targetHeight = max(ceil(contentHeight), scrollSize.height)
        if abs(editor.frame.height - targetHeight) > 0.5 {
            editor.setFrameSize(NSSize(width: frameWidth, height: targetHeight))
        }
    }

    private func restoreScrollOrigin(_ origin: NSPoint) {
        isProgrammaticScroll = true
        editorScrollView.contentView.scroll(to: origin)
        editorScrollView.reflectScrolledClipView(editorScrollView.contentView)
        isProgrammaticScroll = false
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current else { return }
        let palette = self.palette
        let width = bounds.width
        let height = bounds.height
        guard width > 0, height > 0 else { return }
        context.saveGraphicsState()
        defer { context.restoreGraphicsState() }

        let outer = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: CapsuleMetrics.cornerRadius, yRadius: CapsuleMetrics.cornerRadius)
        palette.background.nsColor.setFill()
        outer.fill()
        if !stateIsExpanded {
            palette.border.nsColor.setStroke()
            outer.lineWidth = CapsuleMetrics.borderWidth
            outer.stroke()
        }

        let innerRect = bounds.insetBy(dx: CapsuleMetrics.borderWidth, dy: CapsuleMetrics.borderWidth)
        guard innerRect.width > 0, innerRect.height > 0 else { return }
        let innerPath = NSBezierPath(roundedRect: innerRect, xRadius: max(0, CapsuleMetrics.cornerRadius - CapsuleMetrics.borderWidth), yRadius: max(0, CapsuleMetrics.cornerRadius - CapsuleMetrics.borderWidth))
        context.saveGraphicsState()
        innerPath.addClip()

        if let state = lastAppliedState, CapsuleLayout.hasDivider(for: state),
           !(expansion == .downward && !scrubber.isHidden) {
            let leftInset = CapsuleLayout.horizontalInset(for: state)
            let messageHeight = CapsuleLayout.messageLayout(for: state)?.blockHeight ?? 0
            let dividerY: CGFloat
            if expansion == .downward {
                dividerY = CapsuleMetrics.borderWidth + CapsuleMetrics.rowHeight
            } else if state.state == .expandedText || state.state == .expandedDictation {
                let textHeight = state.state == .expandedDictation ? measuredDictationTextHeight(for: state) : CapsuleLayout.expandedTextHeight(for: state)
                dividerY = CapsuleMetrics.borderWidth + textHeight + messageHeight
            } else {
                dividerY = CapsuleMetrics.borderWidth + messageHeight
            }
            palette.divider.nsColor.setFill()
            NSRect(x: CapsuleMetrics.borderWidth + leftInset, y: dividerY, width: max(0, width - 2 * CapsuleMetrics.borderWidth - leftInset), height: CapsuleMetrics.dividerHeight).fill()
        }

        if stateIsDictating {
            palette.red.nsColor.setFill()
            NSRect(x: innerRect.minX, y: innerRect.minY, width: 3, height: innerRect.height).fill()
        }
        if stateIsIdle {
            palette.red.nsColor.setFill()
            NSRect(x: innerRect.minX, y: innerRect.minY + 8, width: 2, height: max(0, innerRect.height - 16)).fill()
            palette.blue.nsColor.setFill()
            NSRect(x: innerRect.maxX - 2, y: innerRect.minY + 8, width: 2, height: max(0, innerRect.height - 16)).fill()
        }
        context.restoreGraphicsState()
    }

    private var stateIsIdle: Bool {
        lastAppliedState?.state == .idle
    }

    private var stateIsExpanded: Bool {
        guard let state = lastAppliedState else { return false }
        return state.state == .expandedText || state.state == .expandedDictation
    }

    private var stateIsDictating: Bool {
        guard let state = lastAppliedState else { return false }
        return state.state == .compactDictation || state.state == .expandedDictation
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        let localPoint: NSPoint
        if let superview {
            localPoint = convert(point, from: superview)
        } else {
            localPoint = convert(point, from: nil)
        }
        if let hit, hit === scrubber || hit.isDescendant(of: scrubber) {
            for control in Self.buttonControls {
                if let button = buttons[control], !button.isHidden, button.frame.contains(localPoint) {
                    return button
                }
            }
        }
        if hit === placeholderLabel {
            return editor.isEditable ? editor : self
        }
        if let field = hit as? NSTextField, !field.isEditable, !field.isSelectable {
            return self
        }
        return hit
    }

    public override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }

    public override func accessibilityChildren() -> [Any]? {
        guard let state = lastAppliedState else { return [] }
        var children: [Any] = []
        if expansion == .downward {
            for control in logicalButtonOrder(for: state) {
                if let button = buttons[control], !button.isHidden {
                    children.append(button)
                }
            }
            if !timerLabel.isHidden {
                children.append(timerLabel)
            }
            if !scrubber.isHidden {
                children.append(scrubber)
            }
            if !editorScrollView.isHidden {
                children.append(editor)
            }
            if !messageLabel.isHidden {
                children.append(messageLabel)
            }
            return children
        }
        if !editorScrollView.isHidden {
            children.append(editor)
        }
        if !messageLabel.isHidden {
            children.append(messageLabel)
        }
        for control in logicalButtonOrder(for: state) {
            if let button = buttons[control], !button.isHidden {
                children.append(button)
            }
        }
        if !timerLabel.isHidden {
            children.append(timerLabel)
        }
        if !scrubber.isHidden {
            children.append(scrubber)
        }
        return children
    }

    public func frame(for control: CapsuleControl) -> CGRect? {
        switch control {
        case .textEditor:
            return editorScrollView.isHidden ? nil : editorScrollView.frame
        case .seek:
            return scrubber.isHidden ? nil : scrubber.frame
        case .microphone, .paste, .speaker, .playPause, .stop, .expandCollapse, .copy, .clear, .retry, .discard:
            guard let button = buttons[control], !button.isHidden else { return nil }
            return button.frame
        case .cancel:
            return nil
        }
    }

    public func view(for control: CapsuleControl) -> NSView? {
        if control == .textEditor { return editor }
        if control == .seek { return scrubber }
        return buttons[control]
    }

    public func focusEditorIfEditable() {
        guard let state = lastAppliedState, CapsuleFocusPolicy.textEditorIsEditable(state) else { return }
        requestEditorFocus()
    }

    private func requestEditorFocus() {
        guard let state = lastAppliedState, CapsuleFocusPolicy.textEditorIsEditable(state) else { return }
        if let panel = window as? CapsulePanel {
            panel.beginInlineEditing()
        } else {
            window?.makeFirstResponder(editor)
        }
    }

    private func handleFollowAlongClick() {
        guard let state = lastAppliedState, isFollowAlong(state) else { return }
        pendingFocusAfterClick = true
        emit(.clickFollowAlongText)
    }

    public func handleKey(_ input: CapsuleKeyInput) -> CapsuleAction? {
        guard let state = lastAppliedState,
              let action = CapsuleKeyRouter.action(for: input, state: state, shortcuts: shortcuts) else {
            return nil
        }
        emit(action)
        return action
    }

    private func buttonPressed(_ control: CapsuleControl) {
        guard let state = lastAppliedState else { return }
        switch control {
        case .microphone:
            emit(.startDictation)
        case .paste:
            guard let mode = CapsulePasteRouting.mode(for: state) else { break }
            emit(mode == .replaceDraft ? .pasteDraft : .pasteAtCursor)
        case .speaker:
            emit(.readAloud)
        case .playPause:
            switch state.state {
            case .compactDictation, .expandedDictation:
                emit(.toggleDictationPause)
            case .compactPlayback:
                emit(.togglePlayback)
            case .expandedText:
                emit(state.phase == .idle ? .readAloud : .togglePlayback)
            case .idle:
                break
            }
        case .stop:
            if state.state == .compactDictation || state.state == .expandedDictation {
                emit(.finishDictation)
            } else {
                emit(.stopPlayback)
            }
        case .expandCollapse:
            if state.state == .expandedText || state.state == .expandedDictation {
                emit(.collapse)
            } else {
                emit(.expand)
            }
        case .copy:
            emit(.copyDraft)
        case .clear:
            emit(.clearDraft)
        case .retry:
            emit(.retryDictation)
        case .discard:
            emit(.discardDictation)
        case .textEditor, .seek, .cancel:
            break
        }
    }

    private func handleMenuCommand(_ command: CapsuleMenuCommand) {
        emit(CapsuleMenu.action(for: command))
    }

    func emit(_ action: CapsuleAction) {
        onAction?(action)
    }

    func recordUserScroll() {
        lastUserScrollTime = clock()
    }

    @objc private func clipBoundsChanged(_ notification: Notification) {
        guard !isApplyingState, !isProgrammaticScroll, !isAutoScrolling else { return }
        guard let state = lastAppliedState, isFollowAlong(state) else { return }
        recordUserScroll()
    }

    public func textDidChange(_ notification: Notification) {
        guard let source = notification.object as? NSTextView, source === editor, !isApplyingState, editor.isEditable else { return }
        sendEditorChange()
    }

    private func sendEditorChange() {
        isUserEditing = true
        let held = heldWords
        let text = held?.inserted(into: editor.string) ?? editor.string
        let selected = editor.selectedRange()
        let range = held?.shifted(selected, in: editor.string.utf16.count) ?? selected
        let clamped = AmapoaniCore.TextRange(location: range.location, length: range.length).clamped(to: text)
        if !placeholderLabel.stringValue.isEmpty {
            placeholderLabel.isHidden = !text.isEmpty
        }
        pendingChangeTexts.append(text)
        emit(.changeDraft(text: text, selection: clamped))
        applyHeldWords()
    }

    public func textViewDidChangeSelection(_ notification: Notification) {
        guard let source = notification.object as? NSTextView, source === editor, !isApplyingState, editor.isEditable else { return }
        guard editor.string == appliedEditorText || isUserEditing else { return }
        if lastAppliedState?.state == .expandedDictation,
           editor.string != pendingChangeTexts.last ?? lastAppliedState?.text { return }
        let range = editor.selectedRange()
        let text = editor.string
        let clamped = AmapoaniCore.TextRange(location: range.location, length: range.length).clamped(to: text)
        emit(.selectDraft(clamped))
    }
}

private struct HeldWords {
    var base: String
    var place: Int
    let text: String
    let offset: Int
    let isFromEnd: Bool

    init?(base: String, place: Int, shown: String, marked: NSRange, arrived: String) {
        let baseText = base as NSString
        let shownText = shown as NSString
        let arrivedText = arrived as NSString
        let count = arrivedText.length - baseText.length
        let replaced = NSRange(location: marked.location, length: baseText.length - shownText.length + marked.length)
        guard count > 0, place <= baseText.length,
              NSMaxRange(marked) <= shownText.length,
              replaced.length >= 0, NSMaxRange(replaced) <= baseText.length else { return nil }
        let composed = shownText.substring(with: marked)
        let words = arrivedText.substring(with: NSRange(location: place, length: count))
        guard (baseText.replacingCharacters(in: replaced, with: composed) as NSString).isEqual(to: shown),
              (baseText.replacingCharacters(in: NSRange(location: place, length: 0), with: words) as NSString).isEqual(to: arrived)
        else { return nil }
        self.base = base
        self.place = place
        text = words
        isFromEnd = place > replaced.location || replaced.length == 0 && place == replaced.location
        offset = isFromEnd ? baseText.length - max(place, NSMaxRange(replaced)) : place
    }

    func location(in length: Int) -> Int {
        isFromEnd ? length - offset : offset
    }

    func inserted(into shown: String) -> String {
        let ns = shown as NSString
        return ns.replacingCharacters(in: NSRange(location: location(in: ns.length), length: 0), with: text)
    }

    func shifted(_ range: NSRange, in length: Int) -> NSRange {
        let place = location(in: length)
        let added = text.utf16.count
        let end = NSMaxRange(range)
        let newStart = range.location >= place ? range.location + added : range.location
        let newEnd = end > place || (range.length == 0 && end == place) ? end + added : end
        return NSRange(location: newStart, length: newEnd - newStart)
    }
}

@MainActor
final class CapsuleMaskView: NSView {
    var fillColor: NSColor = .clear {
        didSet {
            if oldValue != fillColor { needsDisplay = true }
        }
    }
    var clipPath: NSBezierPath? {
        didSet {
            if oldValue != clipPath { needsDisplay = true }
        }
    }

    override var isFlipped: Bool {
        true
    }

    override func draw(_ dirtyRect: NSRect) {
        if let clipPath {
            clipPath.addClip()
        }
        fillColor.setFill()
        bounds.fill()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

@MainActor
final class CapsuleBorderOverlayView: NSView {
    var borderColor: NSColor = .clear {
        didSet {
            if oldValue != borderColor { needsDisplay = true }
        }
    }

    override var isFlipped: Bool {
        true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: CapsuleMetrics.cornerRadius, yRadius: CapsuleMetrics.cornerRadius)
        borderColor.setStroke()
        path.lineWidth = CapsuleMetrics.borderWidth
        path.stroke()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

extension NSBezierPath {
    func translated(byX x: CGFloat, byY y: CGFloat) -> NSBezierPath {
        let copy = self.copy() as! NSBezierPath
        copy.transform(using: AffineTransform(translationByX: x, byY: y))
        return copy
    }
}
