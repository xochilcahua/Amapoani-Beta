import Foundation
import Testing
import AmapoaniCore
@testable import AmapoaniUI

@MainActor
private func compactStateForKeys() -> CapsuleViewState {
    CapsuleViewState(
        state: .idle,
        phase: .idle,
        isVisible: true,
        enabledControls: [.microphone, .paste, .speaker])
}

@MainActor
private final class StepClock {
    var now: UInt64 = 0
}

@Suite("Command key code second audit")
@MainActor
struct CommandKeyCodeSecondAuditTests {
    @Test("Every Command key keeps its original key code")
    func originalKeyCodesSurvive() {
        let cases: [(key: String, keyCode: UInt16, modifiers: CapsuleModifiers)] = [
            ("\u{7f}", 51, .command),
            ("+", 24, [.command, .shift]),
            ("up", 126, .command),
            ("left", 123, .command),
        ]
        for item in cases {
            let action = CapsuleKeyRouter.action(
                for: CapsuleKeyInput(key: item.key, keyCode: item.keyCode, modifiers: item.modifiers),
                state: compactStateForKeys())
            #expect(
                action
                    == .passCommandKeyToFront(
                        key: item.key,
                        keyCode: item.keyCode,
                        modifiers: item.modifiers))
        }
    }

    @Test("A German or French letter keeps the physical key code")
    func layoutLetterKeepsTheKeyCode() {
        let action = CapsuleKeyRouter.action(
            for: CapsuleKeyInput(key: "ü", keyCode: 12, modifiers: .command),
            state: compactStateForKeys())
        #expect(action == .passCommandKeyToFront(key: "ü", keyCode: 12, modifiers: .command))
    }

    @Test("The wait ends as soon as the other app is front")
    func waitEndsWhenTheOtherAppArrives() async {
        let clock = StepClock()
        let ready = await CommandKeyForwarding.waitForOtherApplication(
            elapsedMilliseconds: { clock.now },
            isFrontmostSelf: { clock.now < 100 },
            sleep: { milliseconds in clock.now += milliseconds })
        #expect(ready)
        #expect(clock.now == 100)
    }

    @Test("The wait gives up after 300 milliseconds")
    func waitGivesUpAtTheLimit() async {
        let clock = StepClock()
        let ready = await CommandKeyForwarding.waitForOtherApplication(
            elapsedMilliseconds: { clock.now },
            isFrontmostSelf: { true },
            sleep: { milliseconds in clock.now += milliseconds })
        #expect(!ready)
        #expect(clock.now == CommandKeyForwarding.waitLimitMilliseconds)
    }
}
