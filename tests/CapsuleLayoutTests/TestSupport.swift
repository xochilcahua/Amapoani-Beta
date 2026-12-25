import AppKit
import AmapoaniCore
import AmapoaniUI
import Foundation

typealias TextRange = AmapoaniCore.TextRange

@MainActor
final class ActionLog {
    private(set) var actions: [CapsuleAction] = []

    func record(_ action: CapsuleAction) {
        actions.append(action)
    }

    func reset() {
        actions.removeAll()
    }

    var last: CapsuleAction? {
        actions.last
    }
}

final class FakeClock {
    var now: TimeInterval

    init(now: TimeInterval = 0) {
        self.now = now
    }

    func advance(_ seconds: TimeInterval) {
        now += seconds
    }
}

final class IsolatedDefaults {
    let suiteName: String
    let defaults: UserDefaults

    init() {
        suiteName = "local.ahampo.capsule-tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    deinit {
        defaults.removePersistentDomain(forName: suiteName)
    }

    var shortcuts: CapsuleShortcuts {
        CapsuleShortcuts(defaults: defaults)
    }
}

@MainActor
enum AppKitTestHost {
    static func prepare() {
        _ = NSApplication.shared
    }
}

enum Fixtures {
    @MainActor
    static func view() -> CapsuleView {
        AppKitTestHost.prepare()
        return CapsuleView()
    }

    static func compactState(_ state: CapsuleState = .idle, phase: CapsulePhase = .idle) -> CapsuleViewState {
        CapsuleViewState(state: state, phase: phase, isVisible: true, enabledControls: [.microphone, .paste, .speaker])
    }

    static let passage = """
    The harbor was quiet that morning, and the ferry had not yet left its dock. \
    A thin line of light moved slowly across the water while gulls circled above \
    the wooden pier. Everyone on the shore watched the horizon and waited for the \
    first signal from the lighthouse.
    """

    static func longPassage(characters: Int) -> String {
        let base = "The quick brown fox jumps over the lazy dog while the harbor sleeps. "
        var result = ""
        result.reserveCapacity(characters + base.utf8.count)
        while result.utf8.count < characters {
            result += base
        }
        return String(result.prefix(characters))
    }

    static func screen(width: CGFloat = 1440, height: CGFloat = 900) -> CapsuleScreen {
        let frame = CGRect(x: 0, y: 0, width: width, height: height)
        let visible = CGRect(x: 0, y: 0, width: width, height: height - 25)
        return CapsuleScreen(frame: frame, visibleFrame: visible)
    }
}
