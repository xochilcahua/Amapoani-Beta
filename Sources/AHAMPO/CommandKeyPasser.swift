import AppKit
import ApplicationServices
import CoreGraphics
import AmapoaniCore
import AmapoaniFeatures
import AmapoaniUI

@MainActor
final class SystemCommandKeyPasser: CommandKeyPassing {
    func passCommandKey(_ keyCode: UInt16, modifiers: CapsuleModifiers) async {
        guard AXIsProcessTrusted() else { return }
        guard let target = await frontmostTarget() else { return }
        guard let source = CGEventSource(stateID: .hidSystemState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: false) else {
            return
        }
        let flags = Self.eventFlags(for: modifiers)
        keyDown.flags = flags
        keyUp.flags = flags
        keyDown.postToPid(target.processIdentifier)
        keyUp.postToPid(target.processIdentifier)
    }

    private func frontmostTarget() async -> NSRunningApplication? {
        let selfPID = ProcessInfo.processInfo.processIdentifier
        let start = ContinuousClock.now
        let ready = await CommandKeyForwarding.waitForOtherApplication(
            elapsedMilliseconds: {
                let elapsed = ContinuousClock.now - start
                let milliseconds = elapsed.components.seconds * 1_000
                    + elapsed.components.attoseconds / 1_000_000_000_000_000
                return UInt64(max(0, milliseconds))
            },
            isFrontmostSelf: {
                guard let frontmost = NSWorkspace.shared.frontmostApplication else { return true }
                return frontmost.processIdentifier == selfPID || frontmost.isTerminated
            },
            sleep: { milliseconds in
                try? await Task.sleep(nanoseconds: milliseconds * 1_000_000)
            })
        guard ready,
              let frontmost = NSWorkspace.shared.frontmostApplication,
              !frontmost.isTerminated,
              frontmost.processIdentifier != selfPID else {
            return nil
        }
        return frontmost
    }

    static func eventFlags(for modifiers: CapsuleModifiers) -> CGEventFlags {
        var flags: CGEventFlags = []
        if modifiers.contains(.command) { flags.insert(.maskCommand) }
        if modifiers.contains(.control) { flags.insert(.maskControl) }
        if modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if modifiers.contains(.shift) { flags.insert(.maskShift) }
        return flags
    }
}
