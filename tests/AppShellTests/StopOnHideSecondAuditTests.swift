import Foundation
import Testing
import AmapoaniCore
@testable import AmapoaniFeatures

private enum StopEntry: CaseIterable {
    case summonShortcut
    case microphoneKey
    case menuHide
    case quit
}

@MainActor
private func trigger(_ entry: StopEntry, on harness: ShellHarness) {
    switch entry {
    case .summonShortcut:
        harness.shell.handleSummonShortcut()
    case .microphoneKey:
        harness.shell.handleMicrophoneShortcut()
    case .menuHide:
        harness.shell.handle(.hide)
    case .quit:
        harness.shell.handle(.quit)
    }
}

@MainActor
private func recordingHarness(
    destination: Bool = true
) async throws -> (harness: ShellHarness, taskID: SpeechTaskID) {
    let harness = ShellHarness()
    if destination {
        harness.selection.destinationResult = .destination(ShellHarness.verifiedDestination())
    }
    harness.shell.start()
    if destination {
        await harness.waitUntil { harness.store.state.invocation?.destination != nil }
    }
    harness.capsule.isKeyWindow = true
    harness.shell.handle(.startDictation)
    let taskID = try #require(harness.dictation.started.first?.taskID)
    return (harness, taskID)
}

@MainActor
private func failKeepingTheRecording(_ harness: ShellHarness, taskID: SpeechTaskID) {
    harness.dictation.emit(.failed(taskID: taskID, message: "First failure", recordingKept: true))
    harness.dictation.emit(.failed(taskID: taskID, message: "Second failure", recordingKept: true))
}

@Suite("Stop on hide second audit")
@MainActor
struct StopOnHideSecondAuditTests {
    @Test("The first press while recording or paused stops once; the next press hides or quits")
    func firstPressStopsThenTheNextPressHidesOrQuits() async throws {
        for entry in StopEntry.allCases {
            for paused in [false, true] {
                let (harness, taskID) = try await recordingHarness()
                if paused {
                    harness.shell.handle(.toggleDictationPause)
                }
                let expected: DictationPhase = paused ? .paused : .recording
                #expect(harness.store.state.dictation?.phase == expected)

                trigger(entry, on: harness)

                #expect(harness.dictation.finished == [taskID])
                #expect(harness.dictation.cancelled.isEmpty)
                #expect(harness.store.state.dictation?.phase == .finishing)
                #expect(harness.store.state.isVisible)
                #expect(harness.capsule.hideCount == 0)
                #expect(harness.terminator.terminateCount == 0)

                harness.dictation.emit(.dictationFinished(taskID: taskID, remainingText: "kept words"))
                #expect(harness.dictation.delivered.map { $0.text } == ["kept words"])
                harness.dictation.emit(.deliveryCompleted(taskID: taskID, outcome: .confirmed))
                #expect(harness.store.state.activity == .none)
                #expect(harness.store.state.draft.isEmpty)

                trigger(entry, on: harness)

                if entry == .quit {
                    #expect(harness.terminator.terminateCount == 1)
                } else {
                    #expect(!harness.store.state.isVisible)
                    #expect(harness.capsule.hideCount == 1)
                }
            }
        }
    }

    @Test("A press while finishing or delivering waits, then hides or quits exactly once")
    func pressWhileFinishingOrDeliveringWaits() async throws {
        for entry in StopEntry.allCases {
            for delivering in [false, true] {
                let (harness, taskID) = try await recordingHarness()
                trigger(entry, on: harness)
                if delivering {
                    harness.dictation.emit(.dictationFinished(taskID: taskID, remainingText: "late words"))
                    #expect(harness.store.state.phase == .delivering)
                }
                let hidesBefore = harness.capsule.hideCount

                trigger(entry, on: harness)

                #expect(harness.capsule.hideCount == hidesBefore)
                #expect(harness.terminator.terminateCount == 0)
                #expect(harness.dictation.cancelled.isEmpty)
                #expect(harness.store.state.isVisible)
                #expect(harness.store.state.dictation != nil)

                if !delivering {
                    harness.dictation.emit(.dictationFinished(taskID: taskID, remainingText: "late words"))
                    #expect(harness.capsule.hideCount == hidesBefore)
                }
                harness.dictation.emit(.deliveryCompleted(taskID: taskID, outcome: .confirmed))

                if entry == .quit {
                    #expect(harness.terminator.terminateCount == 1)
                } else {
                    #expect(harness.capsule.hideCount == hidesBefore + 1)
                    #expect(!harness.store.state.isVisible)
                }
            }
        }
    }

    @Test("A failure stays visible with Retry and Discard")
    func failureStaysVisibleWithRetry() async throws {
        for entry in StopEntry.allCases {
            let (harness, taskID) = try await recordingHarness()
            trigger(entry, on: harness)

            failKeepingTheRecording(harness, taskID: taskID)

            #expect(harness.store.state.phase == .failed)
            #expect(harness.store.state.isVisible)
            #expect(harness.store.state.viewState.isEnabled(.retry))
            #expect(harness.store.state.viewState.isEnabled(.discard))
            #expect(harness.capsule.hideCount == 0)
            #expect(harness.terminator.terminateCount == 0)
        }
    }

