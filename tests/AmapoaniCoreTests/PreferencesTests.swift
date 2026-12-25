import Foundation
import Testing
import AmapoaniCore

func makeTestDefaults() throws -> (defaults: UserDefaults, suite: String) {
    let suite = "local.amapoani.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    return (defaults, suite)
}

func cleanUpDefaults(_ defaults: UserDefaults, suite: String) {
    defaults.removePersistentDomain(forName: suite)
}

func fixtureDictionary() -> [String: Any] {
    [
        "keepLoaded": true,
        "idleMinutes": 17,
        "readingMinutes": 42,
        "readingVoice": 28,
        "spanishReadingVoice": 29,
        "speechLanguage": 2,
        "readingSpeedPercent": 135,
        "readingPauses": 1,
        "dictationMinutes": 23,
        "modelFolder": "/tmp/example models",
        "appearance": 2,
        "iconStyle": 2,
        "microphoneKeyShortcut": true,
        "capsulePosition": 2,
        "capsuleExpansion": 1,
        "shortcut": 1,
        "enabledEnglishVoices": [3, 2, 16],
        "enabledReadingVoices": [3, 2, 29],
        "downloadedEnglishVoiceFiles": ["/models/af_heart.bin", "/models/af_bella.bin"],
        "modelSearchLocations": ["/Volumes/Models", "/tmp/audio"],
        "detachedModels": ["reading:/Temp/one", "dictation:/Temp/two"],
        "capsuleOrigin": ["x": 120.5, "y": 240.25],
        "ownsMicrophoneKeyMapping": true
    ]
}

func applyFixture(_ fixture: [String: Any], to defaults: UserDefaults) {
    for (key, value) in fixture {
        defaults.set(value, forKey: key)
    }
}

@Test func readingVoiceRawValuesAreUnchanged() {
    #expect(ReadingVoice.heart.rawValue == 3)
    #expect(ReadingVoice.bella.rawValue == 2)
    #expect(ReadingVoice.michael.rawValue == 16)
    #expect(ReadingVoice.emma.rawValue == 21)
    #expect(ReadingVoice.dora.rawValue == 28)
    #expect(ReadingVoice.alex.rawValue == 29)
    #expect(ReadingVoice.allCases.count == 6)
}

@Test func newUserDefaultsAreHeartAndAlex() throws {
    let (defaults, suite) = try makeTestDefaults()
    defer { cleanUpDefaults(defaults, suite: suite) }
    let preferences = Preferences(defaults: defaults)
    #expect(preferences.readingVoice == .heart)
    #expect(preferences.spanishReadingVoice == .alex)
    #expect(preferences.keepLoaded == Preferences.defaultKeepLoaded)
    #expect(preferences.idleMinutes == Preferences.defaultIdleMinutes)
    #expect(preferences.readingMinutes == Preferences.defaultReadingMinutes)
    #expect(preferences.dictationMinutes == Preferences.defaultDictationMinutes)
    #expect(preferences.readingSpeedPercent == Preferences.defaultReadingSpeedPercent)
    #expect(preferences.speechLanguage == .automatic)
    #expect(preferences.readingPauses == .natural)
    #expect(preferences.appearance == .system)
    #expect(preferences.iconStyle == .automatic)
    #expect(preferences.microphoneKeyShortcut == false)
    #expect(preferences.capsulePosition == .bottomCenter)
    #expect(preferences.capsuleExpansion == .automatic)
    #expect(preferences.shortcut == .commandControlA)
    #expect(preferences.modelFolder == Preferences.defaultModelFolderPath)
    #expect(preferences.enabledEnglishVoices == [.heart])
    #expect(preferences.enabledReadingVoices == nil)
    #expect(preferences.downloadedEnglishVoiceFiles.isEmpty)
    #expect(preferences.modelSearchLocations.isEmpty)
    #expect(preferences.detachedModels.isEmpty)
    #expect(preferences.capsuleOrigin == nil)
    #expect(preferences.ownsMicrophoneKeyMapping == false)
}

