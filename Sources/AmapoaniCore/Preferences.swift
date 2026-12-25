import Foundation

public enum PreferenceKey {
    public static let keepLoaded = "keepLoaded"
    public static let idleMinutes = "idleMinutes"
    public static let readingMinutes = "readingMinutes"
    public static let readingVoice = "readingVoice"
    public static let spanishReadingVoice = "spanishReadingVoice"
    public static let speechLanguage = "speechLanguage"
    public static let readingSpeedPercent = "readingSpeedPercent"
    public static let readingPauses = "readingPauses"
    public static let dictationMinutes = "dictationMinutes"
    public static let modelFolder = "modelFolder"
    public static let appearance = "appearance"
    public static let iconStyle = "iconStyle"
    public static let microphoneKeyShortcut = "microphoneKeyShortcut"
    public static let capsulePosition = "capsulePosition"
    public static let capsuleExpansion = "capsuleExpansion"
    public static let capsuleSizePercent = "capsuleSizePercent"
    public static let shortcut = "shortcut"
    public static let enabledEnglishVoices = "enabledEnglishVoices"
    public static let enabledReadingVoices = "enabledReadingVoices"
    public static let downloadedEnglishVoiceFiles = "downloadedEnglishVoiceFiles"
    public static let modelSearchLocations = "modelSearchLocations"
    public static let detachedModels = "detachedModels"
    public static let capsuleOrigin = "capsuleOrigin"
    public static let ownsMicrophoneKeyMapping = "ownsMicrophoneKeyMapping"
}

public struct Preferences {
    public static let defaultKeepLoaded = false
    public static let defaultIdleMinutes = 5
    public static let idleMinutesRange = 1...60
    public static let defaultReadingMinutes = 30
    public static let readingMinutesRange = 1...120
    public static let defaultDictationMinutes = 10
    public static let dictationMinutesRange = 1...60
    public static let defaultReadingSpeedPercent = 100
    public static let readingSpeedRange = 50...200
    public static let defaultReadingVoice = ReadingVoice.heart
    public static let defaultSpanishReadingVoice = ReadingVoice.alex
    public static let defaultSpeechLanguage = SpeechLanguage.automatic
    public static let defaultReadingPauses = ReadingPauseStyle.natural
    public static let defaultAppearance = AppearancePreference.system
    public static let defaultIconStyle = IconStyle.automatic
    public static let defaultMicrophoneKeyShortcut = false
    public static let defaultCapsulePosition = CapsulePosition.bottomCenter
    public static let defaultCapsuleExpansion = CapsuleExpansion.automatic
    public static let defaultCapsuleSizePercent = 100
    public static let capsuleSizeRange = 85...160
    public static let defaultShortcut = SummonShortcut.commandControlA

    public static var defaultModelFolderPath: String {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return NSHomeDirectory() + "/Library/Application Support/Local Speech Models"
        }
        return base.appendingPathComponent("Local Speech Models").path
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var keepLoaded: Bool {
        get { storedBool(PreferenceKey.keepLoaded) ?? Self.defaultKeepLoaded }
        set { defaults.set(newValue, forKey: PreferenceKey.keepLoaded) }
    }

    public var idleMinutes: Int {
        get { clamp(storedInt(PreferenceKey.idleMinutes) ?? Self.defaultIdleMinutes, to: Self.idleMinutesRange) }
        set { defaults.set(clamp(newValue, to: Self.idleMinutesRange), forKey: PreferenceKey.idleMinutes) }
    }

    public var readingMinutes: Int {
        get { clamp(storedInt(PreferenceKey.readingMinutes) ?? Self.defaultReadingMinutes, to: Self.readingMinutesRange) }
        set { defaults.set(clamp(newValue, to: Self.readingMinutesRange), forKey: PreferenceKey.readingMinutes) }
    }

    public var dictationMinutes: Int {
        get { clamp(storedInt(PreferenceKey.dictationMinutes) ?? Self.defaultDictationMinutes, to: Self.dictationMinutesRange) }
        set { defaults.set(clamp(newValue, to: Self.dictationMinutesRange), forKey: PreferenceKey.dictationMinutes) }
    }