    @Test("Hiding a failed recording hides it and keeps it for Retry")
    func hidingFailedRecordingKeepsIt() async throws {
        for entry in [StopEntry.summonShortcut, .microphoneKey, .menuHide] {
            let (harness, taskID) = try await recordingHarness()
            trigger(entry, on: harness)
            failKeepingTheRecording(harness, taskID: taskID)

            trigger(entry, on: harness)

            #expect(!harness.store.state.isVisible)
            #expect(harness.store.state.dictation?.phase == .failed)
            #expect(harness.store.state.activeTaskID == taskID)

            harness.shell.handle(.showCapsule)
            #expect(harness.store.state.viewState.isEnabled(.retry))
            #expect(harness.store.state.viewState.isEnabled(.discard))
        }
    }

    @Test("Two fast presses at the start stop once and keep every word")
    func twoFastPressesKeepWords() async throws {
        for entry in StopEntry.allCases {
            let (harness, taskID) = try await recordingHarness()

            trigger(entry, on: harness)
            trigger(entry, on: harness)

            #expect(harness.dictation.finished == [taskID])
            #expect(harness.dictation.cancelled.isEmpty)
            #expect(harness.terminator.terminateCount == 0)

            harness.dictation.emit(.dictationFinished(taskID: taskID, remainingText: "first words"))
            harness.dictation.emit(.deliveryCompleted(taskID: taskID, outcome: .confirmed))

            #expect(harness.dictation.delivered.map { $0.text } == ["first words"])
            if entry == .quit {
                #expect(harness.terminator.terminateCount == 1)
            } else {
                #expect(harness.capsule.hideCount == 1)
            }
        }
    }

    @Test("A remembered press is dropped after a failed delivery, and a remembered Quit whenever the words are only in the Draft")
    func rememberedPressIsDroppedAfterFailedDeliveryAndQuitNeverLosesTheDraft() async throws {
        let outcomes: [DeliveryOutcome?] = [nil, .unavailable, .uncertain, .failed(message: "Could not insert")]
        for entry in StopEntry.allCases {
            for outcome in outcomes {
                let (harness, taskID) = try await recordingHarness(destination: outcome != nil)
                trigger(entry, on: harness)
                trigger(entry, on: harness)
                harness.dictation.emit(.dictationFinished(taskID: taskID, remainingText: "draft words"))
                if let outcome {
                    #expect(harness.store.state.phase == .delivering)
                    harness.dictation.emit(.deliveryCompleted(taskID: taskID, outcome: outcome))
                }

                #expect(harness.store.state.activity == .none)
                #expect(harness.store.state.draft == "draft words")
                if outcome == nil, entry != .quit {
                    #expect(!harness.store.state.isVisible)
                    #expect(harness.capsule.hideCount == 1)
                    #expect(harness.terminator.terminateCount == 0)
                    continue
                }
                #expect(harness.store.state.isVisible)
                #expect(harness.capsule.hideCount == 0)
                #expect(harness.terminator.terminateCount == 0)
                if case .failed(let message) = outcome {
                    #expect(harness.store.state.message == message)
                }

                trigger(entry, on: harness)
                if entry == .quit {
                    #expect(harness.terminator.terminateCount == 1)
                } else {
                    #expect(!harness.store.state.isVisible)
                    #expect(harness.capsule.hideCount == 1)
                }
            }
        }
    }

    @Test("Without a Destination the stopped words stay in the Draft at the next summon")
    func noDestinationKeepsTheDraftAcrossSummon() async throws {
        for entry in [StopEntry.summonShortcut, .microphoneKey] {
            let (harness, taskID) = try await recordingHarness(destination: false)

            trigger(entry, on: harness)
            harness.dictation.emit(.dictationFinished(taskID: taskID, remainingText: "draft words"))

            #expect(harness.store.state.draft == "draft words")
            #expect(harness.store.state.activity == .none)

            trigger(entry, on: harness)
            #expect(!harness.store.state.isVisible)

            trigger(entry, on: harness)
            #expect(harness.store.state.isVisible)
            #expect(harness.store.state.draft == "draft words")
        }
    }

    @Test("While idle or reading the shortcut and microphone key still hide")
    func idleAndReadingStillHide() async throws {
        for entry in [StopEntry.summonShortcut, .microphoneKey] {
            let idle = ShellHarness()
            idle.shell.start()
            trigger(entry, on: idle)
            #expect(!idle.store.state.isVisible)

            let reading = ShellHarness()
            reading.selection.selectionResult = .text("Read this")
            reading.shell.start()
            reading.shell.handle(.readAloud)
            await reading.waitUntil { reading.reading.started.count == 1 }

            trigger(entry, on: reading)

            #expect(!reading.store.state.isVisible)
            #expect(reading.store.state.activity == .none)
        }
    }
}
