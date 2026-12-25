import AppKit
import AmapoaniCore
import Foundation
import Testing
@testable import AmapoaniUI

private func makeIsolatedDefaults() throws -> (defaults: UserDefaults, suite: String) {
    let suite = "local.amapoani.settings-tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    return (defaults, suite)
}

private func removeDefaults(_ defaults: UserDefaults, suite: String) {
    defaults.removePersistentDomain(forName: suite)
}

@MainActor
@Suite("Settings window UI", .serialized)
struct SettingsWindowTests {
    @Test("All five pages exist with capsule, shortcuts, speech, models, and access")
    func fivePagesPresent() throws {
        let (defaults, suite) = try makeIsolatedDefaults()
        defer { removeDefaults(defaults, suite: suite) }
        let controller = SettingsWindowController(defaults: defaults)
        #expect(SettingsPage.allCases == [.capsule, .shortcuts, .speech, .models, .access])
        #expect(controller.navigation.segmentCount == 5)
        for page in SettingsPage.allCases {
            controller.selectPage(page)
            #expect(controller.currentPage == page)
            #expect(controller.allPageViews(for: page) != nil)
            #expect(!controller.interactiveControls(on: page).isEmpty)
        }
    }

    @Test("Out-of-range, missing, and wrong-type stored values open safely")
    func malformedDefaultsOpenSafely() throws {
        for raw in [-1, 0, 999] {
            let (defaults, suite) = try makeIsolatedDefaults()
            defer { removeDefaults(defaults, suite: suite) }
            let keys = [
                PreferenceKey.appearance,
                PreferenceKey.iconStyle,
                PreferenceKey.capsulePosition,
                PreferenceKey.capsuleExpansion,
                PreferenceKey.idleMinutes,
                PreferenceKey.shortcut,
                PreferenceKey.speechLanguage,
                PreferenceKey.readingVoice,
                PreferenceKey.spanishReadingVoice,
                PreferenceKey.readingPauses,
                PreferenceKey.readingSpeedPercent,
                PreferenceKey.readingMinutes,
                PreferenceKey.dictationMinutes,
                CapsuleShortcuts.modifierKey,
            ]
            for key in keys {
                defaults.set(raw, forKey: key)
            }
            let controller = SettingsWindowController(defaults: defaults)
            for page in SettingsPage.allCases {
                controller.selectPage(page)
            }
            #expect(controller.themePopup.indexOfSelectedItem >= 0)
            #expect(controller.iconPopup.indexOfSelectedItem >= 0)
            #expect(controller.positionPopup.indexOfSelectedItem >= 0)
            #expect(controller.expansionPopup.indexOfSelectedItem >= 0)
            #expect(controller.globalShortcutPopup.indexOfSelectedItem >= 0)
            #expect(controller.shortcutModifierPopup.indexOfSelectedItem >= 0)
            #expect(controller.languagePopup.indexOfSelectedItem >= 0)
            #expect(controller.englishVoicePopup.indexOfSelectedItem >= 0)
            #expect(controller.spanishVoicePopup.indexOfSelectedItem >= 0)
            #expect(controller.pausesPopup.indexOfSelectedItem >= 0)
            let idle = Int(controller.idleMinutesField.stringValue) ?? -1
            let reading = Int(controller.readingMinutesField.stringValue) ?? -1
            let dictation = Int(controller.dictationMinutesField.stringValue) ?? -1
            #expect(Preferences.idleMinutesRange.contains(idle))
            #expect(Preferences.readingMinutesRange.contains(reading))
            #expect(Preferences.dictationMinutesRange.contains(dictation))
            #expect(Preferences.readingSpeedRange.contains(Int(controller.speedSlider.doubleValue)))
        }
    }

