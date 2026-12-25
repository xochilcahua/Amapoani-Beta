import AppKit
import AmapoaniCore
@testable import AmapoaniUI
import Foundation
import Testing

@MainActor
private final class ThemeRig {
    let suite = "local.amapoani.theme-tests.\(UUID().uuidString)"
    let defaults: UserDefaults
    let source = NSView()
    let controller: SettingsWindowController

    init() {
        _ = NSApplication.shared
        defaults = UserDefaults(suiteName: suite)!
        source.appearance = NSAppearance(named: .aqua)
        controller = SettingsWindowController(defaults: defaults)
        controller.window?.appearanceSource = source
    }

    isolated deinit {
        defaults.removePersistentDomain(forName: suite)
    }

    func system(_ name: NSAppearance.Name) async {
        source.appearance = NSAppearance(named: name)
        await settle()
    }

    func settle() async {
        for _ in 0..<200 {
            await Task.yield()
        }
    }

    func shows(dark: Bool, _ comment: Comment) {
        let palette = CapsulePalette.palette(for: CapsuleAppearance.system(isDark: dark))
        #expect(controller.currentAppearance.isDark == dark, comment)
        #expect(
            controller.window?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
                == (dark ? .darkAqua : .aqua), comment)
        #expect(controller.rootView.fillColor == SettingsStyle.windowBackground(for: palette), comment)
    }
}

@MainActor
@Test func settingsGoFromLightToSystemAndThenFollowTheSystemLive() async {
    let rig = ThemeRig()
    rig.controller.appearanceOverride = CapsuleAppearance.system(isDark: false)
    await rig.system(.darkAqua)
    rig.shows(dark: false, "pinned light")

    rig.controller.appearanceOverride = nil
    await rig.settle()
    rig.shows(dark: true, "system, dark")
    await rig.system(.aqua)
    rig.shows(dark: false, "switched to light")
    await rig.system(.darkAqua)
    rig.shows(dark: true, "switched to dark")
}

@MainActor
@Test(arguments: [false, true])
func aPinnedSettingsThemeStaysWhenTheSystemChanges(dark: Bool) async {
    let rig = ThemeRig()
    rig.controller.appearanceOverride = CapsuleAppearance.system(isDark: dark)
    for name in [NSAppearance.Name.darkAqua, .aqua, .darkAqua, .aqua] {
        await rig.system(name)
        rig.shows(dark: dark, "system \(name.rawValue)")
    }
}

@MainActor
@Test func theIconChoicesAreAutomaticBlueAndRedAndStoreTheSameValuesAsBefore() throws {
    let rig = ThemeRig()
    let popup = rig.controller.iconPopup
    let titles = popup.itemTitles
    #expect(Set(titles) == ["Automatic", "Blue", "Red"])
    #expect(titles.count == 3)
    for (title, stored) in [("Blue", 2), ("Red", 1), ("Automatic", 0)] {
        popup.selectItem(withTitle: title)
        let action = try #require(popup.action)
        #expect(NSApp.sendAction(action, to: popup.target, from: popup))
        #expect(rig.defaults.integer(forKey: PreferenceKey.iconStyle) == stored, "\(title)")
    }
    #expect(IconStyle.azul.rawValue == 2)
    #expect(IconStyle.rosa.rawValue == 1)
    #expect(SettingsFormatting.iconStyleLabel(.azul) == "Blue")
    #expect(SettingsFormatting.iconStyleLabel(.rosa) == "Red")
}
