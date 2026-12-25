import AppKit
import AmapoaniCore
import Foundation

@MainActor
public final class SettingsWindowController: NSWindowController, NSTextFieldDelegate, NSWindowDelegate, NSMenuDelegate {
    public let defaults: UserDefaults
    public var callbacks: SettingsCallbacks
    public let labels: SettingsLabels
    public private(set) var currentPage: SettingsPage = .capsule
    public private(set) var viewState: SettingsViewState
    public var appearanceOverride: CapsuleAppearance? {
        didSet {
            guard oldValue != appearanceOverride else { return }
            applyAppearance()
        }
    }

    public var brandIconProvider: ((NSAppearance) -> NSImage?)? {
        didSet { refreshBrandIcon() }
    }

    private var appearanceObservation: NSKeyValueObservation?
    public private(set) var lastSkipListSheet: SkipListSheet?
    public private(set) var lastValidationMessage: String = ""

    let rootView = SettingsSurfaceView()
    let headerView = SettingsSurfaceView()
    let navigation = NSSegmentedControl()
    let headerDivider = SettingsHairlineView()
    let pagesTabView = NSTabView()

    let themePopup = NSPopUpButton()
    let iconPopup = NSPopUpButton()
    let brandIconView = NSImageView()
    let positionPopup = NSPopUpButton()
    let expansionPopup = NSPopUpButton()
    let capsuleSizeSlider = NSSlider()
    let capsuleSizeValueLabel = NSTextField(labelWithString: "")
    let keepLoadedCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    let idleMinutesField = NSTextField(string: "")
    let capsuleValidationLabel = NSTextField(wrappingLabelWithString: "")

    let globalShortcutPopup = NSPopUpButton()
    let microphoneKeyCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    let microphoneKeyStatusLabel = NSTextField(wrappingLabelWithString: "")
    let microphoneKeyActionsStack = NSStackView()
    let microphoneKeyRetryButton = NSButton(title: "", target: nil, action: nil)
    let microphoneKeyHelpButton = NSButton(title: "", target: nil, action: nil)
    let shortcutModifierPopup = NSPopUpButton()
    var shortcutKeyPopups: [CapsuleCommand: NSPopUpButton] = [:]
    let restoreDefaultsButton = NSButton(title: "", target: nil, action: nil)

    let languagePopup = NSPopUpButton()
    let englishVoicePopup = NSPopUpButton()
    let spanishVoicePopup = NSPopUpButton()
    let previewVoicePopup = NSPopUpButton()
    let previewVoiceButton = NSButton(title: "", target: nil, action: nil)
    let voicePreviewLabel = NSTextField(wrappingLabelWithString: "")
    let pausesPopup = NSPopUpButton()
    let speedSlider = NSSlider()
    let speedValueLabel = NSTextField(labelWithString: "")
    let replacementsButton = NSButton(title: "", target: nil, action: nil)
    let skipListButton = NSButton(title: "", target: nil, action: nil)
    let readingMinutesField = NSTextField(string: "")
    let dictationMinutesField = NSTextField(string: "")
    let speechValidationLabel = NSTextField(wrappingLabelWithString: "")

    let modelsStatusLabel = NSTextField(wrappingLabelWithString: "")
    let sharedFolderPathLabel = NSTextField(wrappingLabelWithString: "")
    let chooseFolderButton = NSButton(title: "", target: nil, action: nil)
    let searchPathsStack = NSStackView()
    let addSearchLocationButton = NSButton(title: "", target: nil, action: nil)
    var modelCards: [SettingsModelID: ModelCardViews] = [:]

    let accessibilityStatusLabel = NSTextField(wrappingLabelWithString: "")
    let allowAccessibilityButton = NSButton(title: "", target: nil, action: nil)
    let clipboardStatusLabel = NSTextField(wrappingLabelWithString: "")
    let clipboardCaptionLabel = NSTextField(wrappingLabelWithString: "")
    let clipboardButton = NSButton(title: "", target: nil, action: nil)
    let clipboardRowView = NSView()
    let revealAppButton = NSButton(title: "", target: nil, action: nil)
    let microphoneCheckButton = NSButton(title: "", target: nil, action: nil)
    let microphoneCheckLabel = NSTextField(wrappingLabelWithString: "")

    private var sectionLabels: [NSTextField] = []
    private var primaryLabels: [NSTextField] = []
    private var secondaryLabels: [NSTextField] = []
    private var cardViews: [SettingsSurfaceView] = []
    private var searchPathRows: [(card: SettingsSurfaceView, label: NSTextField)] = []
    private var pageScrollViews: [SettingsPage: SettingsScrollView] = [:]
    private var pageFirstResponders: [SettingsPage: [NSView]] = [:]
    private var builtPages: Set<SettingsPage> = []
    private var isRefreshing = false
    private var searchPathRemoveTargets: [String] = []

    struct ModelCardViews {
        let card: SettingsSurfaceView
        let titleLabel: NSTextField
        let subtitleLabel: NSTextField
        let badge: SettingsBadgeLabel
        let sizeLabel: NSTextField
        let progressBar: NSProgressIndicator
        let detailLabel: NSTextField
        let primaryButton: NSButton
        let secondaryButton: NSButton
        let removeButton: NSButton
    }

    public struct SkipListSheet {
        public let alert: NSAlert
        public let charactersField: NSTextField
        public let termsView: NSTextView
    }

