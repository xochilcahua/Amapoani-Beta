import Foundation
import Testing
import AmapoaniCore

private func shortcutEvent(
    _ key: String,
    modifiers: CapsuleModifiers = .control,
    isRepeat: Bool = false,
    keyCode: UInt16 = 0
) -> CapsuleShortcutEvent {
    CapsuleShortcutEvent(keyCode: keyCode, key: key, modifiers: modifiers, isRepeat: isRepeat)
}

@Test func shortcutDefaultsMatchTheRegressionCases() throws {
    let (defaults, suite) = try makeTestDefaults()
    defer { cleanUpDefaults(defaults, suite: suite) }
    let shortcuts = CapsuleShortcuts(defaults: defaults)
    #expect(shortcuts.hint(for: .dictate) == "⌃D")
    #expect(shortcuts.command(for: shortcutEvent("s")) == .read)
    #expect(shortcuts.command(for: shortcutEvent("D")) == .dictate)
    #expect(shortcuts.command(for: shortcutEvent("e")) == .editDraft)
    #expect(shortcuts.command(for: shortcutEvent("S", modifiers: .shift)) == nil)
    #expect(shortcuts.command(for: shortcutEvent("s", modifiers: [.control, .shift])) == nil)
    #expect(shortcuts.command(for: shortcutEvent("c")) == .copyDraft)
    #expect(shortcuts.command(for: shortcutEvent("k")) == .clearDraft)
    #expect(CapsuleCommand.clearDraft.worksInEditor)
    #expect(shortcuts.command(for: shortcutEvent("t")) == .toggleDraft)
    #expect(CapsuleCommand.toggleDraft.worksInEditor)
    #expect(shortcuts.command(for: shortcutEvent("s", modifiers: .option)) == nil)
}

@Test func shortcutStoredBindingsAreReadAndConflictChecked() throws {
    let (defaults, suite) = try makeTestDefaults()
    defer { cleanUpDefaults(defaults, suite: suite) }
    defaults.set(["read": "c", "dictate": "k"], forKey: "capsuleCommandKeys")
    let shortcuts = CapsuleShortcuts(defaults: defaults)
    #expect(shortcuts.command(for: shortcutEvent("c")) == .read)
    #expect(shortcuts.command(for: shortcutEvent("k")) == .dictate)
    let keys = Set(CapsuleCommand.allCases.map { shortcuts.key(for: $0) })
    #expect(keys.count == 6)
    shortcuts.reset()
    #expect(shortcuts.command(for: shortcutEvent("s")) == .read)
    #expect(shortcuts.command(for: shortcutEvent("d")) == .dictate)
}

@Test func shortcutOptionModifierAndRemapping() throws {
    let (defaults, suite) = try makeTestDefaults()
    defer { cleanUpDefaults(defaults, suite: suite) }
    var shortcuts = CapsuleShortcuts(defaults: defaults)
    shortcuts.modifier = .option
    shortcuts.setKey("r", for: .read)
    shortcuts.setKey("r", for: .dictate)
    let reloaded = CapsuleShortcuts(defaults: defaults)
    #expect(reloaded.hint(for: .read) == "⌥R")
    #expect(reloaded.command(for: shortcutEvent("r", modifiers: .option)) == .read)
    #expect(reloaded.command(for: shortcutEvent("d", modifiers: .option)) == .dictate)
    #expect(reloaded.command(for: shortcutEvent("s", modifiers: .option)) == nil)
    #expect(reloaded.command(for: shortcutEvent("r", modifiers: .control)) == nil)
}

@Test func shortcutResetRestoresDefaults() throws {
    let (defaults, suite) = try makeTestDefaults()
    defer { cleanUpDefaults(defaults, suite: suite) }
    var shortcuts = CapsuleShortcuts(defaults: defaults)
    shortcuts.modifier = .option
    shortcuts.setKey("r", for: .read)
    shortcuts.reset()
    #expect(shortcuts.command(for: shortcutEvent("s", modifiers: .control)) == .read)
    #expect(shortcuts.command(for: shortcutEvent("r", modifiers: .option)) == nil)
    #expect(shortcuts.modifier == .control)
    #expect(shortcuts.hint(for: .dictate) == "⌃D")
}

@Test func shortcutKeysAreStoredUnderCurrentKeys() throws {
    let (defaults, suite) = try makeTestDefaults()
    defer { cleanUpDefaults(defaults, suite: suite) }
    var shortcuts = CapsuleShortcuts(defaults: defaults)
    shortcuts.modifier = .option
    #expect(defaults.integer(forKey: "capsuleCommandModifier") == CapsuleModifier.option.rawValue)
    shortcuts.setKey("r", for: .read)
    let saved = defaults.dictionary(forKey: "capsuleCommandKeys") as? [String: String]
    #expect(saved?["read"] == "r")
    shortcuts.reset()
    #expect(defaults.object(forKey: "capsuleCommandModifier") == nil)
    #expect(defaults.object(forKey: "capsuleCommandKeys") == nil)
}

@Test func shortcutRejectsInvalidKeyAndKeepsLowercaseMatching() throws {
    let (defaults, suite) = try makeTestDefaults()
    defer { cleanUpDefaults(defaults, suite: suite) }
    let shortcuts = CapsuleShortcuts(defaults: defaults)
    let before = shortcuts.key(for: .read)
    shortcuts.setKey("1", for: .read)
    #expect(shortcuts.key(for: .read) == before)
    #expect(shortcuts.command(for: shortcutEvent("S")) == .read)
    #expect(CapsuleModifiers.shortcutModifiers.contains(.command))
    #expect(CapsuleModifiers.shortcutModifiers.contains(.option))
    #expect(CapsuleModifiers.shortcutModifiers.contains(.shift))
    #expect(CapsuleModifiers.shortcutModifiers.contains(.control))
    #expect(CapsuleModifier.control.flag == .control)
    #expect(CapsuleModifier.option.flag == .option)
    #expect(CapsuleShortcuts.summonOptions.count == 3)
    #expect(CapsuleShortcuts.keys.count == 26)
}