@Test func fixtureStoredByCurrentAppReadsBackTheSame() throws {
    let (defaults, suite) = try makeTestDefaults()
    defer { cleanUpDefaults(defaults, suite: suite) }
    applyFixture(fixtureDictionary(), to: defaults)
    let preferences = Preferences(defaults: defaults)
    #expect(preferences.keepLoaded == true)
    #expect(preferences.idleMinutes == 17)
    #expect(preferences.readingMinutes == 42)
    #expect(preferences.readingVoice == .dora)
    #expect(preferences.spanishReadingVoice == .alex)
    #expect(preferences.speechLanguage == .spanish)
    #expect(preferences.readingSpeedPercent == 135)
    #expect(preferences.readingPauses == .compressed)
    #expect(preferences.dictationMinutes == 23)
    #expect(preferences.modelFolder == "/tmp/example models")
    #expect(preferences.appearance == .dark)
    #expect(preferences.iconStyle == .azul)
    #expect(preferences.microphoneKeyShortcut == true)
    #expect(preferences.capsulePosition == .topRight)
    #expect(preferences.capsuleExpansion == .downward)
    #expect(preferences.shortcut == .controlShiftSpace)
    #expect(preferences.enabledEnglishVoices == [.heart, .bella, .michael])
    #expect(preferences.enabledReadingVoices == [.heart, .bella, .alex])
    #expect(preferences.downloadedEnglishVoiceFiles == ["/models/af_heart.bin", "/models/af_bella.bin"])
    #expect(preferences.modelSearchLocations == ["/Volumes/Models", "/tmp/audio"])
    #expect(preferences.detachedModels == ["reading:/Temp/one", "dictation:/Temp/two"])
    #expect(preferences.capsuleOrigin == CapsuleOrigin(x: 120.5, y: 240.25))
    #expect(preferences.ownsMicrophoneKeyMapping == true)
}

@Test func storedDoraStaysDora() throws {
    let (defaults, suite) = try makeTestDefaults()
    defer { cleanUpDefaults(defaults, suite: suite) }
    defaults.set(Int(ReadingVoice.dora.rawValue), forKey: "readingVoice")
    let preferences = Preferences(defaults: defaults)
    #expect(preferences.readingVoice == .dora)
}

@Test func readingPreferencesWritesNothing() throws {
    let (defaults, suite) = try makeTestDefaults()
    defer { cleanUpDefaults(defaults, suite: suite) }
    applyFixture(fixtureDictionary(), to: defaults)
    let before = defaults.persistentDomain(forName: suite) as NSDictionary?
    let preferences = Preferences(defaults: defaults)
    _ = preferences.keepLoaded
    _ = preferences.idleMinutes
    _ = preferences.readingMinutes
    _ = preferences.readingVoice
    _ = preferences.spanishReadingVoice
    _ = preferences.speechLanguage
    _ = preferences.readingSpeedPercent
    _ = preferences.readingPauses
    _ = preferences.dictationMinutes
    _ = preferences.modelFolder
    _ = preferences.appearance
    _ = preferences.iconStyle
    _ = preferences.microphoneKeyShortcut
    _ = preferences.capsulePosition
    _ = preferences.capsuleExpansion
    _ = preferences.shortcut
    _ = preferences.enabledEnglishVoices
    _ = preferences.enabledReadingVoices
    _ = preferences.downloadedEnglishVoiceFiles
    _ = preferences.modelSearchLocations
    _ = preferences.detachedModels
    _ = preferences.capsuleOrigin
    _ = preferences.ownsMicrophoneKeyMapping
    let after = defaults.persistentDomain(forName: suite) as NSDictionary?
    #expect(before == after)
}

@Test func everyKeyHandlesMinusOneZeroAndNineNinetyNine() throws {
    for value in [-1, 0, 999] {
        try checkRawValues(value)
    }
}

