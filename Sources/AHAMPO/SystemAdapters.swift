import AppKit
import CoreFoundation
import Foundation
import Synchronization
import AmapoaniCore
import AmapoaniDesktop
import AmapoaniFeatures

@MainActor
final class SystemShellClock: ShellClock {
    private var timer: Timer?

    var nowMilliseconds: UInt64 {
        clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1_000_000
    }

    func scheduleIdleCheck(
        afterMilliseconds delay: UInt64,
        action: @escaping @MainActor @Sendable () -> Void
    ) {
        cancelIdleCheck()
        let interval = Double(delay) / 1_000.0
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { _ in
            Task { @MainActor in
                action()
            }
        }
    }

    func cancelIdleCheck() {
        timer?.invalidate()
        timer = nil
    }
}

@MainActor
final class SystemShellClipboard: ShellClipboard {
    private let owner: ClipboardOwner

    init(owner: ClipboardOwner) {
        self.owner = owner
    }

    func readText() async -> ClipboardTextResult {
        await owner.enqueueReadText()
    }

    func copyText(_ text: String) async -> ClipboardWriteResult {
        await owner.enqueueCopyText(text)
    }
}

@MainActor
final class SystemShellSelection: ShellSelection {
    private let reader: DesktopSelectionReader
    private let destinationOwner: InvocationDestinationOwner

    init(reader: DesktopSelectionReader, destinationOwner: InvocationDestinationOwner) {
        self.reader = reader
        self.destinationOwner = destinationOwner
    }

    func readSelection() async -> SelectionReading {
        await reader.readSelection()
    }

    func captureDestination() async -> DestinationCapture {
        await destinationOwner.captureDestination()
    }

    func captureDestination(for invocationID: InvocationID) async -> DestinationCapture {
        await destinationOwner.captureDestination(for: invocationID.rawValue)
    }

    func endInvocation() {
        let owner = destinationOwner
        Task {
            await owner.endInvocation()
        }
    }

    func endInvocation(_ invocationID: InvocationID) {
        let owner = destinationOwner
        let raw = invocationID.rawValue
        Task {
            await owner.endInvocation(raw)
        }
    }
}

@MainActor
final class SystemShellShortcuts: ShellShortcuts {
    private let events: SystemKeyEvents
    private var shortcuts: Shortcuts?
    private var commandHandler: (@MainActor @Sendable (CapsuleCommand) -> Void)?
    private var layoutObserver: (any NSObjectProtocol)?
    private var escapeHandler: (@MainActor @Sendable () -> Void)?
    private var escapeReleaseTask: Task<Void, Never>?

    init(events: SystemKeyEvents = SystemKeyEvents()) {
        self.events = events
    }

    func setHandlers(
        summon: @escaping @MainActor @Sendable () -> Void,
        microphone: @escaping @MainActor @Sendable () -> Void
    ) {
        shortcuts?.unbindAll()
        shortcuts = Shortcuts(
            events: events,
            summon: {
                Task { @MainActor in summon() }
            },
            microphone: {
                Task { @MainActor in microphone() }
            },
            read: { [weak self] in
                Task { @MainActor in self?.commandHandler?(.read) }
            },
            dictate: { [weak self] in
                Task { @MainActor in self?.commandHandler?(.dictate) }
            },
            toggleDraft: { [weak self] in
                Task { @MainActor in self?.commandHandler?(.toggleDraft) }
            },
            escape: { [weak self] in
                Task { @MainActor in self?.escapeHandler?() }
            }
        )
    }

    func setCommandHandlers(
        command: @escaping @MainActor @Sendable (CapsuleCommand) -> Void,
        layoutChanged: @escaping @MainActor @Sendable () -> Void
    ) {
        commandHandler = command
        let center = DistributedNotificationCenter.default()
        if let layoutObserver {
            center.removeObserver(layoutObserver)
        }
        layoutObserver = center.addObserver(
            forName: SystemKeyboardLayout.changedNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in layoutChanged() }
        }
    }

    func bindCommand(_ command: CapsuleCommand, key: String, modifier: CapsuleModifier) -> Bool {
        guard let shortcuts, let action = Self.action(for: command) else { return false }
        guard let keyCode = SystemKeyboardLayout.keyCode(for: key) else {
            shortcuts.unbindCommand(action)
            return false
        }
        let modifiers = modifier == .control ? ShortcutKeys.controlModifier : ShortcutKeys.optionModifier
        return shortcuts.bindCommand(action, keyCode: keyCode, modifiers: modifiers)
    }

    func unbindCommand(_ command: CapsuleCommand) {
        guard let action = Self.action(for: command) else { return }
        shortcuts?.unbindCommand(action)
    }

    func setEscapeHandler(_ handler: @escaping @MainActor @Sendable () -> Void) {
        escapeHandler = handler
    }

    func bindEscape() -> Bool {
        escapeReleaseTask?.cancel()
        escapeReleaseTask = nil
        return shortcuts?.bindCommand(.escape, keyCode: ShortcutKeys.escape, modifiers: 0) ?? false
    }

    func unbindEscape() {
        escapeReleaseTask?.cancel()
        escapeReleaseTask = nil
        guard SystemKeyState.isDown(ShortcutKeys.escape) else {
            shortcuts?.unbindCommand(.escape)
            return
        }
        escapeReleaseTask = Task { @MainActor [weak self] in
            while SystemKeyState.isDown(ShortcutKeys.escape) {
                try? await Task.sleep(for: .milliseconds(20))
                if Task.isCancelled { return }
            }
            self?.shortcuts?.unbindCommand(.escape)
            self?.escapeReleaseTask = nil
        }
    }

    private static func action(for command: CapsuleCommand) -> ShortcutAction? {
        switch command {
        case .read: .read
        case .dictate: .dictate
        case .toggleDraft: .toggleDraft
        case .editDraft, .copyDraft, .clearDraft: nil
        }
    }

    func bindSummon(option: Int) -> Bool {
        shortcuts?.bindSummon(option: option) ?? false
    }

    func bindMicrophone(_ enabled: Bool) -> Bool {
        shortcuts?.bindMicrophone(enabled) ?? false
    }

    func unbindAll() {
        escapeReleaseTask?.cancel()
        escapeReleaseTask = nil
        shortcuts?.unbindAll()
    }
}