    public init(
        defaults: UserDefaults = .standard,
        initialPage: SettingsPage = .capsule,
        initialState: SettingsViewState = SettingsViewState(),
        callbacks: SettingsCallbacks = SettingsCallbacks(),
        labels: SettingsLabels = .english,
        appearanceOverride: CapsuleAppearance? = nil
    ) {
        self.defaults = defaults
        self.currentPage = initialPage
        self.viewState = initialState
        self.callbacks = callbacks
        self.labels = labels
        self.appearanceOverride = appearanceOverride
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: SettingsStyle.defaultWindowSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = labels.windowTitle
        window.subtitle = initialState.subtitle ?? ""
        window.minSize = SettingsStyle.minimumWindowSize
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        buildWindowContent(initialPage: initialPage)
        selectPage(initialPage)
        applyAppearance()
        appearanceObservation = window.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, self.appearanceOverride == nil else { return }
                self.applyAppearance()
            }
        }
    }

    public required init?(coder: NSCoder) {
        nil
    }

    public var currentAppearance: CapsuleAppearance {
        if let appearanceOverride {
            return appearanceOverride
        }
        let appearance = window?.effectiveAppearance ?? NSApp.effectiveAppearance
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return CapsuleAppearance.system(isDark: isDark)
    }

    public var currentPalette: CapsulePalette {
        CapsulePalette.palette(for: currentAppearance)
    }

    public func show(openModels: Bool = false) {
        if openModels {
            selectPage(.models)
        }
        refreshPreferences()
        applyAppearance()
        if let screen = window?.screen ?? NSScreen.main {
            let maxHeight = max(SettingsStyle.minimumWindowSize.height, screen.visibleFrame.height - 60)
            let size = NSSize(
                width: SettingsStyle.defaultWindowSize.width,
                height: min(SettingsStyle.defaultWindowSize.height, maxHeight)
            )
            window?.setContentSize(size)
        }
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    public func selectPage(_ page: SettingsPage) {
        ensurePageBuilt(page)
        currentPage = page
        guard let index = SettingsPage.allCases.firstIndex(of: page) else { return }
        navigation.selectedSegment = SettingsFormatting.clampedIndex(index, count: navigation.segmentCount)
        if pagesTabView.numberOfTabViewItems > index {
            pagesTabView.selectTabViewItem(at: index)
        }
        configureKeyViewLoop(for: page)
        if let first = pageFirstResponders[page]?.first {
            window?.initialFirstResponder = first
        }
    }

    public func updateState(_ state: SettingsViewState) {
        viewState = state
        window?.subtitle = state.subtitle ?? ""
        if builtPages.contains(.shortcuts) {
            updateMicrophoneKeyStatus(state.microphoneKey)
        }
        if builtPages.contains(.speech) {
            updateVoicePreview(state.voicePreview)
        }
        if builtPages.contains(.models) {
            updateModels(state.models, allowChanges: state.allowModelChanges)
        }
        if builtPages.contains(.access) {
            updateAccess(state.access)
        }
        applyAppearance()
    }

    public func refreshBrandIcon() {
        guard let appearance = NSAppearance(named: currentAppearance.isDark ? .darkAqua : .aqua) else { return }
        let image = brandIconProvider?(appearance)
        brandIconView.image = image
        brandIconView.isHidden = image == nil
    }

    public func updateMicrophoneKeyStatus(_ status: SettingsMicrophoneKeyState) {
        viewState.microphoneKey = status
        guard builtPages.contains(.shortcuts) else { return }
        let prefs = Preferences(defaults: defaults)
        microphoneKeyCheckbox.state = prefs.microphoneKeyShortcut ? .on : .off
        microphoneKeyCheckbox.isEnabled = status != .checking
        microphoneKeyActionsStack.isHidden = !status.showsActions
        switch status {
        case .off:
            microphoneKeyStatusLabel.stringValue = "Use the built-in microphone key while Amapoani is running."
        case .checking:
            microphoneKeyStatusLabel.stringValue = "Setting up the microphone key…"
        case .active:
            microphoneKeyStatusLabel.stringValue = "Ready. Press the microphone key by itself."
        case .conflict(let message), .problem(let message):
            microphoneKeyStatusLabel.stringValue = message
        }
    }

    public func refreshPreferences() {
        isRefreshing = true
        defer { isRefreshing = false }
        let prefs = Preferences(defaults: defaults)
        if builtPages.contains(.capsule) {
            safeSelect(index: prefs.appearance.rawValue, in: themePopup)
            safeSelect(index: prefs.iconStyle.rawValue, in: iconPopup)
            safeSelect(index: prefs.capsulePosition.rawValue, in: positionPopup)
            safeSelect(index: CapsuleExpansion.allCases.firstIndex(of: prefs.capsuleExpansion) ?? 0, in: expansionPopup)
            capsuleSizeSlider.doubleValue = Double(prefs.capsuleSizePercent)
            updateCapsuleSizeLabel()
            keepLoadedCheckbox.state = prefs.keepLoaded ? .on : .off
            idleMinutesField.stringValue = String(prefs.idleMinutes)
            setValidation("", for: capsuleValidationLabel)
        }
        if builtPages.contains(.shortcuts) {
            safeSelect(index: prefs.shortcut.rawValue, in: globalShortcutPopup)
            microphoneKeyCheckbox.state = prefs.microphoneKeyShortcut ? .on : .off
            refreshShortcuts()
        }
        if builtPages.contains(.speech) {
            safeSelect(index: Int(prefs.speechLanguage.rawValue), in: languagePopup)
            selectVoice(prefs.readingVoice, in: englishVoicePopup, fallbackLanguage: .english)
            selectVoice(prefs.spanishReadingVoice, in: spanishVoicePopup, fallbackLanguage: .spanish)
            if let selected = voiceChoice(in: previewVoicePopup) {
                selectVoice(selected, in: previewVoicePopup, fallbackLanguage: nil)
            } else {
                selectVoice(prefs.readingVoice, in: previewVoicePopup, fallbackLanguage: nil)
            }
            safeSelect(index: prefs.readingPauses.rawValue, in: pausesPopup)
            speedSlider.doubleValue = Double(prefs.readingSpeedPercent)
            updateSpeedLabel()
            readingMinutesField.stringValue = String(prefs.readingMinutes)
            dictationMinutesField.stringValue = String(prefs.dictationMinutes)
            setValidation("", for: speechValidationLabel)
        }
    }

    public func removalConfirmation(for id: SettingsModelID) -> SettingsRemovalPrompt {
        SettingsRemovalPrompt.make(for: viewState.models.row(for: id))
    }

    public func makeSkipListSheet() -> SkipListSheet {
        let rules = ReadingFilter.settings(in: defaults)
        let characters = NSTextField(string: rules.characters)
        characters.placeholderString = "For example: • # ★"
        characters.setAccessibilityLabel("Characters to skip")
        characters.translatesAutoresizingMaskIntoConstraints = false
        let scroll = NSTextView.scrollableTextView()
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let termsView = (scroll.documentView as? NSTextView) ?? NSTextView()
        termsView.string = rules.terms
        termsView.font = .systemFont(ofSize: NSFont.systemFontSize)
        termsView.isRichText = false
        termsView.isAutomaticQuoteSubstitutionEnabled = false
        termsView.isAutomaticDashSubstitutionEnabled = false
        termsView.isAutomaticTextReplacementEnabled = false
        termsView.setAccessibilityLabel("Words and phrases to skip")
        let charactersTitle = NSTextField(labelWithString: "Characters to skip")
        let termsTitle = NSTextField(labelWithString: "Words and phrases to skip (one per line)")
        let stack = NSStackView(views: [charactersTitle, characters, termsTitle, scroll])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.setCustomSpacing(12, after: characters)
        NSLayoutConstraint.activate([
            characters.widthAnchor.constraint(equalToConstant: 360),
            scroll.widthAnchor.constraint(equalTo: characters.widthAnchor),
            scroll.heightAnchor.constraint(equalToConstant: 96),
        ])
        stack.frame.size = stack.fittingSize
        let alert = NSAlert()
        alert.messageText = "Skip text when reading aloud"
        alert.informativeText = "Characters are skipped anywhere. Words and phrases match whole words, ignoring case."
        alert.accessoryView = stack
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.layout()
        alert.window.initialFirstResponder = characters
        let sheet = SkipListSheet(alert: alert, charactersField: characters, termsView: termsView)
        lastSkipListSheet = sheet
        return sheet
    }

    public func saveSkipList(characters: String, terms: String) {
        let current = ReadingFilter.settings(in: defaults)
        guard current.characters != characters || current.terms != terms else { return }
        ReadingFilter.save(characters: characters, terms: terms, in: defaults)
        emitChange(.skipList)
    }

    public func makeReplacementsSheet() -> (alert: NSAlert, editor: DictationReplacementEditor) {
        let editor = DictationReplacementEditor(pairs: DictationReplacements.load(from: defaults).pairs)
        let alert = NSAlert()
        alert.messageText = "Replace words when dictating"
        alert.informativeText = "Whole words or phrases, ignoring case. Only words you dictate are replaced, never text you type. Rows with an empty side are not saved."
        alert.accessoryView = editor
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.layout()
        alert.window.initialFirstResponder = editor.rows.first?.sayField
        return (alert, editor)
    }

    public func saveReplacements(_ pairs: [DictationReplacement]) {
        let updated = DictationReplacements(pairs)
        guard updated != DictationReplacements.load(from: defaults) else { return }
        updated.save(to: defaults)
        emitChange(.preferences)
    }

    public func interactiveControls(on page: SettingsPage) -> [NSView] {
        pageFirstResponders[page] ?? []
    }

    public func allPageViews(for page: SettingsPage) -> NSView? {
        pageScrollViews[page]
    }

    public func applyAppearance() {
        let pinned = appearanceOverride.flatMap { NSAppearance(named: $0.isDark ? .darkAqua : .aqua) }
        window?.appearance = pinned
        rootView.appearance = pinned
        let appearance = currentAppearance
        let palette = CapsulePalette.palette(for: appearance)
        rootView.fillColor = SettingsStyle.windowBackground(for: palette)
        headerView.fillColor = SettingsStyle.windowBackground(for: palette)
        headerDivider.lineColor = palette.divider.nsColor
        for label in sectionLabels {
            label.textColor = palette.foreground.nsColor
        }
        for label in primaryLabels {
            label.textColor = palette.foreground.nsColor
        }
        for label in secondaryLabels {
            label.textColor = palette.mutedForeground.nsColor
        }
        for card in cardViews {
            card.fillColor = SettingsStyle.cardBackground(for: palette)
            card.strokeColor = palette.divider.nsColor
        }
        for row in searchPathRows {
            row.card.fillColor = SettingsStyle.cardBackground(for: palette)
            row.card.strokeColor = palette.divider.nsColor
            row.label.textColor = palette.mutedForeground.nsColor
        }
        for id in SettingsModelID.allCases {
            guard let views = modelCards[id] else { continue }
            let row = viewState.models.row(for: id)
            let colors = SettingsStyle.badgeColors(for: row.status, palette: palette)
            views.badge.update(
                text: SettingsFormatting.modelStatusText(row.status),
                textColor: colors.text,
                fillColor: colors.fill
            )
            views.titleLabel.textColor = palette.foreground.nsColor
            views.subtitleLabel.textColor = palette.mutedForeground.nsColor
            views.sizeLabel.textColor = palette.mutedForeground.nsColor
            if case .failed = row.status {
                views.detailLabel.textColor = palette.red.nsColor
            } else {
                views.detailLabel.textColor = palette.mutedForeground.nsColor
            }
        }
        capsuleValidationLabel.textColor = palette.red.nsColor
        speechValidationLabel.textColor = palette.red.nsColor
        modelsStatusLabel.textColor = palette.mutedForeground.nsColor
        refreshBrandIcon()
        rootView.needsDisplay = true
    }

    public func controlTextDidEndEditing(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        handleDurationChange(field)
    }

    public func menuWillOpen(_ menu: NSMenu) {
        callbacks.onShortcutChoice?(true)
    }

    public func menuDidClose(_ menu: NSMenu) {
        callbacks.onShortcutChoice?(false)
    }

    public func windowWillClose(_ notification: Notification) {
        callbacks.onStopVoicePreview?()
        if viewState.access.isMicrophoneCheckRunning {
            callbacks.onCancelMicrophoneCheck?()
        }
    }

    public func windowDidBecomeKey(_ notification: Notification) {
        refreshPreferences()
    }

    private func buildWindowContent(initialPage: SettingsPage) {
        rootView.translatesAutoresizingMaskIntoConstraints = false
        rootView.fillColor = SettingsStyle.windowBackground(for: currentPalette)
        window?.contentView = rootView

        headerView.translatesAutoresizingMaskIntoConstraints = false
        headerDivider.translatesAutoresizingMaskIntoConstraints = false
        pagesTabView.tabViewType = .noTabsNoBorder
        pagesTabView.translatesAutoresizingMaskIntoConstraints = false

        navigation.segmentCount = SettingsPage.allCases.count
        for (index, page) in SettingsPage.allCases.enumerated() {
            let title = labels.pageTitles[page] ?? page.title
            navigation.setLabel(title, forSegment: index)
            let placeholder = NSTabViewItem(identifier: page.rawValue)
            placeholder.label = title
            placeholder.view = NSView()
            pagesTabView.addTabViewItem(placeholder)
        }
        navigation.trackingMode = .selectOne
        navigation.segmentStyle = .rounded
        navigation.selectedSegment = 0
        navigation.target = self
        navigation.action = #selector(navigationChanged(_:))
        navigation.setAccessibilityLabel("Settings sections")
        navigation.translatesAutoresizingMaskIntoConstraints = false

        headerView.addSubview(navigation)
        rootView.addSubview(headerView)
        rootView.addSubview(headerDivider)
        rootView.addSubview(pagesTabView)

        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: rootView.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            navigation.topAnchor.constraint(equalTo: headerView.topAnchor, constant: 14),
            navigation.bottomAnchor.constraint(equalTo: headerView.bottomAnchor, constant: -14),
            navigation.centerXAnchor.constraint(equalTo: headerView.centerXAnchor),
            navigation.leadingAnchor.constraint(greaterThanOrEqualTo: headerView.leadingAnchor, constant: 16),
            navigation.trailingAnchor.constraint(lessThanOrEqualTo: headerView.trailingAnchor, constant: -16),

            headerDivider.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            headerDivider.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            headerDivider.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            headerDivider.heightAnchor.constraint(equalToConstant: 1),

            pagesTabView.topAnchor.constraint(equalTo: headerDivider.bottomAnchor),
            pagesTabView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            pagesTabView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            pagesTabView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
        ])

        ensurePageBuilt(initialPage)
    }

    private func ensurePageBuilt(_ page: SettingsPage) {
        guard !builtPages.contains(page) else { return }
        builtPages.insert(page)
        switch page {
        case .capsule:
            buildCapsulePage()
            refreshPreferences()
        case .shortcuts:
            buildShortcutsPage()
            refreshPreferences()
            updateMicrophoneKeyStatus(viewState.microphoneKey)
        case .speech:
            buildSpeechPage()
            refreshPreferences()
            updateVoicePreview(viewState.voicePreview)
        case .models:
            buildModelsPage()
            updateModels(viewState.models, allowChanges: viewState.allowModelChanges)
        case .access:
            buildAccessPage()
            updateAccess(viewState.access)
        }
        applyAppearance()
    }

    private func buildPageStack(for page: SettingsPage) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = SettingsStyle.rowSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        let host = SettingsFlippedView()
        host.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(stack)

        let scroll = SettingsScrollView()
        scroll.documentView = host
        pageScrollViews[page] = scroll

        NSLayoutConstraint.activate([
            host.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            host.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            host.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            stack.topAnchor.constraint(equalTo: host.topAnchor, constant: SettingsStyle.pageTopInset),
            stack.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: SettingsStyle.pageHorizontalInset),
            stack.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -SettingsStyle.pageHorizontalInset),
            stack.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -SettingsStyle.pageBottomInset),
        ])

        if let index = SettingsPage.allCases.firstIndex(of: page), index < pagesTabView.numberOfTabViewItems {
            pagesTabView.tabViewItem(at: index).view = scroll
        }
        return stack
    }

    private func addSection(_ title: String, to stack: NSStackView, first: Bool = false) {
        if !first, let last = stack.arrangedSubviews.last {
            stack.setCustomSpacing(SettingsStyle.sectionSpacing, after: last)
        }
        let field = NSTextField(wrappingLabelWithString: title)
        field.font = SettingsStyle.sectionTitleFont()
        field.setAccessibilityRole(.staticText)
        field.setAccessibilityLabel(title)
        sectionLabels.append(field)
        stack.addArrangedSubview(field)
        field.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor).isActive = true
        stack.setCustomSpacing(4, after: field)
    }

    private func addRow(_ title: String, control: NSView, to stack: NSStackView) {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        let label = NSTextField(wrappingLabelWithString: title)
        label.font = SettingsStyle.labelFont()
        label.lineBreakMode = .byWordWrapping
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        label.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        primaryLabels.append(label)

        control.translatesAutoresizingMaskIntoConstraints = false
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        row.addSubview(label)
        row.addSubview(control)

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            label.widthAnchor.constraint(equalToConstant: SettingsStyle.labelColumnWidth),
            label.topAnchor.constraint(greaterThanOrEqualTo: row.topAnchor),
            label.bottomAnchor.constraint(lessThanOrEqualTo: row.bottomAnchor),
            label.centerYAnchor.constraint(equalTo: row.centerYAnchor),

            control.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 12),
            control.trailingAnchor.constraint(lessThanOrEqualTo: row.trailingAnchor),
            control.topAnchor.constraint(greaterThanOrEqualTo: row.topAnchor),
            control.bottomAnchor.constraint(lessThanOrEqualTo: row.bottomAnchor),
            control.centerYAnchor.constraint(equalTo: row.centerYAnchor),

            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 24),
        ])

        stack.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    private func configureValidationLabel(_ label: NSTextField) {
        label.font = SettingsStyle.secondaryFont()
        label.isHidden = true
        label.setAccessibilityLabel("Validation message")
        label.setContentCompressionResistancePriority(.required, for: .vertical)
    }

    private func buildCapsulePage() {
        let stack = buildPageStack(for: .capsule)
        addSection(labels.sectionAppearance, to: stack, first: true)

        configurePopup(
            themePopup,
            items: AppearancePreference.allCases.map(SettingsFormatting.appearanceLabel),
            accessibilityLabel: labels.theme,
            action: #selector(themeChanged(_:))
        )
        addRow(labels.theme, control: themePopup, to: stack)

        configurePopup(
            iconPopup,
            items: IconStyle.allCases.map(SettingsFormatting.iconStyleLabel),
            accessibilityLabel: labels.appIcon,
            action: #selector(iconStyleChanged(_:))
        )
        iconPopup.toolTip = "Automatic uses Blue in light appearance and Red in dark appearance, and keeps the menu-bar icon in the system color. Blue and Red color the menu-bar icon too."
        brandIconView.imageScaling = .scaleProportionallyUpOrDown
        brandIconView.setAccessibilityLabel("Current app icon")
        brandIconView.widthAnchor.constraint(equalToConstant: 32).isActive = true
        brandIconView.heightAnchor.constraint(equalToConstant: 32).isActive = true
        let iconStack = NSStackView(views: [iconPopup, brandIconView])
        iconStack.orientation = .horizontal
        iconStack.spacing = 10
        addRow(labels.appIcon, control: iconStack, to: stack)

        capsuleSizeSlider.minValue = Double(Preferences.capsuleSizeRange.lowerBound)
        capsuleSizeSlider.maxValue = Double(Preferences.capsuleSizeRange.upperBound)
        capsuleSizeSlider.isContinuous = true
        capsuleSizeSlider.target = self
        capsuleSizeSlider.action = #selector(capsuleSizeChanged(_:))
        capsuleSizeSlider.setAccessibilityLabel(labels.capsuleSize)
        capsuleSizeSlider.widthAnchor.constraint(equalToConstant: 170).isActive = true
        capsuleSizeValueLabel.font = SettingsStyle.labelFont()
        capsuleSizeValueLabel.widthAnchor.constraint(equalToConstant: 52).isActive = true
        primaryLabels.append(capsuleSizeValueLabel)
        let sizeStack = NSStackView(views: [capsuleSizeSlider, capsuleSizeValueLabel])
        sizeStack.orientation = .horizontal
        sizeStack.spacing = 10
        addRow(labels.capsuleSize, control: sizeStack, to: stack)

        addSection(labels.sectionPlacement, to: stack)
        configurePopup(
            positionPopup,
            items: CapsulePosition.allCases.map(\.label),
            accessibilityLabel: labels.startingPosition,
            action: #selector(positionChanged(_:))
        )
        positionPopup.toolTip = "Choose where the capsule starts. Drag it to move it anywhere."
        addRow(labels.startingPosition, control: positionPopup, to: stack)

        configurePopup(
            expansionPopup,
            items: CapsuleExpansion.allCases.map(SettingsFormatting.expansionLabel),
            accessibilityLabel: labels.preferredExpansion,
            action: #selector(expansionChanged(_:))
        )
        expansionPopup.toolTip = "Automatic opens where there is room. Upward and Downward always open that way."
        addRow(labels.preferredExpansion, control: expansionPopup, to: stack)

        addSection(labels.sectionMemory, to: stack)
        keepLoadedCheckbox.title = labels.keepModelsLoaded
        keepLoadedCheckbox.target = self
        keepLoadedCheckbox.action = #selector(keepLoadedChanged(_:))
        keepLoadedCheckbox.setAccessibilityLabel(labels.keepModelsLoaded)
        keepLoadedCheckbox.lineBreakMode = .byWordWrapping
        stack.addArrangedSubview(keepLoadedCheckbox)
        keepLoadedCheckbox.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor).isActive = true

        let idleControl = buildDurationControl(
            field: idleMinutesField,
            identifier: PreferenceKey.idleMinutes,
            accessibilityLabel: "Idle timeout in minutes"
        )
        addRow(labels.unloadAfter, control: idleControl, to: stack)

        configureValidationLabel(capsuleValidationLabel)
        stack.addArrangedSubview(capsuleValidationLabel)
        capsuleValidationLabel.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor).isActive = true

        pageFirstResponders[.capsule] = [
            themePopup, iconPopup, capsuleSizeSlider, positionPopup, expansionPopup, keepLoadedCheckbox, idleMinutesField,
        ]
    }

    private func buildShortcutsPage() {
        let stack = buildPageStack(for: .shortcuts)
        addSection(labels.sectionShowCapsule, to: stack, first: true)

        configurePopup(
            globalShortcutPopup,
            items: CapsuleShortcuts.summonOptions,
            accessibilityLabel: labels.globalShortcut,
            action: #selector(globalShortcutChanged(_:))
        )
        addRow(labels.globalShortcut, control: globalShortcutPopup, to: stack)

        microphoneKeyCheckbox.title = labels.microphoneKeyTitle
        microphoneKeyCheckbox.target = self
        microphoneKeyCheckbox.action = #selector(microphoneKeyToggled(_:))
        microphoneKeyCheckbox.setAccessibilityLabel(labels.microphoneKeyTitle)
        stack.addArrangedSubview(microphoneKeyCheckbox)
        microphoneKeyCheckbox.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor).isActive = true

        microphoneKeyStatusLabel.font = SettingsStyle.secondaryFont()
        microphoneKeyStatusLabel.setAccessibilityLabel("Microphone key status")
        microphoneKeyStatusLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        secondaryLabels.append(microphoneKeyStatusLabel)
        stack.addArrangedSubview(microphoneKeyStatusLabel)
        microphoneKeyStatusLabel.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor).isActive = true

        microphoneKeyRetryButton.title = labels.tryAgain
        microphoneKeyRetryButton.bezelStyle = .rounded
        microphoneKeyRetryButton.target = self
        microphoneKeyRetryButton.action = #selector(retryMicrophoneKey(_:))
        microphoneKeyRetryButton.setAccessibilityLabel(labels.tryAgain)

        microphoneKeyHelpButton.title = labels.setupHelp
        microphoneKeyHelpButton.bezelStyle = .rounded
        microphoneKeyHelpButton.target = self
        microphoneKeyHelpButton.action = #selector(openMicrophoneKeyHelp(_:))
        microphoneKeyHelpButton.setAccessibilityLabel(labels.setupHelp)

        microphoneKeyActionsStack.orientation = .horizontal
        microphoneKeyActionsStack.spacing = 8
        microphoneKeyActionsStack.addArrangedSubview(microphoneKeyRetryButton)
        microphoneKeyActionsStack.addArrangedSubview(microphoneKeyHelpButton)
        microphoneKeyActionsStack.isHidden = true
        stack.addArrangedSubview(microphoneKeyActionsStack)

        addSection(labels.sectionCapsuleFocus, to: stack)
        configurePopup(
            shortcutModifierPopup,
            items: CapsuleModifier.allCases.map(\.title),
            accessibilityLabel: "Capsule modifier",
            action: #selector(shortcutModifierChanged(_:))
        )
        shortcutModifierPopup.menu?.delegate = self
        addRow(labels.modifierForActions, control: shortcutModifierPopup, to: stack)

        var responders: [NSView] = [
            globalShortcutPopup,
            microphoneKeyCheckbox,
            microphoneKeyRetryButton,
            microphoneKeyHelpButton,
            shortcutModifierPopup,
        ]
        for command in CapsuleCommand.allCases {
            let picker = NSPopUpButton()
            picker.autoenablesItems = false
            picker.addItems(withTitles: CapsuleShortcuts.keys.map { $0.uppercased() })
            picker.identifier = NSUserInterfaceItemIdentifier(command.rawValue)
            picker.setAccessibilityLabel(command.label + " shortcut")
            picker.target = self
            picker.action = #selector(shortcutKeyChanged(_:))
            picker.menu?.delegate = self
            shortcutKeyPopups[command] = picker
            addRow(command.label, control: picker, to: stack)
            responders.append(picker)
        }

        restoreDefaultsButton.title = labels.restoreDefaults
        restoreDefaultsButton.bezelStyle = .rounded
        restoreDefaultsButton.target = self
        restoreDefaultsButton.action = #selector(restoreDefaultsClicked(_:))
        restoreDefaultsButton.setAccessibilityLabel(labels.restoreDefaults)
        stack.setCustomSpacing(14, after: stack.arrangedSubviews.last ?? restoreDefaultsButton)
        stack.addArrangedSubview(restoreDefaultsButton)
        responders.append(restoreDefaultsButton)

        pageFirstResponders[.shortcuts] = responders
    }

    private func buildSpeechPage() {
        let stack = buildPageStack(for: .speech)
        addSection(labels.sectionLanguage, to: stack, first: true)

        configurePopup(
            languagePopup,
            items: SpeechLanguage.allCases.map(\.label),
            accessibilityLabel: labels.speechLanguage,
            action: #selector(languageChanged(_:))
        )
        languagePopup.toolTip = "Language for reading and dictation. Automatic detects English and Spanish for reading, and uses Parakeet Ultra for dictation."
        addRow(labels.speechLanguage, control: languagePopup, to: stack)

        addSection(labels.sectionWords, to: stack)
        replacementsButton.title = labels.editReplacements
        replacementsButton.bezelStyle = .rounded
        replacementsButton.target = self
        replacementsButton.action = #selector(editReplacementsClicked(_:))
        replacementsButton.setAccessibilityLabel(labels.editReplacements)
        addRow(labels.replaceWords, control: replacementsButton, to: stack)

        skipListButton.title = labels.editSkipList
        skipListButton.bezelStyle = .rounded
        skipListButton.target = self
        skipListButton.action = #selector(editSkipListClicked(_:))
        skipListButton.setAccessibilityLabel(labels.editSkipList)
        addRow(labels.skipText, control: skipListButton, to: stack)

        addSection(labels.sectionReading, to: stack)
        configureVoicePopup(
            englishVoicePopup,
            language: .english,
            accessibilityLabel: labels.englishVoice,
            action: #selector(englishVoiceChanged(_:))
        )
        addRow(labels.englishVoice, control: englishVoicePopup, to: stack)

        configureVoicePopup(
            spanishVoicePopup,
            language: .spanish,
            accessibilityLabel: labels.spanishVoice,
            action: #selector(spanishVoiceChanged(_:))
        )
        addRow(labels.spanishVoice, control: spanishVoicePopup, to: stack)

        configureVoicePopup(
            previewVoicePopup,
            language: nil,
            accessibilityLabel: "Voice sample selection",
            action: #selector(previewSelectionChanged(_:))
        )
        previewVoiceButton.title = labels.preview
        previewVoiceButton.bezelStyle = .rounded
        previewVoiceButton.target = self
        previewVoiceButton.action = #selector(previewVoiceClicked(_:))
        previewVoiceButton.setAccessibilityLabel("Preview voice sample")
        let previewStack = NSStackView(views: [previewVoicePopup, previewVoiceButton])
        previewStack.orientation = .horizontal
        previewStack.spacing = 8
        addRow(labels.voiceLibrary, control: previewStack, to: stack)

        voicePreviewLabel.font = SettingsStyle.secondaryFont()
        voicePreviewLabel.isHidden = true
        voicePreviewLabel.setAccessibilityLabel("Voice preview status")
        voicePreviewLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        secondaryLabels.append(voicePreviewLabel)
        stack.addArrangedSubview(voicePreviewLabel)
        voicePreviewLabel.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor).isActive = true

        configurePopup(
            pausesPopup,
            items: ReadingPauseStyle.allCases.map(SettingsFormatting.pauseStyleLabel),
            accessibilityLabel: "Reading pauses",
            action: #selector(pausesChanged(_:))
        )
        addRow(labels.pauses, control: pausesPopup, to: stack)

        speedSlider.minValue = Double(Preferences.readingSpeedRange.lowerBound)
        speedSlider.maxValue = Double(Preferences.readingSpeedRange.upperBound)
        speedSlider.target = self
        speedSlider.action = #selector(speedChanged(_:))
        speedSlider.setAccessibilityLabel("Reading speed")
        speedSlider.widthAnchor.constraint(equalToConstant: 170).isActive = true
        speedValueLabel.font = SettingsStyle.labelFont()
        speedValueLabel.widthAnchor.constraint(equalToConstant: 52).isActive = true
        primaryLabels.append(speedValueLabel)
        let speedStack = NSStackView(views: [speedSlider, speedValueLabel])
        speedStack.orientation = .horizontal
        speedStack.spacing = 10
        addRow(labels.speed, control: speedStack, to: stack)

        addSection(labels.sectionSessionLimits, to: stack)
        let readingControl = buildDurationControl(
            field: readingMinutesField,
            identifier: PreferenceKey.readingMinutes,
            accessibilityLabel: "Maximum reading in minutes"
        )
        addRow(labels.maximumReading, control: readingControl, to: stack)

        let dictationControl = buildDurationControl(
            field: dictationMinutesField,
            identifier: PreferenceKey.dictationMinutes,
            accessibilityLabel: "Maximum dictation in minutes"
        )
        addRow(labels.maximumDictation, control: dictationControl, to: stack)

        configureValidationLabel(speechValidationLabel)
        stack.addArrangedSubview(speechValidationLabel)
        speechValidationLabel.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor).isActive = true

        pageFirstResponders[.speech] = [
            languagePopup,
            replacementsButton,
            skipListButton,
            englishVoicePopup,
            spanishVoicePopup,
            previewVoicePopup,
            previewVoiceButton,
            pausesPopup,
            speedSlider,
            readingMinutesField,
            dictationMinutesField,
        ]
    }

    private func buildModelsPage() {
        let stack = buildPageStack(for: .models)
        addSection(labels.sectionSpeechSetup, to: stack, first: true)

        var responders: [NSView] = []
        for id in SettingsModelID.allCases {
            let views = buildModelCard(for: id)
            modelCards[id] = views
            cardViews.append(views.card)
            stack.addArrangedSubview(views.card)
            views.card.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            responders.append(views.primaryButton)
            responders.append(views.secondaryButton)
            responders.append(views.removeButton)
        }

        modelsStatusLabel.font = SettingsStyle.secondaryFont()
        modelsStatusLabel.isHidden = true
        modelsStatusLabel.setAccessibilityLabel("Model library status")
        modelsStatusLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        secondaryLabels.append(modelsStatusLabel)
        stack.addArrangedSubview(modelsStatusLabel)
        modelsStatusLabel.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor).isActive = true

        addSection(labels.sectionManageModels, to: stack)
        let sharedTitle = NSTextField(wrappingLabelWithString: labels.sharedFolder)
        sharedTitle.font = SettingsStyle.labelFont()
        primaryLabels.append(sharedTitle)
        stack.addArrangedSubview(sharedTitle)
        sharedTitle.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor).isActive = true

        let sharedCard = SettingsSurfaceView()
        sharedCard.cornerRadius = 5
        sharedCard.borderWidth = 1
        sharedCard.translatesAutoresizingMaskIntoConstraints = false
        cardViews.append(sharedCard)

        sharedFolderPathLabel.font = SettingsStyle.monospaceFont()
        sharedFolderPathLabel.lineBreakMode = .byTruncatingMiddle
        sharedFolderPathLabel.setAccessibilityLabel("Shared model folder path")
        sharedFolderPathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        secondaryLabels.append(sharedFolderPathLabel)

        chooseFolderButton.title = labels.chooseFolder
        chooseFolderButton.bezelStyle = .rounded
        chooseFolderButton.controlSize = .small
        chooseFolderButton.target = self
        chooseFolderButton.action = #selector(chooseFolderClicked(_:))
        chooseFolderButton.setAccessibilityLabel(labels.chooseFolder)

        sharedFolderPathLabel.translatesAutoresizingMaskIntoConstraints = false
        chooseFolderButton.translatesAutoresizingMaskIntoConstraints = false
        chooseFolderButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        sharedCard.addSubview(sharedFolderPathLabel)
        sharedCard.addSubview(chooseFolderButton)
        NSLayoutConstraint.activate([
            sharedFolderPathLabel.leadingAnchor.constraint(equalTo: sharedCard.leadingAnchor, constant: 10),
            sharedFolderPathLabel.centerYAnchor.constraint(equalTo: sharedCard.centerYAnchor),
            sharedFolderPathLabel.trailingAnchor.constraint(lessThanOrEqualTo: chooseFolderButton.leadingAnchor, constant: -10),
            chooseFolderButton.trailingAnchor.constraint(equalTo: sharedCard.trailingAnchor, constant: -8),
            chooseFolderButton.topAnchor.constraint(equalTo: sharedCard.topAnchor, constant: 5),
            chooseFolderButton.bottomAnchor.constraint(equalTo: sharedCard.bottomAnchor, constant: -5),
        ])
        stack.addArrangedSubview(sharedCard)
        sharedCard.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        responders.append(chooseFolderButton)

        let searchTitle = NSTextField(wrappingLabelWithString: labels.searchLocations)
        searchTitle.font = SettingsStyle.labelFont()
        primaryLabels.append(searchTitle)
        stack.addArrangedSubview(searchTitle)
        searchTitle.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor).isActive = true

        searchPathsStack.orientation = .vertical
        searchPathsStack.alignment = .leading
        searchPathsStack.spacing = 6
        searchPathsStack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(searchPathsStack)
        searchPathsStack.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        addSearchLocationButton.title = labels.addSearchLocation
        addSearchLocationButton.bezelStyle = .rounded
        addSearchLocationButton.target = self
        addSearchLocationButton.action = #selector(addSearchLocationClicked(_:))
        addSearchLocationButton.setAccessibilityLabel(labels.addSearchLocation)
        stack.addArrangedSubview(addSearchLocationButton)
        responders.append(addSearchLocationButton)

        pageFirstResponders[.models] = responders
    }

    private func buildModelCard(for id: SettingsModelID) -> ModelCardViews {
        let card = SettingsSurfaceView()
        card.cornerRadius = SettingsStyle.cardCornerRadius
        card.borderWidth = 1
        card.translatesAutoresizingMaskIntoConstraints = false

        let titleLabel = NSTextField(labelWithString: id.displayName)
        titleLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let subtitleLabel = NSTextField(labelWithString: id.capabilityLabel)
        subtitleLabel.font = SettingsStyle.secondaryFont()
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        let badge = SettingsBadgeLabel()
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.setContentCompressionResistancePriority(.required, for: .horizontal)

        let sizeLabel = NSTextField(labelWithString: "")
        sizeLabel.font = SettingsStyle.secondaryFont()
        sizeLabel.translatesAutoresizingMaskIntoConstraints = false
        sizeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let headerRow = NSStackView(views: [titleLabel, subtitleLabel, NSView(), badge])
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 8
        headerRow.translatesAutoresizingMaskIntoConstraints = false

        let progressBar = NSProgressIndicator()
        progressBar.style = .bar
        progressBar.minValue = 0
        progressBar.maxValue = 1
        progressBar.isIndeterminate = false
        progressBar.isHidden = true
        progressBar.setAccessibilityLabel("\(id.displayName) progress")
        progressBar.translatesAutoresizingMaskIntoConstraints = false

        let detailLabel = NSTextField(wrappingLabelWithString: "")
        detailLabel.font = SettingsStyle.secondaryFont()
        detailLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        detailLabel.setAccessibilityLabel("\(id.displayName) status detail")
        detailLabel.translatesAutoresizingMaskIntoConstraints = false

        let primaryButton = NSButton(title: labels.setUp, target: self, action: #selector(modelPrimaryClicked(_:)))
        primaryButton.bezelStyle = .rounded
        primaryButton.identifier = NSUserInterfaceItemIdentifier(id.rawValue)
        primaryButton.translatesAutoresizingMaskIntoConstraints = false

        let secondaryButton = NSButton(title: labels.cancel, target: self, action: #selector(modelSecondaryClicked(_:)))
        secondaryButton.bezelStyle = .rounded
        secondaryButton.identifier = NSUserInterfaceItemIdentifier(id.rawValue)
        secondaryButton.isHidden = true
        secondaryButton.translatesAutoresizingMaskIntoConstraints = false

        let removeButton = NSButton(title: labels.remove, target: self, action: #selector(modelRemoveClicked(_:)))
        removeButton.bezelStyle = .rounded
        removeButton.identifier = NSUserInterfaceItemIdentifier(id.rawValue)
        removeButton.isHidden = true
        removeButton.translatesAutoresizingMaskIntoConstraints = false

        let footerRow = NSStackView(views: [sizeLabel, NSView(), removeButton, secondaryButton, primaryButton])
        footerRow.orientation = .horizontal
        footerRow.alignment = .centerY
        footerRow.spacing = 8
        footerRow.translatesAutoresizingMaskIntoConstraints = false

        let inner = NSStackView(views: [headerRow, progressBar, detailLabel, footerRow])
        inner.orientation = .vertical
        inner.alignment = .leading
        inner.spacing = 6
        inner.translatesAutoresizingMaskIntoConstraints = false

        card.addSubview(inner)
        NSLayoutConstraint.activate([
            inner.topAnchor.constraint(equalTo: card.topAnchor, constant: SettingsStyle.cardPaddingY),
            inner.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -SettingsStyle.cardPaddingY),
            inner.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: SettingsStyle.cardPaddingX),
            inner.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -SettingsStyle.cardPaddingX),
            headerRow.widthAnchor.constraint(equalTo: inner.widthAnchor),
            progressBar.widthAnchor.constraint(equalTo: inner.widthAnchor),
            detailLabel.widthAnchor.constraint(lessThanOrEqualTo: inner.widthAnchor),
            footerRow.widthAnchor.constraint(equalTo: inner.widthAnchor),
        ])

        return ModelCardViews(
            card: card,
            titleLabel: titleLabel,
            subtitleLabel: subtitleLabel,
            badge: badge,
            sizeLabel: sizeLabel,
            progressBar: progressBar,
            detailLabel: detailLabel,
            primaryButton: primaryButton,
            secondaryButton: secondaryButton,
            removeButton: removeButton
        )
    }

    private func buildAccessPage() {
        let stack = buildPageStack(for: .access)
        addSection(labels.sectionBrowserAccess, to: stack, first: true)

        accessibilityStatusLabel.font = SettingsStyle.labelFont()
        accessibilityStatusLabel.setAccessibilityLabel("Accessibility status")
        primaryLabels.append(accessibilityStatusLabel)
        allowAccessibilityButton.title = labels.allowAccess
        allowAccessibilityButton.bezelStyle = .rounded
        allowAccessibilityButton.target = self
        allowAccessibilityButton.action = #selector(allowAccessibilityClicked(_:))
        allowAccessibilityButton.setAccessibilityLabel(labels.allowAccess)
        let accessibilityStack = NSStackView(views: [accessibilityStatusLabel, allowAccessibilityButton])
        accessibilityStack.orientation = .horizontal
        accessibilityStack.spacing = 10
        addRow(labels.accessibility, control: accessibilityStack, to: stack)

        clipboardStatusLabel.font = SettingsStyle.labelFont()
        clipboardStatusLabel.setAccessibilityLabel("Clipboard access status")
        primaryLabels.append(clipboardStatusLabel)
        clipboardButton.title = labels.setUpClipboard
        clipboardButton.bezelStyle = .rounded
        clipboardButton.target = self
        clipboardButton.action = #selector(clipboardClicked(_:))
        clipboardButton.toolTip = "Verify selected text and insert dictation into browser fields."
        clipboardButton.setAccessibilityLabel(labels.setUpClipboard)
        let clipboardStack = NSStackView(views: [clipboardStatusLabel, clipboardButton])
        clipboardStack.orientation = .horizontal
        clipboardStack.alignment = .centerY
        clipboardStack.spacing = 10
        clipboardRowView.addSubview(clipboardStack)
        clipboardStack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            clipboardStack.topAnchor.constraint(equalTo: clipboardRowView.topAnchor),
            clipboardStack.bottomAnchor.constraint(equalTo: clipboardRowView.bottomAnchor),
            clipboardStack.leadingAnchor.constraint(equalTo: clipboardRowView.leadingAnchor),
            clipboardStack.trailingAnchor.constraint(equalTo: clipboardRowView.trailingAnchor),
        ])
        addRow(labels.clipboard, control: clipboardRowView, to: stack)

        clipboardCaptionLabel.stringValue = "Used to insert dictation into browser fields and verify selected text."
        clipboardCaptionLabel.font = SettingsStyle.secondaryFont()
        clipboardCaptionLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        secondaryLabels.append(clipboardCaptionLabel)
        stack.addArrangedSubview(clipboardCaptionLabel)
        clipboardCaptionLabel.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor).isActive = true

        revealAppButton.title = labels.showInFinder
        revealAppButton.bezelStyle = .rounded
        revealAppButton.target = self
        revealAppButton.action = #selector(revealAppClicked(_:))
        revealAppButton.setAccessibilityLabel(labels.showInFinder)
        stack.setCustomSpacing(12, after: stack.arrangedSubviews.last ?? revealAppButton)
        stack.addArrangedSubview(revealAppButton)

        addSection(labels.sectionMicrophone, to: stack)
        microphoneCheckButton.title = labels.runMicrophoneCheck
        microphoneCheckButton.bezelStyle = .rounded
        microphoneCheckButton.target = self
        microphoneCheckButton.action = #selector(microphoneCheckClicked(_:))
        microphoneCheckButton.setAccessibilityLabel(labels.runMicrophoneCheck)
        stack.addArrangedSubview(microphoneCheckButton)

        microphoneCheckLabel.font = SettingsStyle.secondaryFont()
        microphoneCheckLabel.setAccessibilityLabel("Microphone check status")
        microphoneCheckLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        secondaryLabels.append(microphoneCheckLabel)
        stack.addArrangedSubview(microphoneCheckLabel)
        microphoneCheckLabel.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor).isActive = true

        pageFirstResponders[.access] = [
            allowAccessibilityButton,
            clipboardButton,
            revealAppButton,
            microphoneCheckButton,
        ]
    }

    private func buildDurationControl(
        field: NSTextField,
        identifier: String,
        accessibilityLabel: String
    ) -> NSView {
        field.identifier = NSUserInterfaceItemIdentifier(identifier)
        field.setAccessibilityLabel(accessibilityLabel)
        field.alignment = .right
        field.target = self
        field.action = #selector(durationFieldCommitted(_:))
        field.delegate = self
        field.widthAnchor.constraint(equalToConstant: 60).isActive = true
        let unit = NSTextField(labelWithString: labels.minutes)
        unit.font = SettingsStyle.labelFont()
        primaryLabels.append(unit)
        let stack = NSStackView(views: [field, unit])
        stack.orientation = .horizontal
        stack.spacing = 8
        return stack
    }

    private func configurePopup(
        _ popup: NSPopUpButton,
        items: [String],
        accessibilityLabel: String,
        action: Selector
    ) {
        popup.removeAllItems()
        popup.addItems(withTitles: items)
        popup.setAccessibilityLabel(accessibilityLabel)
        popup.target = self
        popup.action = action
    }

    private func configureVoicePopup(
        _ popup: NSPopUpButton,
        language: SpeechLanguage?,
        accessibilityLabel: String,
        action: Selector
    ) {
        popup.removeAllItems()
        let voices = language.map { target in
            ReadingVoice.allCases.filter { $0.language == target }
        } ?? ReadingVoice.allCases
        for voice in voices {
            popup.addItem(withTitle: voice.label)
            popup.lastItem?.tag = Int(voice.rawValue)
        }
        popup.setAccessibilityLabel(accessibilityLabel)
        popup.target = self
        popup.action = action
    }

    private func safeSelect(index: Int, in popup: NSPopUpButton) {
        let count = popup.numberOfItems
        guard count > 0 else { return }
        popup.selectItem(at: SettingsFormatting.clampedIndex(index, count: count))
    }

    private func selectVoice(_ voice: ReadingVoice, in popup: NSPopUpButton, fallbackLanguage: SpeechLanguage?) {
        if popup.indexOfItem(withTag: Int(voice.rawValue)) >= 0 {
            popup.selectItem(withTag: Int(voice.rawValue))
            return
        }
        if let fallbackLanguage,
           let fallback = ReadingVoice.allCases.first(where: { $0.language == fallbackLanguage }),
           popup.indexOfItem(withTag: Int(fallback.rawValue)) >= 0 {
            popup.selectItem(withTag: Int(fallback.rawValue))
            return
        }
        safeSelect(index: 0, in: popup)
    }

    private func voiceChoice(in popup: NSPopUpButton) -> ReadingVoice? {
        popup.selectedItem.flatMap { UInt8(exactly: $0.tag) }.flatMap(ReadingVoice.init(rawValue:))
    }

    private func refreshShortcuts() {
        let shortcuts = CapsuleShortcuts(defaults: defaults)
        safeSelect(index: shortcuts.modifier.rawValue, in: shortcutModifierPopup)
        for command in CapsuleCommand.allCases {
            guard let picker = shortcutKeyPopups[command] else { continue }
            let reserved = Set(CapsuleCommand.allCases.filter { $0 != command }.map { shortcuts.key(for: $0) })
            for item in picker.itemArray {
                item.isEnabled = !reserved.contains(item.title.lowercased())
            }
            let key = shortcuts.key(for: command).uppercased()
            if picker.indexOfItem(withTitle: key) >= 0 {
                picker.selectItem(withTitle: key)
            } else {
                safeSelect(index: 0, in: picker)
            }
        }
    }

    private func updateVoicePreview(_ state: SettingsVoicePreviewState) {
        let playing = state.playingVoice != nil
        previewVoiceButton.title = playing ? labels.stopPreview : labels.preview
        previewVoiceButton.setAccessibilityLabel(playing ? "Stop voice sample" : "Preview voice sample")
        voicePreviewLabel.stringValue = state.message
        voicePreviewLabel.isHidden = state.message.isEmpty
    }

    private func updateModels(_ state: SettingsModelsState, allowChanges: Bool) {
        modelsStatusLabel.stringValue = state.statusMessage
        modelsStatusLabel.isHidden = state.statusMessage.isEmpty
        sharedFolderPathLabel.stringValue = SettingsFormatting.abbreviatedPath(state.sharedFolderPath)
        sharedFolderPathLabel.toolTip = state.sharedFolderPath
        chooseFolderButton.isEnabled = allowChanges && !state.rows.contains(where: { $0.status.isWorking })
        addSearchLocationButton.isEnabled = allowChanges && !state.rows.contains(where: { $0.status.isWorking })

        for id in SettingsModelID.allCases {
            guard let views = modelCards[id] else { continue }
            let row = state.row(for: id)
            let isWorking = row.status.isWorking
            let sizeText: String
            switch row.status {
            case .downloading(let received, let expected):
                let total = expected > 0 ? expected : row.expectedBytes
                sizeText = "\(SettingsFormatting.bytes(received)) of \(SettingsFormatting.bytes(total))"
                views.progressBar.isHidden = false
                views.progressBar.isIndeterminate = total <= 0
                if total > 0 {
                    views.progressBar.doubleValue = Double(min(max(received, 0), total)) / Double(total)
                    views.progressBar.stopAnimation(nil)
                }
                views.detailLabel.stringValue = row.notice ?? "Download can be paused and resumed later."
                views.detailLabel.isHidden = false
                views.primaryButton.title = labels.pause
                views.primaryButton.isHidden = false
                views.primaryButton.isEnabled = true
                views.primaryButton.setAccessibilityLabel("Pause \(id.displayName) download")
                views.secondaryButton.isHidden = true
                views.removeButton.isHidden = true
            case .verifying:
                sizeText = row.diskUsageBytes > 0 ? SettingsFormatting.bytes(row.diskUsageBytes) : SettingsFormatting.bytes(row.expectedBytes)
                views.progressBar.isHidden = false
                views.progressBar.isIndeterminate = true
                views.detailLabel.stringValue = row.notice ?? "Checking file integrity before preparing."
                views.detailLabel.isHidden = false
                views.primaryButton.title = labels.cancel
                views.primaryButton.isHidden = false
                views.primaryButton.isEnabled = true
                views.primaryButton.setAccessibilityLabel("Cancel \(id.displayName) verification")
                views.secondaryButton.isHidden = true
                views.removeButton.isHidden = true
            case .preparing:
                sizeText = row.diskUsageBytes > 0 ? SettingsFormatting.bytes(row.diskUsageBytes) : SettingsFormatting.bytes(row.expectedBytes)
                views.progressBar.isHidden = false
                views.progressBar.isIndeterminate = true
                views.detailLabel.stringValue = row.notice ?? SettingsFormatting.modelPreparationExplanation(for: id)
                views.detailLabel.isHidden = false
                views.primaryButton.title = labels.cancel
                views.primaryButton.isHidden = false
                views.primaryButton.isEnabled = true
                views.primaryButton.setAccessibilityLabel("Cancel \(id.displayName) preparation")
                views.secondaryButton.isHidden = true
                views.removeButton.isHidden = true
            case .ready:
                sizeText = SettingsFormatting.bytes(row.diskUsageBytes > 0 ? row.diskUsageBytes : row.expectedBytes)
                views.progressBar.isHidden = true
                views.progressBar.isIndeterminate = false
                if let notice = row.notice, !notice.isEmpty {
                    views.detailLabel.stringValue = notice
                    views.detailLabel.isHidden = false
                } else {
                    views.detailLabel.stringValue = ""
                    views.detailLabel.isHidden = true
                }
                views.primaryButton.isHidden = true
                views.secondaryButton.isHidden = true
                views.removeButton.isHidden = false
                views.removeButton.isEnabled = allowChanges
                views.removeButton.setAccessibilityLabel("Remove \(id.displayName)")
            case .failed(let reason, let canResume):
                sizeText = row.diskUsageBytes > 0
                    ? SettingsFormatting.bytes(row.diskUsageBytes)
                    : SettingsFormatting.bytes(row.expectedBytes)
                views.progressBar.isHidden = true
                views.progressBar.isIndeterminate = false
                views.detailLabel.stringValue = reason
                views.detailLabel.isHidden = reason.isEmpty
                views.primaryButton.title = canResume ? labels.resume : labels.tryAgain
                views.primaryButton.isHidden = false
                views.primaryButton.isEnabled = allowChanges && !isWorking
                views.primaryButton.setAccessibilityLabel("\(views.primaryButton.title) \(id.displayName)")
                views.secondaryButton.isHidden = true
                views.removeButton.isHidden = !row.canRemove
                views.removeButton.isEnabled = allowChanges
                views.removeButton.setAccessibilityLabel("Remove \(id.displayName)")
            case .missing:
                sizeText = row.expectedBytes > 0 ? "Download: \(SettingsFormatting.bytes(row.expectedBytes))" : ""
                views.progressBar.isHidden = true
                views.progressBar.isIndeterminate = false
                if let notice = row.notice, !notice.isEmpty {
                    views.detailLabel.stringValue = notice
                    views.detailLabel.isHidden = false
                } else {
                    views.detailLabel.stringValue = ""
                    views.detailLabel.isHidden = true
                }
                views.primaryButton.title = labels.setUp
                views.primaryButton.isHidden = false
                views.primaryButton.isEnabled = allowChanges
                views.primaryButton.setAccessibilityLabel("Set up \(id.displayName)")
                views.secondaryButton.isHidden = true
                views.removeButton.isHidden = !row.canRemove
                views.removeButton.isEnabled = allowChanges
                views.removeButton.setAccessibilityLabel("Remove \(id.displayName)")
            }
            views.sizeLabel.stringValue = sizeText
        }

        rebuildSearchPaths(state.searchPaths, allowChanges: allowChanges && !state.rows.contains(where: { $0.status.isWorking }))
    }

    private func rebuildSearchPaths(_ paths: [String], allowChanges: Bool) {
        for subview in searchPathsStack.arrangedSubviews {
            searchPathsStack.removeArrangedSubview(subview)
            subview.removeFromSuperview()
        }
        searchPathRows.removeAll()
        searchPathRemoveTargets = paths

        if paths.isEmpty {
            let empty = NSTextField(wrappingLabelWithString: "No extra search locations added.")
            empty.font = SettingsStyle.secondaryFont()
            empty.textColor = currentPalette.mutedForeground.nsColor
            searchPathsStack.addArrangedSubview(empty)
            empty.widthAnchor.constraint(lessThanOrEqualTo: searchPathsStack.widthAnchor).isActive = true
            return
        }

        for (index, path) in paths.enumerated() {
            let card = SettingsSurfaceView()
            card.cornerRadius = 5
            card.borderWidth = 1
            card.fillColor = SettingsStyle.cardBackground(for: currentPalette)
            card.strokeColor = currentPalette.divider.nsColor
            card.translatesAutoresizingMaskIntoConstraints = false
            let label = NSTextField(labelWithString: SettingsFormatting.abbreviatedPath(path))
            label.font = SettingsStyle.monospaceFont()
            label.textColor = currentPalette.mutedForeground.nsColor
            label.lineBreakMode = .byTruncatingMiddle
            label.toolTip = path
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.translatesAutoresizingMaskIntoConstraints = false

            let remove = NSButton(title: labels.removePath, target: self, action: #selector(removeSearchPathClicked(_:)))
            remove.bezelStyle = .rounded
            remove.controlSize = .small
            remove.tag = index
            remove.isEnabled = allowChanges
            remove.setAccessibilityLabel("Remove search location \(SettingsFormatting.abbreviatedPath(path))")
            remove.setContentCompressionResistancePriority(.required, for: .horizontal)
            remove.translatesAutoresizingMaskIntoConstraints = false

            card.addSubview(label)
            card.addSubview(remove)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
                label.centerYAnchor.constraint(equalTo: card.centerYAnchor),
                label.trailingAnchor.constraint(lessThanOrEqualTo: remove.leadingAnchor, constant: -8),
                remove.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -8),
                remove.topAnchor.constraint(equalTo: card.topAnchor, constant: 4),
                remove.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -4),
            ])
            searchPathsStack.addArrangedSubview(card)
            card.widthAnchor.constraint(equalTo: searchPathsStack.widthAnchor).isActive = true
            searchPathRows.append((card: card, label: label))
        }
    }

    private func updateAccess(_ state: SettingsAccessState) {
        accessibilityStatusLabel.stringValue = state.accessibilityAllowed
            ? "Allowed for this copy"
            : "Permission required for this copy"
        allowAccessibilityButton.isHidden = state.accessibilityAllowed

        clipboardRowView.isHidden = !state.clipboardSupported
        clipboardCaptionLabel.isHidden = !state.clipboardSupported
        if state.clipboardAllowed {
            clipboardStatusLabel.stringValue = labels.clipboardAllowed
            clipboardButton.isHidden = true
        } else {
            clipboardStatusLabel.stringValue = "Permission required"
            clipboardButton.title = labels.setUpClipboard
            clipboardButton.isHidden = false
        }

        revealAppButton.toolTip = state.appBundlePath
        microphoneCheckButton.title = state.isMicrophoneCheckRunning
            ? labels.cancelMicrophoneCheck
            : labels.runMicrophoneCheck
        microphoneCheckLabel.stringValue = state.microphoneMessage
        microphoneCheckLabel.isHidden = state.microphoneMessage.isEmpty
    }

    private func configureKeyViewLoop(for page: SettingsPage) {
        let views = [navigation] + (pageFirstResponders[page] ?? []).filter { !$0.isHidden }
        for index in views.indices {
            let nextIndex = (index + 1) % views.count
            views[index].nextKeyView = views[nextIndex]
        }
    }

    private func setValidation(_ message: String, for label: NSTextField) {
        lastValidationMessage = message
        label.stringValue = message
        label.isHidden = message.isEmpty
    }

    private func emitChange(_ change: SettingsChange) {
        guard !isRefreshing else { return }
        callbacks.onChange?(change)
    }

    private func handleDurationChange(_ field: NSTextField) {
        guard !isRefreshing, let key = field.identifier?.rawValue else { return }
        let range: ClosedRange<Int>
        let validationLabel: NSTextField
        let currentValue: Int
        var prefs = Preferences(defaults: defaults)
        switch key {
        case PreferenceKey.idleMinutes:
            range = Preferences.idleMinutesRange
            validationLabel = capsuleValidationLabel
            currentValue = prefs.idleMinutes
        case PreferenceKey.readingMinutes:
            range = Preferences.readingMinutesRange
            validationLabel = speechValidationLabel
            currentValue = prefs.readingMinutes
        case PreferenceKey.dictationMinutes:
            range = Preferences.dictationMinutesRange
            validationLabel = speechValidationLabel
            currentValue = prefs.dictationMinutes
        default:
            return
        }
        guard let parsed = Int(field.stringValue.trimmingCharacters(in: .whitespaces)), range.contains(parsed) else {
            field.stringValue = String(currentValue)
            setValidation("Enter between \(range.lowerBound) and \(range.upperBound) minutes.", for: validationLabel)
            return
        }
        setValidation("", for: validationLabel)
        guard parsed != currentValue else { return }
        switch key {
        case PreferenceKey.idleMinutes: prefs.idleMinutes = parsed
        case PreferenceKey.readingMinutes: prefs.readingMinutes = parsed
        case PreferenceKey.dictationMinutes: prefs.dictationMinutes = parsed
        default: break
        }
        emitChange(.preferences)
    }

    @objc private func navigationChanged(_ control: NSSegmentedControl) {
        guard SettingsPage.allCases.indices.contains(control.selectedSegment) else { return }
        let page = SettingsPage.allCases[control.selectedSegment]
        selectPage(page)
        window?.makeFirstResponder(control)
    }

    @objc private func themeChanged(_ popup: NSPopUpButton) {
        guard let value = AppearancePreference(rawValue: popup.indexOfSelectedItem) else { return }
        var prefs = Preferences(defaults: defaults)
        guard prefs.appearance != value else { return }
        prefs.appearance = value
        emitChange(.preferences)
    }

    @objc private func iconStyleChanged(_ popup: NSPopUpButton) {
        guard let value = IconStyle(rawValue: popup.indexOfSelectedItem) else { return }
        var prefs = Preferences(defaults: defaults)
        guard prefs.iconStyle != value else { return }
        prefs.iconStyle = value
        emitChange(.preferences)
    }

    @objc private func positionChanged(_ popup: NSPopUpButton) {
        guard let value = CapsulePosition(rawValue: popup.indexOfSelectedItem) else { return }
        var prefs = Preferences(defaults: defaults)
        guard prefs.capsulePosition != value else { return }
        prefs.capsulePosition = value
        emitChange(.position)
    }

    @objc private func expansionChanged(_ popup: NSPopUpButton) {
        guard CapsuleExpansion.allCases.indices.contains(popup.indexOfSelectedItem) else { return }
        let value = CapsuleExpansion.allCases[popup.indexOfSelectedItem]
        var prefs = Preferences(defaults: defaults)
        guard prefs.capsuleExpansion != value else { return }
        prefs.capsuleExpansion = value
        emitChange(.preferences)
    }

    @objc private func capsuleSizeChanged(_ slider: NSSlider) {
        let rounded = Int(slider.doubleValue.rounded())
        var prefs = Preferences(defaults: defaults)
        updateCapsuleSizeLabel()
        guard prefs.capsuleSizePercent != rounded else { return }
        prefs.capsuleSizePercent = rounded
        emitChange(.preferences)
    }

    private func updateCapsuleSizeLabel() {
        let label = "\(Int(capsuleSizeSlider.doubleValue.rounded()))%"
        capsuleSizeValueLabel.stringValue = label
        capsuleSizeSlider.setAccessibilityValueDescription(label)
    }

    @objc private func keepLoadedChanged(_ button: NSButton) {
        let value = button.state == .on
        var prefs = Preferences(defaults: defaults)
        guard prefs.keepLoaded != value else { return }
        prefs.keepLoaded = value
        emitChange(.preferences)
    }

    @objc private func durationFieldCommitted(_ field: NSTextField) {
        handleDurationChange(field)
    }

    @objc private func globalShortcutChanged(_ popup: NSPopUpButton) {
        guard let value = SummonShortcut(rawValue: popup.indexOfSelectedItem) else { return }
        var prefs = Preferences(defaults: defaults)
        guard prefs.shortcut != value else { return }
        prefs.shortcut = value
        emitChange(.shortcuts)
    }

    @objc private func microphoneKeyToggled(_ button: NSButton) {
        let value = button.state == .on
        var prefs = Preferences(defaults: defaults)
        guard prefs.microphoneKeyShortcut != value else { return }
        prefs.microphoneKeyShortcut = value
        emitChange(.shortcuts)
        callbacks.onMicrophoneKeyRequested?()
    }

    @objc private func retryMicrophoneKey(_ button: NSButton) {
        callbacks.onMicrophoneKeyRequested?()
    }

    @objc private func openMicrophoneKeyHelp(_ button: NSButton) {
        callbacks.onOpenMicrophoneKeyHelp?()
    }

    @objc private func shortcutModifierChanged(_ popup: NSPopUpButton) {
        guard let modifier = CapsuleModifier(rawValue: popup.indexOfSelectedItem) else { return }
        var shortcuts = CapsuleShortcuts(defaults: defaults)
        guard shortcuts.modifier != modifier else { return }
        shortcuts.modifier = modifier
        emitChange(.shortcuts)
    }

    @objc private func shortcutKeyChanged(_ popup: NSPopUpButton) {
        guard let raw = popup.identifier?.rawValue,
              let command = CapsuleCommand(rawValue: raw),
              let key = popup.titleOfSelectedItem?.lowercased() else { return }
        let shortcuts = CapsuleShortcuts(defaults: defaults)
        guard shortcuts.key(for: command) != key else { return }
        shortcuts.setKey(key, for: command)
        refreshShortcuts()
        emitChange(.shortcuts)
    }

    @objc private func restoreDefaultsClicked(_ button: NSButton) {
        CapsuleShortcuts(defaults: defaults).reset()
        refreshShortcuts()
        emitChange(.shortcuts)
    }

    @objc private func languageChanged(_ popup: NSPopUpButton) {
        guard let byte = UInt8(exactly: popup.indexOfSelectedItem),
              let value = SpeechLanguage(rawValue: byte) else { return }
        var prefs = Preferences(defaults: defaults)
        guard prefs.speechLanguage != value else { return }
        prefs.speechLanguage = value
        emitChange(.preferences)
    }

    @objc private func englishVoiceChanged(_ popup: NSPopUpButton) {
        guard let voice = voiceChoice(in: popup) else { return }
        var prefs = Preferences(defaults: defaults)
        guard prefs.readingVoice != voice else { return }
        callbacks.onStopVoicePreview?()
        prefs.readingVoice = voice
        selectVoice(voice, in: previewVoicePopup, fallbackLanguage: nil)
        emitChange(.preferences)
    }

    @objc private func spanishVoiceChanged(_ popup: NSPopUpButton) {
        guard let voice = voiceChoice(in: popup) else { return }
        var prefs = Preferences(defaults: defaults)
        guard prefs.spanishReadingVoice != voice else { return }
        callbacks.onStopVoicePreview?()
        prefs.spanishReadingVoice = voice
        selectVoice(voice, in: previewVoicePopup, fallbackLanguage: nil)
        emitChange(.preferences)
    }

    @objc private func previewSelectionChanged(_ popup: NSPopUpButton) {
        callbacks.onStopVoicePreview?()
        viewState.voicePreview.playingVoice = nil
        updateVoicePreview(viewState.voicePreview)
    }

    @objc private func previewVoiceClicked(_ button: NSButton) {
        if viewState.voicePreview.playingVoice != nil {
            callbacks.onStopVoicePreview?()
            viewState.voicePreview.playingVoice = nil
            updateVoicePreview(viewState.voicePreview)
            return
        }
        guard let voice = voiceChoice(in: previewVoicePopup) else { return }
        if let message = callbacks.onPreviewVoice?(voice) {
            viewState.voicePreview.message = message
            updateVoicePreview(viewState.voicePreview)
        }
    }

    @objc private func pausesChanged(_ popup: NSPopUpButton) {
        guard let value = ReadingPauseStyle(rawValue: popup.indexOfSelectedItem) else { return }
        var prefs = Preferences(defaults: defaults)
        guard prefs.readingPauses != value else { return }
        prefs.readingPauses = value
        emitChange(.preferences)
    }

    @objc private func speedChanged(_ slider: NSSlider) {
        let rounded = Int(slider.doubleValue.rounded())
        slider.doubleValue = Double(rounded)
        var prefs = Preferences(defaults: defaults)
        updateSpeedLabel()
        guard prefs.readingSpeedPercent != rounded else { return }
        prefs.readingSpeedPercent = rounded
        emitChange(.preferences)
    }

    private func updateSpeedLabel() {
        let label = SettingsFormatting.speedLabel(percent: Int(speedSlider.doubleValue.rounded()))
        speedValueLabel.stringValue = label
        speedSlider.setAccessibilityValueDescription(label)
    }

    @objc private func editReplacementsClicked(_ button: NSButton) {
        guard let window else { return }
        let sheet = makeReplacementsSheet()
        sheet.alert.window.appearance = window.appearance
        sheet.alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            sheet.alert.window.endEditing(for: nil)
            self.saveReplacements(sheet.editor.pairs)
        }
    }

    @objc private func editSkipListClicked(_ button: NSButton) {
        guard let window else { return }
        let sheet = makeSkipListSheet()
        sheet.alert.window.appearance = window.appearance
        sheet.alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            sheet.alert.window.endEditing(for: nil)
            self.saveSkipList(
                characters: sheet.charactersField.stringValue,
                terms: sheet.termsView.string
            )
        }
    }

    @objc private func modelPrimaryClicked(_ button: NSButton) {
        guard let raw = button.identifier?.rawValue, let id = SettingsModelID(rawValue: raw) else { return }
        let row = viewState.models.row(for: id)
        switch row.status {
        case .missing:
            callbacks.onModelAction?(.setUp(id))
        case .downloading:
            callbacks.onModelAction?(.pause(id))
        case .verifying, .preparing:
            callbacks.onModelAction?(.cancel(id))
        case .failed:
            callbacks.onModelAction?(.resume(id))
        case .ready:
            break
        }
    }

    @objc private func modelSecondaryClicked(_ button: NSButton) {
        guard let raw = button.identifier?.rawValue, let id = SettingsModelID(rawValue: raw) else { return }
        callbacks.onModelAction?(.cancel(id))
    }

    @objc private func modelRemoveClicked(_ button: NSButton) {
        guard let raw = button.identifier?.rawValue, let id = SettingsModelID(rawValue: raw) else { return }
        guard let window else { return }
        let prompt = removalConfirmation(for: id)
        let alert = NSAlert()
        alert.messageText = prompt.title
        alert.informativeText = prompt.message
        alert.alertStyle = .warning
        alert.addButton(withTitle: prompt.cancelTitle)
        alert.addButton(withTitle: prompt.confirmTitle)
        alert.buttons.last?.hasDestructiveAction = true
        alert.window.appearance = window.appearance
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertSecondButtonReturn else { return }
            self?.callbacks.onModelAction?(.remove(id))
        }
    }

    @objc private func chooseFolderClicked(_ button: NSButton) {
        callbacks.onChooseModelFolder?()
    }

    @objc private func addSearchLocationClicked(_ button: NSButton) {
        callbacks.onAddSearchLocation?()
    }

    @objc private func removeSearchPathClicked(_ button: NSButton) {
        guard searchPathRemoveTargets.indices.contains(button.tag) else { return }
        callbacks.onRemoveSearchLocation?(searchPathRemoveTargets[button.tag])
    }

    @objc private func allowAccessibilityClicked(_ button: NSButton) {
        callbacks.onRequestAccessibility?()
    }

    @objc private func clipboardClicked(_ button: NSButton) {
        callbacks.onRequestClipboardAccess?()
    }

    @objc private func revealAppClicked(_ button: NSButton) {
        callbacks.onRevealApp?()
    }

    @objc private func microphoneCheckClicked(_ button: NSButton) {
        if viewState.access.isMicrophoneCheckRunning {
            callbacks.onCancelMicrophoneCheck?()
        } else {
            callbacks.onRunMicrophoneCheck?()
        }
    }
}