    @Test("Every control stores immediately under the legacy key and emits one callback")
    func persistenceAndSingleCallback() throws {
        let (defaults, suite) = try makeIsolatedDefaults()
        defer { removeDefaults(defaults, suite: suite) }
        var changes: [SettingsChange] = []
        let controller = SettingsWindowController(
            defaults: defaults,
            callbacks: SettingsCallbacks(onChange: { changes.append($0) })
        )

        controller.themePopup.selectItem(at: AppearancePreference.dark.rawValue)
        _ = controller.themePopup.target?.perform(controller.themePopup.action, with: controller.themePopup)
        #expect(defaults.integer(forKey: PreferenceKey.appearance) == AppearancePreference.dark.rawValue)
        #expect(changes == [.preferences])

        _ = controller.themePopup.target?.perform(controller.themePopup.action, with: controller.themePopup)
        #expect(changes == [.preferences])

        controller.iconPopup.selectItem(at: IconStyle.rosa.rawValue)
        _ = controller.iconPopup.target?.perform(controller.iconPopup.action, with: controller.iconPopup)
        #expect(defaults.integer(forKey: PreferenceKey.iconStyle) == IconStyle.rosa.rawValue)
        #expect(changes == [.preferences, .preferences])

        controller.expansionPopup.selectItem(withTitle: "Downward")
        _ = controller.expansionPopup.target?.perform(controller.expansionPopup.action, with: controller.expansionPopup)
        #expect(defaults.integer(forKey: PreferenceKey.capsuleExpansion) == CapsuleExpansion.downward.rawValue)
        #expect(changes.count == 3)

        controller.positionPopup.selectItem(at: CapsulePosition.topRight.rawValue)
        _ = controller.positionPopup.target?.perform(controller.positionPopup.action, with: controller.positionPopup)
        #expect(defaults.integer(forKey: PreferenceKey.capsulePosition) == CapsulePosition.topRight.rawValue)
        #expect(changes.last == .position)
        #expect(changes.count == 4)

        controller.keepLoadedCheckbox.state = .on
        _ = controller.keepLoadedCheckbox.target?.perform(controller.keepLoadedCheckbox.action, with: controller.keepLoadedCheckbox)
        #expect(defaults.bool(forKey: PreferenceKey.keepLoaded) == true)
        #expect(changes.count == 5)

        controller.idleMinutesField.stringValue = "12"
        _ = controller.idleMinutesField.target?.perform(controller.idleMinutesField.action, with: controller.idleMinutesField)
        #expect(defaults.integer(forKey: PreferenceKey.idleMinutes) == 12)
        #expect(changes.count == 6)

        controller.selectPage(.speech)
        controller.languagePopup.selectItem(at: Int(SpeechLanguage.spanish.rawValue))
        _ = controller.languagePopup.target?.perform(controller.languagePopup.action, with: controller.languagePopup)
        #expect(defaults.integer(forKey: PreferenceKey.speechLanguage) == Int(SpeechLanguage.spanish.rawValue))
        #expect(changes.count == 7)

        controller.pausesPopup.selectItem(at: ReadingPauseStyle.compressed.rawValue)
        _ = controller.pausesPopup.target?.perform(controller.pausesPopup.action, with: controller.pausesPopup)
        #expect(defaults.integer(forKey: PreferenceKey.readingPauses) == ReadingPauseStyle.compressed.rawValue)
        #expect(changes.count == 8)

        controller.speedSlider.doubleValue = 135
        _ = controller.speedSlider.target?.perform(controller.speedSlider.action, with: controller.speedSlider)
        #expect(defaults.integer(forKey: PreferenceKey.readingSpeedPercent) == 135)
        #expect(controller.speedValueLabel.stringValue == "1.35×")
        #expect(changes.count == 9)

        controller.readingMinutesField.stringValue = "45"
        _ = controller.readingMinutesField.target?.perform(controller.readingMinutesField.action, with: controller.readingMinutesField)
        #expect(defaults.integer(forKey: PreferenceKey.readingMinutes) == 45)
        #expect(changes.count == 10)

        controller.dictationMinutesField.stringValue = "20"
        _ = controller.dictationMinutesField.target?.perform(controller.dictationMinutesField.action, with: controller.dictationMinutesField)
        #expect(defaults.integer(forKey: PreferenceKey.dictationMinutes) == 20)
        #expect(changes.count == 11)
    }

    @Test("Invalid duration input reverts and never writes or fires callback")
    func invalidDurationReverts() throws {
        let (defaults, suite) = try makeIsolatedDefaults()
        defer { removeDefaults(defaults, suite: suite) }
        var changes: [SettingsChange] = []
        let controller = SettingsWindowController(
            defaults: defaults,
            callbacks: SettingsCallbacks(onChange: { changes.append($0) })
        )
        for bad in ["0", "-5", "61", "abc", ""] {
            controller.idleMinutesField.stringValue = bad
            _ = controller.idleMinutesField.target?.perform(controller.idleMinutesField.action, with: controller.idleMinutesField)
            #expect(controller.idleMinutesField.stringValue == "5")
            #expect(defaults.object(forKey: PreferenceKey.idleMinutes) == nil)
            #expect(!controller.lastValidationMessage.isEmpty)
        }
        controller.selectPage(.speech)
        controller.readingMinutesField.stringValue = "121"
        _ = controller.readingMinutesField.target?.perform(controller.readingMinutesField.action, with: controller.readingMinutesField)
        #expect(controller.readingMinutesField.stringValue == "30")
        controller.dictationMinutesField.stringValue = "65"
        _ = controller.dictationMinutesField.target?.perform(controller.dictationMinutesField.action, with: controller.dictationMinutesField)
        #expect(controller.dictationMinutesField.stringValue == "10")
        #expect(changes.isEmpty)
    }

