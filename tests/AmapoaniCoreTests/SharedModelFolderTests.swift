import AmapoaniCore
import Foundation
import Testing

@Test func untouchedPreferencesUseTheSharedLocalSpeechModelsFolder() throws {
    let suite = "local.ahampo.tests.folder.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let folder = Preferences(defaults: defaults).modelFolder
    #expect(folder.hasSuffix("/Library/Application Support/Local Speech Models"))
    #expect(folder == Preferences.defaultModelFolderPath)
}