    public var readingVoice: ReadingVoice {
        get { storedVoice(PreferenceKey.readingVoice) ?? Self.defaultReadingVoice }
        set { defaults.set(Int(newValue.rawValue), forKey: PreferenceKey.readingVoice) }
    }

    public var spanishReadingVoice: ReadingVoice {
        get { storedVoice(PreferenceKey.spanishReadingVoice) ?? Self.defaultSpanishReadingVoice }
        set { defaults.set(Int(newValue.rawValue), forKey: PreferenceKey.spanishReadingVoice) }
    }

    public var speechLanguage: SpeechLanguage {
        get { storedUInt8Enum(PreferenceKey.speechLanguage, default: Self.defaultSpeechLanguage) }
        set { defaults.set(Int(newValue.rawValue), forKey: PreferenceKey.speechLanguage) }
    }

    public var readingSpeedPercent: Int {
        get { clamp(storedInt(PreferenceKey.readingSpeedPercent) ?? Self.defaultReadingSpeedPercent, to: Self.readingSpeedRange) }
        set { defaults.set(clamp(newValue, to: Self.readingSpeedRange), forKey: PreferenceKey.readingSpeedPercent) }
    }

    public var readingPauses: ReadingPauseStyle {
        get { storedEnum(PreferenceKey.readingPauses, default: Self.defaultReadingPauses) }
        set { defaults.set(newValue.rawValue, forKey: PreferenceKey.readingPauses) }
    }