    @Test("Shortcuts prevent duplicates and restore defaults cleanly")
    func shortcutsAndRestoreDefaults() throws {
        let (defaults, suite) = try makeIsolatedDefaults()
        defer { removeDefaults(defaults, suite: suite) }
        var changes: [SettingsChange] = []
        let controller = SettingsWindowController(
            defaults: defaults,
            callbacks: SettingsCallbacks(onChange: { changes.append($0) })
        )
        controller.selectPage(.shortcuts)
        let readPicker = try #require(controller.shortcutKeyPopups[.read])
        let dictateItem = try #require(readPicker.item(withTitle: "D"))
        #expect(!dictateItem.isEnabled)
        readPicker.selectItem(withTitle: "R")
        _ = readPicker.target?.perform(readPicker.action, with: readPicker)
        #expect(CapsuleShortcuts(defaults: defaults).key(for: .read) == "r")
        #expect(changes == [.shortcuts])

        controller.shortcutModifierPopup.selectItem(at: CapsuleModifier.option.rawValue)
        _ = controller.shortcutModifierPopup.target?.perform(controller.shortcutModifierPopup.action, with: controller.shortcutModifierPopup)
        #expect(CapsuleShortcuts(defaults: defaults).modifier == .option)
        #expect(changes == [.shortcuts, .shortcuts])

        controller.globalShortcutPopup.selectItem(at: SummonShortcut.controlShiftSpace.rawValue)
        _ = controller.globalShortcutPopup.target?.perform(controller.globalShortcutPopup.action, with: controller.globalShortcutPopup)
        #expect(defaults.integer(forKey: PreferenceKey.shortcut) == SummonShortcut.controlShiftSpace.rawValue)
        #expect(changes == [.shortcuts, .shortcuts, .shortcuts])

        _ = controller.restoreDefaultsButton.target?.perform(controller.restoreDefaultsButton.action, with: controller.restoreDefaultsButton)
        #expect(CapsuleShortcuts(defaults: defaults).key(for: .read) == "s")
        #expect(CapsuleShortcuts(defaults: defaults).modifier == .control)
        #expect(changes.count == 4)
    }

    @Test("Skip list sheet saves both keys and emits one callback")
    func skipListSavesOnce() throws {
        let (defaults, suite) = try makeIsolatedDefaults()
        defer { removeDefaults(defaults, suite: suite) }
        var changes: [SettingsChange] = []
        let controller = SettingsWindowController(
            defaults: defaults,
            callbacks: SettingsCallbacks(onChange: { changes.append($0) })
        )
        let sheet = controller.makeSkipListSheet()
        #expect(sheet.charactersField.accessibilityLabel() == "Characters to skip")
        #expect(sheet.termsView.accessibilityLabel() == "Words and phrases to skip")
        controller.saveSkipList(characters: "•#", terms: "subscribe\nlike")
        #expect(defaults.string(forKey: ReadingFilter.charactersKey) == "•#")
        #expect(defaults.string(forKey: ReadingFilter.termsKey) == "subscribe\nlike")
        #expect(changes == [.skipList])
        controller.saveSkipList(characters: "•#", terms: "subscribe\nlike")
        #expect(changes == [.skipList])
    }

