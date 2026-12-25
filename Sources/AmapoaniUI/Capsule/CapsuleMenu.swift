import AppKit
import AmapoaniCore
import Foundation

public enum CapsuleMenuCommand: Equatable, Sendable {
    case voice(ReadingVoice)
    case speed(percent: Int)
    case language(SpeechLanguage)
    case textMode(ExpandedTextMode)
    case settings
}

public struct CapsuleMenuItemModel: Equatable, Sendable {
    public let id: String
    public let title: String
    public let command: CapsuleMenuCommand?
    public let isSelected: Bool
    public let isEnabled: Bool
    public let submenu: [CapsuleMenuItemModel]
    public let keyEquivalent: String
    public let modifiers: CapsuleModifiers

    public init(
        id: String,
        title: String,
        command: CapsuleMenuCommand? = nil,
        isSelected: Bool = false,
        isEnabled: Bool = true,
        submenu: [CapsuleMenuItemModel] = [],
        keyEquivalent: String = "",
        modifiers: CapsuleModifiers = []
    ) {
        self.id = id
        self.title = title
        self.command = command
        self.isSelected = isSelected
        self.isEnabled = isEnabled
        self.submenu = submenu
        self.keyEquivalent = keyEquivalent
        self.modifiers = modifiers
    }
}

public struct CapsuleMenuModel: Equatable, Sendable {
    public var voices: [ReadingVoice]
    public var selectedVoice: ReadingVoice
    public var speedPercent: Int
    public var speedPresets: [Int]
    public var language: SpeechLanguage
    public var textMode: ExpandedTextMode?
    public var settingsEnabled: Bool

    public init(
        voices: [ReadingVoice] = ReadingVoice.allCases,
        selectedVoice: ReadingVoice = .heart,
        speedPercent: Int = 100,
        speedPresets: [Int] = CapsuleMenu.defaultSpeedPresets,
        language: SpeechLanguage = .automatic,
        textMode: ExpandedTextMode? = nil,
        settingsEnabled: Bool = true
    ) {
        self.voices = voices
        self.selectedVoice = selectedVoice
        self.speedPercent = speedPercent
        self.speedPresets = speedPresets
        self.language = language
        self.textMode = textMode
        self.settingsEnabled = settingsEnabled
    }
}

public enum CapsuleMenu {
    public static let speedRange: ClosedRange<Int> = 50...200
    public static let defaultSpeedPresets: [Int] = [50, 75, 100, 125, 150, 175, 200]

    public static func entries(for model: CapsuleMenuModel) -> [CapsuleMenuItemModel] {
        var items: [CapsuleMenuItemModel] = []

        let voiceItems: [CapsuleMenuItemModel]
        if model.voices.isEmpty {
            voiceItems = [CapsuleMenuItemModel(id: "voice.empty", title: "No voices", isEnabled: false)]
        } else {
            voiceItems = model.voices.map { voice in
                CapsuleMenuItemModel(
                    id: "voice.\(voice.rawValue)",
                    title: voice.label,
                    command: .voice(voice),
                    isSelected: voice == model.selectedVoice
                )
            }
        }
        items.append(CapsuleMenuItemModel(id: "voice", title: "Voice", submenu: voiceItems))

        let normalizedSpeed = min(max(model.speedPercent, speedRange.lowerBound), speedRange.upperBound)
        var presets = Array(Set(model.speedPresets.filter { speedRange.contains($0) })).sorted()
        if presets.isEmpty {
            presets = [100]
        }
        let speedItems = presets.map { preset in
            CapsuleMenuItemModel(
                id: "speed.\(preset)",
                title: "\(preset)%",
                command: .speed(percent: preset),
                isSelected: preset == normalizedSpeed
            )
        }
        items.append(CapsuleMenuItemModel(id: "speed", title: "Speed", submenu: speedItems))

        let languageItems = SpeechLanguage.allCases.map { language in
            CapsuleMenuItemModel(
                id: "language.\(language.rawValue)",
                title: language.label,
                command: .language(language),
                isSelected: language == model.language
            )
        }
        items.append(CapsuleMenuItemModel(id: "language", title: "Language", submenu: languageItems))

        if let mode = model.textMode {
            let target: ExpandedTextMode = mode == .followAlong ? .draft : .followAlong
            items.append(CapsuleMenuItemModel(
                id: "textMode",
                title: target == .draft ? "Draft" : "Follow Along",
                command: .textMode(target),
                isSelected: false
            ))
        }

        items.append(CapsuleMenuItemModel(
            id: "settings",
            title: "Settings…",
            command: .settings,
            isEnabled: model.settingsEnabled,
            keyEquivalent: ",",
            modifiers: .command
        ))
        return items
    }

