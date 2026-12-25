import Foundation

public struct CapsuleModifiers: OptionSet, Hashable, Sendable {
    public let rawValue: UInt

    public init(rawValue: UInt) {
        self.rawValue = rawValue
    }

    public static let control = CapsuleModifiers(rawValue: 1 << 0)
    public static let option = CapsuleModifiers(rawValue: 1 << 1)
    public static let shift = CapsuleModifiers(rawValue: 1 << 2)
    public static let command = CapsuleModifiers(rawValue: 1 << 3)
    public static let shortcutModifiers: CapsuleModifiers = [.control, .option, .shift, .command]
}

public struct CapsuleShortcutEvent: Equatable, Sendable {
    public let keyCode: UInt16
    public let key: String
    public let modifiers: CapsuleModifiers
    public let isRepeat: Bool

    public init(
        keyCode: UInt16 = 0,
        key: String,
        modifiers: CapsuleModifiers = [],
        isRepeat: Bool = false
    ) {
        self.keyCode = keyCode
        self.key = key
        self.modifiers = modifiers
        self.isRepeat = isRepeat
    }
}

extension CapsuleModifier {
    public var flag: CapsuleModifiers {
        self == .control ? .control : .option
    }
}

public struct CapsuleShortcuts {
    public typealias Modifier = CapsuleModifier

    public static let keys: [String] = "abcdefghijklmnopqrstuvwxyz".map(String.init)
    public static let shortcutModifiers: CapsuleModifiers = [.control, .option, .shift, .command]
    public static let summonOptions = ["Option–Shift–Space", "Control–Shift–Space", "Command–Control–A"]
    public static let modifierKey = "capsuleCommandModifier"
    public static let bindingsKey = "capsuleCommandKeys"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var modifier: CapsuleModifier {
        get { CapsuleModifier(rawValue: defaults.integer(forKey: Self.modifierKey)) ?? .control }
        set { defaults.set(newValue.rawValue, forKey: Self.modifierKey) }
    }

    private var bindings: [String: String] {
        let saved = defaults.dictionary(forKey: Self.bindingsKey) as? [String: String] ?? [:]
        var result: [String: String] = [:]
        var used = Set<String>()
        for command in CapsuleCommand.allCases {
            if let key = saved[command.rawValue], Self.keys.contains(key), used.insert(key).inserted {
                result[command.rawValue] = key
            }
        }
        for command in CapsuleCommand.allCases where result[command.rawValue] == nil {
            let key = ([command.defaultKey] + Self.keys).first { !used.contains($0) }!
            result[command.rawValue] = key
            used.insert(key)
        }
        return result
    }

    public func key(for command: CapsuleCommand) -> String {
        bindings[command.rawValue] ?? command.defaultKey
    }

    public func setKey(_ key: String, for command: CapsuleCommand) {
        let normalized = key.lowercased()
        guard Self.keys.contains(normalized) else { return }
        var updated = bindings
        guard !updated.contains(where: { $0.key != command.rawValue && $0.value == normalized }) else { return }
        updated[command.rawValue] = normalized
        defaults.set(updated, forKey: Self.bindingsKey)
    }

    public func reset() {
        defaults.removeObject(forKey: Self.modifierKey)
        defaults.removeObject(forKey: Self.bindingsKey)
    }

    public func hint(for command: CapsuleCommand) -> String {
        modifier.symbol + key(for: command).uppercased()
    }

    public func command(for event: CapsuleShortcutEvent) -> CapsuleCommand? {
        guard event.modifiers.intersection(Self.shortcutModifiers) == modifier.flag else { return nil }
        let key = event.key.lowercased()
        guard Self.keys.contains(key) else { return nil }
        let current = bindings
        return CapsuleCommand.allCases.first { current[$0.rawValue] == key }
    }
}