func checkRawValues(_ value: Int) throws {
    let (defaults, suite) = try makeTestDefaults()
    defer { cleanUpDefaults(defaults, suite: suite) }
    for key in preferenceKeys {
        defaults.set(value, forKey: key)
    }
    let p = Preferences(defaults: defaults)
    #expect((1...60).contains(p.idleMinutes))
    #expect((1...120).contains(p.readingMinutes))
    #expect((1...60).contains(p.dictationMinutes))
    #expect((50...200).contains(p.readingSpeedPercent))
    #expect(ReadingVoice.allCases.contains(p.readingVoice))
    #expect(ReadingVoice.allCases.contains(p.spanishReadingVoice))
    #expect(SpeechLanguage.allCases.contains(p.speechLanguage))
    #expect(ReadingPauseStyle.allCases.contains(p.readingPauses))
    #expect(AppearancePreference.allCases.contains(p.appearance))
    #expect(IconStyle.allCases.contains(p.iconStyle))
    #expect(CapsulePosition.allCases.contains(p.capsulePosition))
    #expect(CapsuleExpansion.allCases.contains(p.capsuleExpansion))
    #expect(SummonShortcut.allCases.contains(p.shortcut))
    #expect(!p.modelFolder.isEmpty)
    #expect(p.enabledEnglishVoices.allSatisfy { ReadingVoice.allCases.contains($0) })
    #expect(p.enabledReadingVoices?.allSatisfy { ReadingVoice.allCases.contains($0) } ?? true)
    #expect(p.downloadedEnglishVoiceFiles.allSatisfy { !$0.isEmpty } || p.downloadedEnglishVoiceFiles.isEmpty)
    #expect(p.modelSearchLocations.allSatisfy { !$0.isEmpty } || p.modelSearchLocations.isEmpty)
    #expect(p.detachedModels.allSatisfy { !$0.isEmpty } || p.detachedModels.isEmpty)
    if let origin = p.capsuleOrigin {
        #expect(origin.x.isFinite)
        #expect(origin.y.isFinite)
    }
    if value == 0 {
        #expect(p.speechLanguage == .automatic)
        #expect(p.readingPauses == .natural)
        #expect(p.appearance == .system)
        #expect(p.iconStyle == .automatic)
        #expect(p.capsulePosition == .topLeft)
        #expect(p.capsuleExpansion == .upward)
        #expect(p.shortcut == .optionShiftSpace)
    }
    if value == -1 || value == 999 {
        #expect(p.readingVoice == .heart)
        #expect(p.spanishReadingVoice == .alex)
        #expect(p.speechLanguage == .automatic)
        #expect(p.readingPauses == .natural)
        #expect(p.appearance == .system)
        #expect(p.iconStyle == .automatic)
        #expect(p.capsulePosition == .bottomCenter)
        #expect(p.capsuleExpansion == .automatic)
        #expect(p.shortcut == .commandControlA)
        #expect(p.capsuleOrigin == nil)
        #expect(p.enabledReadingVoices == nil)
        #expect(p.downloadedEnglishVoiceFiles.isEmpty)
        #expect(p.modelSearchLocations.isEmpty)
        #expect(p.detachedModels.isEmpty)
        #expect(p.modelFolder == Preferences.defaultModelFolderPath)
    }
}

let preferenceKeys: [String] = [
    "keepLoaded",
    "idleMinutes",
    "readingMinutes",
    "readingVoice",
    "spanishReadingVoice",
    "speechLanguage",
    "readingSpeedPercent",
    "readingPauses",
    "dictationMinutes",
    "modelFolder",
    "appearance",
    "iconStyle",
    "microphoneKeyShortcut",
    "capsulePosition",
    "capsuleExpansion",
    "shortcut",
    "enabledEnglishVoices",
    "enabledReadingVoices",
    "downloadedEnglishVoiceFiles",
    "modelSearchLocations",
    "detachedModels",
    "capsuleOrigin",
    "ownsMicrophoneKeyMapping"
]