    public var modelFolder: String {
        get {
            if let value = defaults.object(forKey: PreferenceKey.modelFolder) as? String,
               !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return value
            }
            return Self.defaultModelFolderPath
        }
        set { defaults.set(newValue, forKey: PreferenceKey.modelFolder) }
    }

    public var appearance: AppearancePreference {
        get { storedEnum(PreferenceKey.appearance, default: Self.defaultAppearance) }
        set { defaults.set(newValue.rawValue, forKey: PreferenceKey.appearance) }
    }

    public var iconStyle: IconStyle {
        get { storedEnum(PreferenceKey.iconStyle, default: Self.defaultIconStyle) }
        set { defaults.set(newValue.rawValue, forKey: PreferenceKey.iconStyle) }
    }

    public var microphoneKeyShortcut: Bool {
        get { storedBool(PreferenceKey.microphoneKeyShortcut) ?? Self.defaultMicrophoneKeyShortcut }
        set { defaults.set(newValue, forKey: PreferenceKey.microphoneKeyShortcut) }
    }

    public var capsulePosition: CapsulePosition {
        get { storedEnum(PreferenceKey.capsulePosition, default: Self.defaultCapsulePosition) }
        set { defaults.set(newValue.rawValue, forKey: PreferenceKey.capsulePosition) }
    }

    public var capsuleExpansion: CapsuleExpansion {
        get { storedEnum(PreferenceKey.capsuleExpansion, default: Self.defaultCapsuleExpansion) }
        set { defaults.set(newValue.rawValue, forKey: PreferenceKey.capsuleExpansion) }
    }

    public var capsuleSizePercent: Int {
        get { clamp(storedInt(PreferenceKey.capsuleSizePercent) ?? Self.defaultCapsuleSizePercent, to: Self.capsuleSizeRange) }
        set { defaults.set(clamp(newValue, to: Self.capsuleSizeRange), forKey: PreferenceKey.capsuleSizePercent) }
    }

    public var shortcut: SummonShortcut {
        get { storedEnum(PreferenceKey.shortcut, default: Self.defaultShortcut) }
        set { defaults.set(newValue.rawValue, forKey: PreferenceKey.shortcut) }
    }

    public var enabledEnglishVoices: [ReadingVoice] {
        get { storedVoices(PreferenceKey.enabledEnglishVoices) ?? [Self.defaultReadingVoice] }
        set { defaults.set(newValue.map { Int($0.rawValue) }, forKey: PreferenceKey.enabledEnglishVoices) }
    }

    public var enabledReadingVoices: [ReadingVoice]? {
        get { storedVoices(PreferenceKey.enabledReadingVoices) }
        set {
            if let newValue {
                defaults.set(newValue.map { Int($0.rawValue) }, forKey: PreferenceKey.enabledReadingVoices)
            } else {
                defaults.removeObject(forKey: PreferenceKey.enabledReadingVoices)
            }
        }
    }

    public var downloadedEnglishVoiceFiles: [String] {
        get { storedStringArray(PreferenceKey.downloadedEnglishVoiceFiles) ?? [] }
        set { defaults.set(newValue, forKey: PreferenceKey.downloadedEnglishVoiceFiles) }
    }

    public var modelSearchLocations: [String] {
        get { storedStringArray(PreferenceKey.modelSearchLocations) ?? [] }
        set { defaults.set(newValue, forKey: PreferenceKey.modelSearchLocations) }
    }

    public var detachedModels: [String] {
        get { storedStringArray(PreferenceKey.detachedModels) ?? [] }
        set { defaults.set(newValue, forKey: PreferenceKey.detachedModels) }
    }

    public var capsuleOrigin: CapsuleOrigin? {
        get {
            guard let dictionary = defaults.object(forKey: PreferenceKey.capsuleOrigin) as? [String: Any],
                  let x = finiteDouble(dictionary["x"]),
                  let y = finiteDouble(dictionary["y"]) else {
                return nil
            }
            return CapsuleOrigin(x: x, y: y)
        }
        set {
            guard let newValue, newValue.x.isFinite, newValue.y.isFinite else {
                defaults.removeObject(forKey: PreferenceKey.capsuleOrigin)
                return
            }
            defaults.set(["x": newValue.x, "y": newValue.y], forKey: PreferenceKey.capsuleOrigin)
        }
    }

    public var ownsMicrophoneKeyMapping: Bool {
        get { storedBool(PreferenceKey.ownsMicrophoneKeyMapping) ?? false }
        set { defaults.set(newValue, forKey: PreferenceKey.ownsMicrophoneKeyMapping) }
    }

    public func clearCapsuleOrigin() {
        defaults.removeObject(forKey: PreferenceKey.capsuleOrigin)
    }

    private func clamp(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }

    private func storedInt(_ key: String) -> Int? {
        guard let value = defaults.object(forKey: key) else { return nil }
        guard let number = value as? NSNumber else { return nil }
        if CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
        return number.intValue
    }

    private func storedBool(_ key: String) -> Bool? {
        guard let value = defaults.object(forKey: key) else { return nil }
        guard let number = value as? NSNumber else { return nil }
        if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue }
        return nil
    }

    private func storedStringArray(_ key: String) -> [String]? {
        guard let value = defaults.object(forKey: key) else { return nil }
        guard let array = value as? [String] else { return nil }
        return array
    }

    private func storedVoices(_ key: String) -> [ReadingVoice]? {
        guard let value = defaults.object(forKey: key) else { return nil }
        guard let array = value as? [Int] else { return nil }
        return array.compactMap { raw in
            guard let byte = UInt8(exactly: raw) else { return nil }
            return ReadingVoice(rawValue: byte)
        }
    }

    private func storedVoice(_ key: String) -> ReadingVoice? {
        guard let value = storedInt(key), let byte = UInt8(exactly: value) else { return nil }
        return ReadingVoice(rawValue: byte)
    }

    private func storedEnum<T: RawRepresentable>(_ key: String, default fallback: T) -> T where T.RawValue == Int {
        guard let value = storedInt(key), let result = T(rawValue: value) else { return fallback }
        return result
    }

    private func storedUInt8Enum<T: RawRepresentable>(_ key: String, default fallback: T) -> T where T.RawValue == UInt8 {
        guard let value = storedInt(key), let byte = UInt8(exactly: value), let result = T(rawValue: byte) else { return fallback }
        return result
    }

    private func finiteDouble(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber else { return nil }
        if CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
        let result = number.doubleValue
        return result.isFinite ? result : nil
    }
}
