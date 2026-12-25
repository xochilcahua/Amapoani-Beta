import Foundation
import Testing
import AmapoaniCore
import AmapoaniDesktop
@testable import AmapoaniFeatures

@MainActor
private final class DeadlineCapsule: CapsulePresenting {
    var isKeyWindow = false
    var focusLossCount: UInt64 = 0
    var focusPanelCount = 0
    var focusEditorCount = 0
    var releaseKeyboardCount = 0
    var hideCount = 0
    var showCalls: [Bool] = []

    func render(_ state: CapsuleViewState) {}
    func updateMenu(_ menu: ShellMenuState) {}
    func show(place: Bool) { showCalls.append(place) }
    func hide() {
        hideCount += 1
        isKeyWindow = false
    }
    func releaseKeyboard() {
        releaseKeyboardCount += 1
        isKeyWindow = false
    }
    func focusPanel() {
        focusPanelCount += 1
        isKeyWindow = true
    }
    func focusEditorIfEditable() {
        focusEditorCount += 1
        isKeyWindow = true
    }
    func applyAppearance(_ appearance: AppearancePreference) {}
    func refreshBrandIcon() {}
    func resetPosition() {}
}

@MainActor
private final class ControlledShellClock: ShellClock {
    private struct Waiter {
        let id: UInt64
        let wakeNanoseconds: UInt64
        let continuation: CheckedContinuation<Void, Never>
    }

    var nowNanoseconds: UInt64 = 0
    var nowMilliseconds: UInt64 { nowNanoseconds / 1_000_000 }
    private var nextID: UInt64 = 1
    private var waiters: [Waiter] = []
    private(set) var sleepRequests: [UInt64] = []

    func scheduleIdleCheck(
        afterMilliseconds delay: UInt64,
        action: @escaping @MainActor @Sendable () -> Void
    ) {}

    func cancelIdleCheck() {}

    func sleep(nanoseconds: UInt64) async {
        sleepRequests.append(nanoseconds)
        let id = nextID
        nextID &+= 1
        let wake = nowNanoseconds &+ nanoseconds
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                waiters.append(Waiter(id: id, wakeNanoseconds: wake, continuation: continuation))
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancelWaiter(id: id)
            }
        }
    }

    func advance(nanoseconds: UInt64) {
        nowNanoseconds &+= nanoseconds
        let ready = waiters.filter { $0.wakeNanoseconds <= nowNanoseconds }
        waiters.removeAll { $0.wakeNanoseconds <= nowNanoseconds }
        for waiter in ready {
            waiter.continuation.resume()
        }
    }

    private func cancelWaiter(id: UInt64) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        let waiter = waiters.remove(at: index)
        waiter.continuation.resume()
    }
}

@MainActor
private final class DeadlineHarness {
    let reading = FakeReadingCoordinator()
    let dictation = FakeDictationCoordinator()
    let workers = FakeSpeechWorkers()
    let clipboard = FakeShellClipboard()
    let selection = FakeShellSelection()
    let shortcuts = FakeShellShortcuts()
    let microphoneKey = FakeShellMicrophoneKey()
    let clock: any ShellClock
    let settings = FakeSettingsPresenter()
    let capsule = DeadlineCapsule()
    let statusMenu = FakeStatusMenuPresenter()
    let terminator = FakeAppTerminator()
    let suiteName: String
    let defaults: UserDefaults
    let shell: AppShell
    var store: InteractionStore { shell.store }

    init(clock: (any ShellClock)? = nil) {
        self.clock = clock ?? FakeShellClock()
        suiteName = "local.ahampo.deadline-tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let prefsDefaults = defaults
        shell = AppShell(dependencies: AppShellDependencies(
            reading: reading,
            readingPreparation: ReadingRequestPreparer(settings: { ReadingSettings.load(from: prefsDefaults) }),
            dictation: dictation,
            workers: workers,
            clipboard: clipboard,
            selection: selection,
            shortcuts: shortcuts,
            microphoneKey: microphoneKey,
            clock: self.clock,
            settings: settings,
            capsule: capsule,
            statusMenu: statusMenu,
            terminator: terminator,
            defaults: defaults,
            configuration: AppShellConfiguration(focusPolicy: .afterShortcut)
        ))
    }

    deinit {
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
    }