@Test func everyKeyHandlesWrongType() throws {
    let (defaults, suite) = try makeTestDefaults()
    defer { cleanUpDefaults(defaults, suite: suite) }
    for key in preferenceKeys {
        if key == "modelFolder" {
            defaults.set(999, forKey: key)
        } else {
            defaults.set("not a valid value", forKey: key)
        }
    }
    let p = Preferences(defaults: defaults)
    #expect(p.idleMinutes == Preferences.defaultIdleMinutes)
    #expect(p.readingMinutes == Preferences.defaultReadingMinutes)
    #expect(p.dictationMinutes == Preferences.defaultDictationMinutes)
    #expect(p.readingSpeedPercent == Preferences.defaultReadingSpeedPercent)
    #expect(p.readingVoice == .heart)
    #expect(p.spanishReadingVoice == .alex)
    #expect(p.speechLanguage == .automatic)
    #expect(p.readingPauses == .natural)
    #expect(p.appearance == .system)
    #expect(p.iconStyle == .automatic)
    #expect(p.capsulePosition == .bottomCenter)
    #expect(p.capsuleExpansion == .automatic)
    #expect(p.shortcut == .commandControlA)
    #expect(p.modelFolder == Preferences.defaultModelFolderPath)
    #expect(p.enabledEnglishVoices == [.heart])
    #expect(p.enabledReadingVoices == nil)
    #expect(p.downloadedEnglishVoiceFiles.isEmpty)
    #expect(p.modelSearchLocations.isEmpty)
    #expect(p.detachedModels.isEmpty)
    #expect(p.capsuleOrigin == nil)
    #expect(p.keepLoaded == false)
    #expect(p.microphoneKeyShortcut == false)
    #expect(p.ownsMicrophoneKeyMapping == false)
}

@Test func everyKeyHandlesMissingKey() throws {
    let (defaults, suite) = try makeTestDefaults()
    defer { cleanUpDefaults(defaults, suite: suite) }
    let p = Preferences(defaults: defaults)
    #expect(p.keepLoaded == false)
    #expect(p.idleMinutes == 5)
    #expect(p.readingMinutes == 30)
    #expect(p.dictationMinutes == 10)
    #expect(p.readingVoice == .heart)
    #expect(p.spanishReadingVoice == .alex)
    #expect(p.speechLanguage == .automatic)
    #expect(p.readingSpeedPercent == 100)
    #expect(p.readingPauses == .natural)
    #expect(p.modelFolder == Preferences.defaultModelFolderPath)
    #expect(p.appearance == .system)
    #expect(p.iconStyle == .automatic)
    #expect(p.microphoneKeyShortcut == false)
    #expect(p.capsulePosition == .bottomCenter)
    #expect(p.capsuleExpansion == .automatic)
    #expect(p.shortcut == .commandControlA)
    #expect(p.enabledEnglishVoices == [.heart])
    #expect(p.enabledReadingVoices == nil)
    #expect(p.downloadedEnglishVoiceFiles.isEmpty)
    #expect(p.modelSearchLocations.isEmpty)
    #expect(p.detachedModels.isEmpty)
    #expect(p.capsuleOrigin == nil)
    #expect(p.ownsMicrophoneKeyMapping == false)
}

@Test func capsuleOriginRoundTripsAndClears() throws {
    let (defaults, suite) = try makeTestDefaults()
    defer { cleanUpDefaults(defaults, suite: suite) }
    defaults.set(["x": 12.25, "y": -34.5], forKey: "capsuleOrigin")
    let p = Preferences(defaults: defaults)
    #expect(p.capsuleOrigin == CapsuleOrigin(x: 12.25, y: -34.5))
    defaults.set(["x": 12, "y": "bad"], forKey: "capsuleOrigin")
    #expect(p.capsuleOrigin == nil)
    defaults.set(["x": 12.25, "y": -34.5], forKey: "capsuleOrigin")
    p.clearCapsuleOrigin()
    #expect(p.capsuleOrigin == nil)
    #expect(defaults.object(forKey: "capsuleOrigin") == nil)
}

@Test func enabledVoicesDecodeStoredRawValues() throws {
    let (defaults, suite) = try makeTestDefaults()
    defer { cleanUpDefaults(defaults, suite: suite) }
    defaults.set([Int(ReadingVoice.bella.rawValue), Int(ReadingVoice.alex.rawValue), 999, -1], forKey: "enabledReadingVoices")
    let p = Preferences(defaults: defaults)
    #expect(p.enabledReadingVoices == [.bella, .alex])
    defaults.set([Int(ReadingVoice.heart.rawValue), Int(ReadingVoice.bella.rawValue)], forKey: "enabledEnglishVoices")
    #expect(p.enabledEnglishVoices == [.heart, .bella])
}