    @Test("Models page shows states, waiting explanation, remove prompt, and no token field")
    func modelsPageStatesAndSafety() throws {
        let (defaults, suite) = try makeIsolatedDefaults()
        defer { removeDefaults(defaults, suite: suite) }
        var actions: [SettingsModelAction] = []
        let controller = SettingsWindowController(
            defaults: defaults,
            callbacks: SettingsCallbacks(onModelAction: { actions.append($0) })
        )
        controller.selectPage(.models)

        if let view = controller.allPageViews(for: .models) {
            let secureFields = collectViews(of: NSSecureTextField.self, in: view)
            let tokenLabels = collectViews(of: NSTextField.self, in: view).filter {
                $0.stringValue.localizedCaseInsensitiveContains("token")
            }
            #expect(secureFields.isEmpty)
            #expect(tokenLabels.isEmpty)
        }

        let missingState = SettingsViewState(
            models: SettingsModelsState(
                sharedFolderPath: "/Users/test/Library/Application Support/Local Speech Models",
                rows: [
                    SettingsModelRowState(id: .reading, status: .missing, expectedBytes: 420_000_000, folderPath: "/tmp/models/ahampo-kokoro-v3"),
                    SettingsModelRowState(id: .dictation, status: .missing, expectedBytes: 630_000_000, folderPath: "/tmp/models/ahampo-parakeet-ultra"),
                ]
            )
        )
        controller.updateState(missingState)
        let readingCard = try #require(controller.modelCards[.reading])
        #expect(readingCard.primaryButton.title == "Set Up")
        #expect(!readingCard.primaryButton.isHidden)
        #expect(readingCard.removeButton.isHidden)
        _ = readingCard.primaryButton.target?.perform(readingCard.primaryButton.action, with: readingCard.primaryButton)
        #expect(actions == [.setUp(.reading)])

        let downloadingState = SettingsViewState(
            models: SettingsModelsState(
                sharedFolderPath: "/tmp/models",
                rows: [
                    SettingsModelRowState(
                        id: .reading,
                        status: .downloading(received: 210_000_000, expected: 420_000_000),
                        expectedBytes: 420_000_000
                    ),
                    SettingsModelRowState(id: .dictation, status: .preparing, expectedBytes: 630_000_000),
                ]
            )
        )
        controller.updateState(downloadingState)
        #expect(!readingCard.progressBar.isHidden)
        #expect(readingCard.primaryButton.title == "Pause")
        _ = readingCard.primaryButton.target?.perform(readingCard.primaryButton.action, with: readingCard.primaryButton)
        #expect(actions.last == .pause(.reading))

        let dictationCard = try #require(controller.modelCards[.dictation])
        #expect(dictationCard.primaryButton.title == "Cancel")
        #expect(dictationCard.detailLabel.stringValue.contains("optimizes"))
        #expect(dictationCard.detailLabel.stringValue.contains("first time"))
        _ = dictationCard.primaryButton.target?.perform(dictationCard.primaryButton.action, with: dictationCard.primaryButton)
        #expect(actions.last == .cancel(.dictation))

        let failedState = SettingsViewState(
            models: SettingsModelsState(
                sharedFolderPath: "/tmp/models",
                rows: [
                    SettingsModelRowState(
                        id: .reading,
                        status: .failed(reason: "Network dropped.", canResume: true),
                        diskUsageBytes: 120_000_000,
                        expectedBytes: 420_000_000,
                        folderPath: "/tmp/models/ahampo-kokoro-v3"
                    ),
                    SettingsModelRowState(
                        id: .dictation,
                        status: .ready,
                        diskUsageBytes: 630_000_000,
                        expectedBytes: 630_000_000,
                        folderPath: "/tmp/models/ahampo-parakeet-ultra"
                    ),
                ]
            )
        )
        controller.updateState(failedState)
        #expect(readingCard.primaryButton.title == "Resume")
        #expect(!readingCard.removeButton.isHidden)
        _ = readingCard.primaryButton.target?.perform(readingCard.primaryButton.action, with: readingCard.primaryButton)
        #expect(actions.last == .resume(.reading))

        #expect(dictationCard.primaryButton.isHidden)
        #expect(!dictationCard.removeButton.isHidden)
        let prompt = controller.removalConfirmation(for: .dictation)
        #expect(prompt.title.contains("Parakeet Ultra"))
        #expect(prompt.message.contains("Parakeet Ultra"))
        #expect(prompt.message.contains("ahampo-parakeet-ultra"))
        #expect(prompt.message.contains("Whisper"))
        #expect(prompt.confirmTitle == "Remove")
        #expect(prompt.cancelTitle == "Cancel")
    }

    @Test("Voice preview callback triggers play and stop without real audio")
    func voicePreviewCallbacks() throws {
        let (defaults, suite) = try makeIsolatedDefaults()
        defer { removeDefaults(defaults, suite: suite) }
        var previewed: [ReadingVoice] = []
        var stopCount = 0
        let controller = SettingsWindowController(
            defaults: defaults,
            callbacks: SettingsCallbacks(
                onPreviewVoice: { voice in
                    previewed.append(voice)
                    return "Sample ready"
                },
                onStopVoicePreview: { stopCount += 1 }
            )
        )
        controller.selectPage(.speech)
        controller.previewVoicePopup.selectItem(withTag: Int(ReadingVoice.alex.rawValue))
        _ = controller.previewVoiceButton.target?.perform(controller.previewVoiceButton.action, with: controller.previewVoiceButton)
        #expect(previewed == [.alex])
        #expect(controller.voicePreviewLabel.stringValue == "Sample ready")
        controller.updateState(SettingsViewState(voicePreview: SettingsVoicePreviewState(playingVoice: .alex, message: "Playing")))
        #expect(controller.previewVoiceButton.title == "Stop")
        _ = controller.previewVoiceButton.target?.perform(controller.previewVoiceButton.action, with: controller.previewVoiceButton)
        #expect(stopCount == 1)
    }