    public static func action(for command: CapsuleMenuCommand) -> CapsuleAction {
        switch command {
        case .voice(let voice): return .selectVoice(voice)
        case .speed(let percent): return .setSpeed(percent: percent)
        case .language(let language): return .setLanguage(language)
        case .textMode(let mode): return mode == .draft ? .showDraft : .showFollowAlong
        case .settings: return .openSettings
        }
    }
}

@MainActor
public final class CapsuleMenuController: NSObject {
    public let menu: NSMenu
    public private(set) var model: CapsuleMenuModel
    public private(set) var entries: [CapsuleMenuItemModel]
    public var onCommand: ((CapsuleMenuCommand) -> Void)?
    private var commandSlots: [CapsuleMenuCommand] = []

    public init(model: CapsuleMenuModel = CapsuleMenuModel()) {
        self.model = model
        entries = CapsuleMenu.entries(for: model)
        menu = NSMenu(title: "")
        menu.autoenablesItems = false
        super.init()
        rebuildMenu()
    }

    public func update(_ model: CapsuleMenuModel) {
        guard self.model != model else { return }
        self.model = model
        entries = CapsuleMenu.entries(for: model)
        rebuildMenu()
    }

    public func perform(_ command: CapsuleMenuCommand) {
        onCommand?(command)
    }

    private func rebuildMenu() {
        menu.removeAllItems()
        commandSlots.removeAll()
        var insertedContent = false
        for entry in entries {
            if entry.id == "settings", insertedContent {
                menu.addItem(.separator())
            }
            let item = NSMenuItem(title: entry.title, action: nil, keyEquivalent: entry.keyEquivalent)
            item.keyEquivalentModifierMask = modifierFlags(from: entry.modifiers)
            item.state = entry.isSelected ? .on : .off
            item.isEnabled = entry.isEnabled
            if entry.submenu.isEmpty {
                if let command = entry.command {
                    item.target = self
                    item.action = #selector(invoke(_:))
                    item.tag = register(command)
                }
            } else {
                let submenu = NSMenu(title: entry.title)
                submenu.autoenablesItems = false
                for child in entry.submenu {
                    let childItem = NSMenuItem(title: child.title, action: nil, keyEquivalent: child.keyEquivalent)
                    childItem.keyEquivalentModifierMask = modifierFlags(from: child.modifiers)
                    childItem.state = child.isSelected ? .on : .off
                    childItem.isEnabled = child.isEnabled
                    if let command = child.command {
                        childItem.target = self
                        childItem.action = #selector(invoke(_:))
                        childItem.tag = register(command)
                    }
                    submenu.addItem(childItem)
                }
                item.submenu = submenu
            }
            menu.addItem(item)
            insertedContent = true
        }
    }

    private func register(_ command: CapsuleMenuCommand) -> Int {
        commandSlots.append(command)
        return commandSlots.count - 1
    }

    private func modifierFlags(from modifiers: CapsuleModifiers) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers.contains(.control) { flags.insert(.control) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        if modifiers.contains(.command) { flags.insert(.command) }
        return flags
    }

    @objc private func invoke(_ sender: NSMenuItem) {
        guard commandSlots.indices.contains(sender.tag) else { return }
        perform(commandSlots[sender.tag])
    }
}
