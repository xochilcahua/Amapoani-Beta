import Foundation
import Synchronization

public enum ShortcutKeys {
    public static let a: UInt32 = 0
    public static let space: UInt32 = 49
    public static let f13: UInt32 = 105
    public static let escape: UInt32 = 53
    public static let commandModifier: UInt32 = 0x0100
    public static let shiftModifier: UInt32 = 0x0200
    public static let optionModifier: UInt32 = 0x0800
    public static let controlModifier: UInt32 = 0x1000
}

public final class Shortcuts: Sendable {
    private struct State: Sendable {
        var active: [ShortcutAction: HotKey] = [:]
    }

    private let events: any KeyEvents
    private let state = Mutex(State())

    public init(
        events: any KeyEvents,
        summon: @escaping @Sendable () -> Void,
        microphone: @escaping @Sendable () -> Void,
        read: @escaping @Sendable () -> Void = {},
        dictate: @escaping @Sendable () -> Void = {},
        toggleDraft: @escaping @Sendable () -> Void = {},
        escape: @escaping @Sendable () -> Void = {}
    ) {
        self.events = events
        events.setHandler { action in
            switch action {
            case .summon: summon()
            case .microphone: microphone()
            case .read: read()
            case .dictate: dictate()
            case .toggleDraft: toggleDraft()
            case .escape: escape()
            }
        }
    }

    public func bindSummon(option: Int) -> Bool {
        let hotKey: HotKey
        switch option {
        case 1:
            hotKey = HotKey(
                keyCode: ShortcutKeys.space,
                modifiers: ShortcutKeys.controlModifier | ShortcutKeys.shiftModifier
            )
        case 2:
            hotKey = HotKey(
                keyCode: ShortcutKeys.a,
                modifiers: ShortcutKeys.commandModifier | ShortcutKeys.controlModifier
            )
        default:
            hotKey = HotKey(
                keyCode: ShortcutKeys.space,
                modifiers: ShortcutKeys.optionModifier | ShortcutKeys.shiftModifier
            )
        }
        return bind(.summon, hotKey)
    }

    public func bindMicrophone(_ enabled: Bool) -> Bool {
        guard enabled else {
            _ = state.withLock { $0.active.removeValue(forKey: .microphone) }
            events.unregister(.microphone)
            return true
        }
        return bind(.microphone, HotKey(keyCode: ShortcutKeys.f13, modifiers: 0))
    }

    public func bindCommand(_ action: ShortcutAction, keyCode: UInt32, modifiers: UInt32) -> Bool {
        bind(action, HotKey(keyCode: keyCode, modifiers: modifiers))
    }

    public func unbindCommand(_ action: ShortcutAction) {
        guard state.withLock({ $0.active.removeValue(forKey: action) }) != nil else { return }
        events.unregister(action)
    }

    public func unbindAll() {
        state.withLock { $0.active.removeAll() }
        events.unregister(.summon)
        events.unregister(.microphone)
        events.unregister(.read)
        events.unregister(.dictate)
        events.unregister(.toggleDraft)
        events.unregister(.escape)
    }

    private func bind(_ action: ShortcutAction, _ hotKey: HotKey) -> Bool {
        let previous = state.withLock { locked -> HotKey? in
            let old = locked.active[action]
            locked.active[action] = hotKey
            return old
        }
        if previous == hotKey {
            return true
        }
        if previous != nil {
            events.unregister(action)
        }
        let registered = events.register(action, hotKey: hotKey)
        if !registered {
            _ = state.withLock { $0.active.removeValue(forKey: action) }
        }
        return registered
    }
}