    @Test("Opening Settings stays well under 50 ms on the main actor")
    func openPerformanceUnderFiftyMilliseconds() throws {
        let (defaults, suite) = try makeIsolatedDefaults()
        defer { removeDefaults(defaults, suite: suite) }
        let clock = ContinuousClock()
        let start = clock.now
        let controller = SettingsWindowController(defaults: defaults, initialPage: .capsule)
        controller.refreshPreferences()
        let elapsed = start.duration(to: clock.now)
        let milliseconds = Double(elapsed.components.seconds) * 1000.0
            + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000.0
        print("settings open ms (cold init capsule): \(String(format: "%.2f", milliseconds))")
        #expect(milliseconds < 50.0)

        let modelsStart = clock.now
        let modelsController = SettingsWindowController(defaults: defaults, initialPage: .models)
        modelsController.refreshPreferences()
        let modelsElapsed = modelsStart.duration(to: clock.now)
        let modelsMilliseconds = Double(modelsElapsed.components.seconds) * 1000.0
            + Double(modelsElapsed.components.attoseconds) / 1_000_000_000_000_000.0
        print("settings open ms (cold init models): \(String(format: "%.2f", modelsMilliseconds))")
        #expect(modelsMilliseconds < 50.0)
    }

    @Test("Keyboard loop and VoiceOver labels cover every interactive control on every page")
    func accessibilityAndKeyboardLoop() throws {
        let (defaults, suite) = try makeIsolatedDefaults()
        defer { removeDefaults(defaults, suite: suite) }
        let controller = SettingsWindowController(defaults: defaults)
        #expect(!(controller.navigation.accessibilityLabel() ?? "").isEmpty)
        for page in SettingsPage.allCases {
            controller.selectPage(page)
            let controls = controller.interactiveControls(on: page)
            #expect(!controls.isEmpty)
            for control in controls {
                let label = control.accessibilityLabel() ?? ""
                #expect(!label.isEmpty)
            }
            #expect(controller.navigation.nextKeyView != nil)
        }
    }

    @Test("Offscreen snapshots render light and dark and handle long Spanish labels at minimum size")
    func snapshotsRenderWithoutWindow() throws {
        let (defaults, suite) = try makeIsolatedDefaults()
        defer { removeDefaults(defaults, suite: suite) }
        let state = SettingsViewState(
            models: SettingsModelsState(
                sharedFolderPath: "/Users/owner/Library/Application Support/Local Speech Models",
                searchPaths: ["/Volumes/ExternalDisk/Shared Speech Models/Archive"],
                rows: [
                    SettingsModelRowState(
                        id: .reading,
                        status: .downloading(received: 180_000_000, expected: 420_000_000),
                        expectedBytes: 420_000_000,
                        folderPath: "/Users/owner/Library/Application Support/Local Speech Models/ahampo-kokoro-v3"
                    ),
                    SettingsModelRowState(
                        id: .dictation,
                        status: .ready,
                        diskUsageBytes: 630_000_000,
                        expectedBytes: 630_000_000,
                        folderPath: "/Users/owner/Library/Application Support/Local Speech Models/ahampo-parakeet-ultra"
                    ),
                ]
            )
        )
        let light = try #require(SettingsSnapshot.pngData(
            page: .models,
            defaults: defaults,
            state: state,
            appearance: CapsuleAppearance(isDark: false)
        ))
        let dark = try #require(SettingsSnapshot.pngData(
            page: .models,
            defaults: defaults,
            state: state,
            appearance: CapsuleAppearance(isDark: true)
        ))
        let stress = try #require(SettingsSnapshot.pngData(
            page: .speech,
            defaults: defaults,
            state: state,
            appearance: CapsuleAppearance(isDark: false),
            labels: .spanishStress,
            size: SettingsStyle.minimumWindowSize
        ))
        #expect(light.count > 1000)
        #expect(dark.count > 1000)
        #expect(stress.count > 1000)
        #expect(light != dark)
    }

    private func collectViews<T: NSView>(of type: T.Type, in root: NSView) -> [T] {
        var result: [T] = []
        if let match = root as? T {
            result.append(match)
        }
        for subview in root.subviews {
            result.append(contentsOf: collectViews(of: type, in: subview))
        }
        return result
    }
}
