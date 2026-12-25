import Foundation
import AmapoaniCore

public enum ShellMenuBuilder {
    public static let speedPresets = [50, 75, 100, 125, 150, 175, 200]

    public static func entries(for state: ShellMenuState) -> [ShellMenuItem] {
        var items: [ShellMenuItem] = []

        let voiceItems: [ShellMenuItem]
        if state.voices.isEmpty {
            voiceItems = [ShellMenuItem(id: "voice.empty", title: "No voices", isEnabled: false)]
        } else {
            voiceItems = state.voices.map { voice in
                ShellMenuItem(
                    id: "voice.\(voice.rawValue)",
                    title: voice.label,
                    isSelected: voice == state.selectedVoice,
                    command: .voice(voice)
                )
            }
        }
        items.append(ShellMenuItem(id: "voice", title: "Voice", submenu: voiceItems))

        let clampedSpeed = min(max(state.speedPercent, Preferences.readingSpeedRange.lowerBound), Preferences.readingSpeedRange.upperBound)
        let speedItems = speedPresets.map { preset in
            ShellMenuItem(
                id: "speed.\(preset)",
                title: "\(preset)%",
                isSelected: preset == clampedSpeed,
                command: .speed(percent: preset)
            )
        }
        items.append(ShellMenuItem(id: "speed", title: "Speed", submenu: speedItems))

        let languageItems = SpeechLanguage.allCases.map { language in
            ShellMenuItem(
                id: "language.\(language.rawValue)",
                title: language.label,
                isSelected: language == state.language,
                command: .language(language)
            )
        }
        items.append(ShellMenuItem(id: "language", title: "Language", submenu: languageItems))

        if let mode = state.textMode {
            let target: ExpandedTextMode = mode == .followAlong ? .draft : .followAlong
            items.append(ShellMenuItem(
                id: "textMode",
                title: target == .draft ? "Draft" : "Follow Along",
                command: .textMode(target)
            ))
        }

        items.append(ShellMenuItem(
            id: "settings",
            title: "Settings…",
            isEnabled: state.settingsEnabled,
            command: .settings
        ))
        return items
    }

    public static func action(for command: ShellMenuCommand) -> CapsuleAction {
        switch command {
        case .voice(let voice): return .selectVoice(voice)
        case .speed(let percent): return .setSpeed(percent: percent)
        case .language(let language): return .setLanguage(language)
        case .textMode(let mode): return mode == .draft ? .showDraft : .showFollowAlong
        case .settings: return .openSettings
        }
    }

    public static func statusTooltip(
        summonOption: Int,
        summonAvailable: Bool,
        microphoneReady: Bool
    ) -> String {
        let clampedOption = CapsuleShortcuts.summonOptions.indices.contains(summonOption) ? summonOption : 0
        let parts = [
            microphoneReady ? "Microphone key" : nil,
            summonAvailable ? CapsuleShortcuts.summonOptions[clampedOption] : nil,
        ].compactMap { $0 }
        if parts.isEmpty { return "Show Capsule" }
        return "Show Capsule: " + parts.joined(separator: " or ")
    }
}