    func waitUntil(timeoutMilliseconds: Int = 1_000, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(Double(timeoutMilliseconds) / 1_000.0)
        while Date() < deadline {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }
}

@MainActor
@Test func copyDraftShowsCopiedAndClearStaysOffDuringDictation() async {
    let harness = DeadlineHarness()
    harness.shell.start()
    harness.shell.handle(.changeDraft(text: "Hello", selection: TextRange(location: 5, length: 0)))

    harness.shell.handleCommand(.copyDraft)
    await harness.waitUntil { harness.store.state.message == "Copied" }
    #expect(harness.clipboard.copiedTexts == ["Hello"])
    #expect(harness.store.state.message == "Copied")

    harness.shell.handle(.startDictation)
    harness.shell.handleCommand(.copyDraft)
    await harness.waitUntil { harness.clipboard.copiedTexts.count == 2 }
    #expect(harness.clipboard.copiedTexts == ["Hello", "Hello"])

    harness.shell.handleCommand(.clearDraft)
    #expect(harness.store.state.draft == "Hello")
    harness.shell.handle(.cancelDictation)

    harness.shell.handleCommand(.clearDraft)
    #expect(harness.store.state.draft.isEmpty)
    #expect(harness.store.state.viewState.isEnabled(.copy) == false)
    #expect(harness.store.state.viewState.isEnabled(.clear) == false)
}

@MainActor
@Test func shortcutTakesKeyboardWithin150msWhenCaptureHangsAndKeepsLateAnswer() async {
    let controlledClock = ControlledShellClock()
    let harness = DeadlineHarness(clock: controlledClock)
    var destinationConts: [CheckedContinuation<DestinationCapture, Never>] = []
    var selectionConts: [CheckedContinuation<SelectionReading, Never>] = []
    harness.selection.destinationHook = {
        await withCheckedContinuation { cont in destinationConts.append(cont) }
    }
    harness.selection.selectionHook = {
        await withCheckedContinuation { cont in selectionConts.append(cont) }
    }

    harness.shell.start()
    harness.shell.handle(.hide)
    harness.shell.handleSummonShortcut()
    await harness.waitUntil(timeoutMilliseconds: 300) {
        controlledClock.sleepRequests.count == 1
    }
    let deadline = AppShell.shortcutFocusDeadlineNanoseconds
    #expect(controlledClock.sleepRequests == [deadline])

    controlledClock.advance(nanoseconds: deadline - 1)
    for _ in 0..<5 {
        await Task.yield()
    }
    #expect(harness.capsule.focusPanelCount == 0)
    #expect(harness.capsule.isKeyWindow == false)

    controlledClock.advance(nanoseconds: 1)
    await harness.waitUntil(timeoutMilliseconds: 300) { harness.capsule.focusPanelCount == 1 }
    #expect(harness.capsule.focusPanelCount == 1)
    #expect(harness.capsule.isKeyWindow == true)

    let notes = ShellHarness.verifiedDestination(label: "Notes")
    let latestDestination = destinationConts.popLast()
    for cont in destinationConts {
        cont.resume(returning: .none)
    }
    destinationConts.removeAll()
    latestDestination?.resume(returning: .destination(notes))
    await harness.waitUntil { !selectionConts.isEmpty }
    let latestSelection = selectionConts.popLast()
    for cont in selectionConts {
        cont.resume(returning: .empty)
    }
    selectionConts.removeAll()
    latestSelection?.resume(returning: .text("Late selection"))
    await harness.waitUntil { harness.store.state.invocation?.selection == .text("Late selection") }

    #expect(harness.store.state.invocation?.destination == .verified(label: "Notes"))
    #expect(harness.store.state.invocation?.selection == .text("Late selection"))
    #expect(harness.capsule.focusPanelCount == 1)

    let realHarness = DeadlineHarness()
    var realConts: [CheckedContinuation<DestinationCapture, Never>] = []
    realHarness.selection.destinationHook = {
        await withCheckedContinuation { cont in realConts.append(cont) }
    }
    realHarness.shell.start()
    realHarness.shell.handle(.hide)
    let baselineStart = ContinuousClock.now
    try? await Task.sleep(nanoseconds: 10_000_000)
    let baselineDuration = baselineStart.duration(to: ContinuousClock.now)
    let baselineTotalMs = Double(baselineDuration.components.seconds) * 1_000
        + Double(baselineDuration.components.attoseconds) / 1e15
    let baselineLagMs = max(0, baselineTotalMs - 10.0)

    let realStart = ContinuousClock.now
    realHarness.shell.handleSummonShortcut()
    await realHarness.waitUntil(timeoutMilliseconds: 1_000) { realHarness.capsule.focusPanelCount == 1 }
    let elapsedDuration = realStart.duration(to: ContinuousClock.now)
    let elapsedMs = Double(elapsedDuration.components.seconds) * 1_000
        + Double(elapsedDuration.components.attoseconds) / 1e15
    let deadlineMs = Double(deadline) / 1_000_000.0
    #expect(realHarness.capsule.focusPanelCount == 1)
    #expect(elapsedMs <= deadlineMs + baselineLagMs + 50.0)
    for cont in realConts {
        cont.resume(returning: .none)
    }
    realConts.removeAll()
}

@MainActor
@Test func lateCaptureAfterShortcutFocusRemainsValidInInvocationDestinationOwner() async {
    actor CaptureHolder {
        var continuation: CheckedContinuation<DestinationCapture, Never>?
        func store(_ cont: CheckedContinuation<DestinationCapture, Never>) {
            continuation = cont
        }
        func resume(_ value: DestinationCapture) {
            let cont = continuation
            continuation = nil
            cont?.resume(returning: value)
        }
        var isWaiting: Bool { continuation != nil }
    }
    let deliverer = FakeDeliverer()
    let holder = CaptureHolder()
    await deliverer.setCaptureHook {
        await withCheckedContinuation { cont in
            Task { await holder.store(cont) }
        }
    }
    @MainActor final class FocusBox {
        var isKey = false
        var lossCount: UInt64 = 0
    }
    let focus = FocusBox()
    let owner = InvocationDestinationOwner(
        deliverer: deliverer,
        keyboardFocus: { CapsuleKeyboardFocus(isKey: focus.isKey, focusLossCount: focus.lossCount) }
    )
    let task = Task { await owner.captureDestination(for: 1) }
    let deadline = Date().addingTimeInterval(0.5)
    while !(await holder.isWaiting), Date() < deadline {
        await Task.yield()
        try? await Task.sleep(nanoseconds: 1_000_000)
    }
    #expect(await holder.isWaiting)
    focus.isKey = true
    let notes = ShellHarness.verifiedDestination(label: "Notes")
    await holder.resume(.destination(notes))
    let first = await task.value
    #expect(first == .destination(notes))

    let cached = await owner.captureDestination(for: 1)
    #expect(cached == .destination(notes))
    #expect(await deliverer.captureCalls == 1)

    focus.isKey = false
    focus.lossCount += 1
    focus.isKey = true
    await deliverer.setCaptureHook(nil)
    let safari = ShellHarness.verifiedDestination(label: "Safari")
    await deliverer.setCaptureResult(.destination(safari))
    let afterLoss = await owner.captureDestination(for: 1)
    #expect(afterLoss == .destination(safari))
    #expect(await deliverer.captureCalls == 2)
}

@MainActor
@Test func quickHideAndDoublePressWithin150msLeaveKeyboardReleased() async {
    let harness = DeadlineHarness()
    var continuations: [CheckedContinuation<DestinationCapture, Never>] = []
    harness.selection.destinationHook = {
        await withCheckedContinuation { cont in continuations.append(cont) }
    }
    harness.shell.start()
    harness.shell.handle(.hide)
    let baselineRelease = harness.capsule.releaseKeyboardCount

    harness.shell.handleSummonShortcut()
    try? await Task.sleep(nanoseconds: 20_000_000)
    harness.shell.handle(.hide)
    #expect(!harness.store.state.isVisible)
    #expect(harness.capsule.releaseKeyboardCount == baselineRelease + 1)
    try? await Task.sleep(nanoseconds: 180_000_000)
    #expect(harness.capsule.focusPanelCount == 0)
    #expect(!harness.capsule.isKeyWindow)

    harness.shell.handleSummonShortcut()
    try? await Task.sleep(nanoseconds: 20_000_000)
    harness.shell.handleSummonShortcut()
    #expect(!harness.store.state.isVisible)
    #expect(harness.capsule.releaseKeyboardCount == baselineRelease + 2)
    try? await Task.sleep(nanoseconds: 180_000_000)
    #expect(harness.capsule.focusPanelCount == 0)
    #expect(!harness.capsule.isKeyWindow)

    for cont in continuations {
        cont.resume(returning: .none)
    }
    continuations.removeAll()
}