@MainActor
final class SystemShellMicrophoneKey: ShellMicrophoneKey {
    private let microphoneKey: MicrophoneKey

    init(defaults: UserDefaults) {
        microphoneKey = MicrophoneKey(hid: SystemHIDUtility(), defaults: defaults)
    }

    var status: MicrophoneKey.Status {
        microphoneKey.status
    }

    func configure(_ enabled: Bool) async -> MicrophoneKey.Status {
        await microphoneKey.configure(enabled)
    }

    func releaseOnQuit() {
        microphoneKey.releaseOnQuit()
    }
}

@MainActor
final class SystemAppTerminator: AppTerminating {
    func terminate() {
        NSApp.terminate(nil)
    }
}

@MainActor
final class SystemTerminationSignalSource: SignalSourceControlling {
    private let signalNumber: Int32
    private var source: DispatchSourceSignal?

    init(signalNumber: Int32 = SIGTERM) {
        self.signalNumber = signalNumber
    }

    func start(onSignal: @escaping @MainActor @Sendable () -> Void) {
        cancel()
        Darwin.signal(signalNumber, SIG_IGN)
        let signalSource = DispatchSource.makeSignalSource(signal: signalNumber, queue: .main)
        signalSource.setEventHandler {
            onSignal()
        }
        signalSource.resume()
        source = signalSource
    }

    func cancel() {
        source?.cancel()
        source = nil
    }
}

final class SystemLaunchHandoffBackend: LaunchHandoffBackend {
    private static let showMessage: Int32 = 1
    private final class PortCallbackBox: Sendable {
        private let handler = Mutex<(@Sendable () -> Void)?>(nil)
        var value: (@Sendable () -> Void)? {
            get { handler.withLock { $0 } }
            set { handler.withLock { $0 = newValue } }
        }
    }

    private let bundleIdentifier: String
    private var localPort: CFMessagePort?
    private let callbackBox = PortCallbackBox()

    init(bundleIdentifier: String = Bundle.main.bundleIdentifier ?? "local.ahampo.capsule") {
        self.bundleIdentifier = bundleIdentifier
    }

    deinit {
        invalidateLocalPort()
    }

    private var portName: CFString {
        (bundleIdentifier + ".reopen") as CFString
    }

    func hasLegacyInstance() -> Bool {
        legacyInstance() != nil
    }

    func openLegacyInstance() -> Bool {
        guard let previous = legacyInstance(), let url = previous.bundleURL else {
            return false
        }
        return NSWorkspace.shared.open(url)
    }

    func createLocalPort(onReopen: @escaping @Sendable () -> Void) -> Bool {
        callbackBox.value = onReopen
        var context = CFMessagePortContext()
        context.info = Unmanaged.passUnretained(callbackBox).toOpaque()
        guard let port = CFMessagePortCreateLocal(nil, portName, { _, message, _, context in
            guard message == SystemLaunchHandoffBackend.showMessage, let context else {
                return nil
            }
            let box = Unmanaged<PortCallbackBox>.fromOpaque(context).takeUnretainedValue()
            box.value?()
            return Unmanaged.passRetained(Data() as CFData)
        }, &context, nil) else {
            callbackBox.value = nil
            return false
        }
        guard let source = CFMessagePortCreateRunLoopSource(nil, port, 0) else {
            CFMessagePortInvalidate(port)
            callbackBox.value = nil
            return false
        }
        localPort = port
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        return true
    }

    func sendReopenToRemote() -> Bool {
        guard let primary = CFMessagePortCreateRemote(nil, portName) else {
            return false
        }
        return CFMessagePortSendRequest(primary, Self.showMessage, nil, 0.25, 0, nil, nil) == kCFMessagePortSuccess
    }

    func sleep(forMilliseconds milliseconds: UInt64) {
        Thread.sleep(forTimeInterval: Double(milliseconds) / 1_000.0)
    }

    func invalidateLocalPort() {
        if let localPort {
            CFMessagePortInvalidate(localPort)
            self.localPort = nil
        }
        callbackBox.value = nil
    }

    private func legacyInstance() -> NSRunningApplication? {
        let current = ProcessInfo.processInfo.processIdentifier
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first { app in
            guard app.processIdentifier != current, !app.isTerminated, let url = app.bundleURL else {
                return false
            }
            return Bundle(url: url)?.object(forInfoDictionaryKey: "AHAMPOLaunchHandoff") as? Bool != true
        }
    }
}
