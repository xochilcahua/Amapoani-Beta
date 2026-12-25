# T3-2 evidence notes

Gate log: commit `9140839`. TSan and fault logs: `aac0a3e`. Real-engine and foreign-repair logs: `08ba5e4`. Peak groups: `72a6649`. Later commits only changed tests, so the engine measurements still describe the shipped code. Machine: M4 Pro, 24 GB, macOS 27.2.1 (macOS 15 was not available). Other workers build on this Mac, so load is high and varies.

| Log | Script | What it runs |
| --- | --- | --- |
| `gate.txt` | `run-gate.sh` | clean, build, test, DictationTests, script tests, comment check |
| `tsan.txt` | `run-tsan.sh` | `swift test --sanitize=thread --filter DictationTests` |
| `faults.txt` | `run-faults.sh` | nine planted faults |
| `real-engine.txt` | `run-real.sh` | five real-engine tests, release, FLEURS clips through `FakeAudioInputDevice` |
| `foreign-repair.txt` | `run-foreign.sh` | all 180 clips at 0.2, 0.1 and 0.05 of their level, with and without the repair |
| `peak-groups.txt` | `run-peak-groups.sh` | scaled clips grouped by absolute peak, gain and −65 dBFS noise, then the noise-only check |
| `amplification.txt` | `swift test --filter quietClipAmplificationMeasurement` | quiet clips with and without amplification |

The gate ran from a clean build at load `{ 2.74 3.86 5.19 }` to `{ 9.91 6.31 6.04 }`: all tests passed, 47 script tests (one unrelated skip), 0 comment violations. TSan passed all 94 DictationTests at load `{ 5.36 10.66 12.51 }` at `aac0a3e`; the later changes are tests only. The real-engine run started at load about 5 and ended above 10.

The owner accepted on 23 December that live words change more than 2 percent and that one word takes about 1.08 s. The limits are now 10 percent and 1.25 s; both are still measured and printed.

## Done when

| Criterion | Number, this round | Test |
| --- | --- | --- |
| Compact Dictation delivers to the verified Destination | 1 delivery, 1 check, draft untouched | `compactDictationDeliversToVerifiedDestination` |
| Or opens the Draft when there is none or Delivery fails | draft kept, expanded | `compactDictationWithoutDestinationOpensDraft`, `compactDictationDeliveryFailureKeepsTextInDraft` |
| Expanded Dictation shows words within the accepted 1.25 s | median 0.027 s, p95 0.972 s, worst 1.132 s | `realEngineWordLatency` |
| Commits a segment after a pause or near 20 s | pause commits; forced cut in the last second before 20 s | `expandedPreviewShowsAndPauseCommitsASegment`, `expandedDictationCommitsAtQuietestPointNearTwentySeconds` |
| User edits survive 1,000 random interleavings | exact after every step | `userEditsSurviveOneThousandRandomEditAndSegmentInterleavings` |
| Live text differs from final in at most the accepted 10 % | English 5.40 %, Spanish 8.83 % | `realEngineLiveTextEnglish`, `realEngineLiveTextSpanish` |
| Two failed previews do not stop later ones (P3-2) | third preview shown | twoFailedPreviewsInARowDoNotStopLaterPreviews |
| Service request during Delivery refused (P3-5) | one capture, one delivery | `serviceRequestAndDuplicateDeliveryDuringDeliveryAreRefused` |
| Stop to delivered text at most 500 ms for 10 s | 9 runs 0.052–0.096 s, median 0.056 s | `realEngineStopToDeliveredTextLatency` |
| The engine failure retries once by itself | 2 requests with the same audio | `engineFailureRetriesOnceByItself` |
| A failed segment retries once silently while recording continues | 2 equal requests, no pause or restart | `segmentFailureRetriesSilentlyWhileRecording`, `laterSegmentsWaitForTheSilentRetry` |
| Finish, Pause, Cancel during the silent retry; retry failure after Finish | final text once; paused commit; nothing emitted; 4 requests | `finishDuringSilentRetryKeepsTextOnce`, `pauseDuringSilentRetryCommitsWhenItReturns`, `cancelDuringSilentRetryEmitsNothing`, `retryFailureAfterFinishAddsNoExtraAttempts` |
| Collapse and time limit during the silent retry | pending text kept once; final text kept once with the time-limit message | `collapseDuringSilentRetryKeepsTextOnce`, `timeLimitDuringSilentRetryKeepsTextOnce` |
| Time limit ends normally and keeps text | draft `Kept at limit` | `textLimitEndsRecordingNormallyAndKeepsText` |
| Neighbouring segments lose or double no word at a cut | 4 recordings, 0 indels, 1 substitution | `realEngineSegmentationMatchesWholeRecording` |
| Recording never waits for the Destination | first frame 11.4 ms with a 72.8 ms main-actor baseline in a 16-load parallel run | `recordingStartsWhileDestinationIsSlow`, `recordingStartsWhileDestinationHangs` |
| Foreign text is repaired | see below: 14 of 14 repaired, none made worse | `segmentForeignTextIsRepaired`, `finalForeignTextIsRepaired` |
| Quiet-audio gain | shipped below a peak of 0.005; noise-only text 9 of 144 with gain | `quietSegmentIsGainedToHalfPeak`, `noiseOnlyInventsTextInAtMostTenOfOneHundredFortyFourCases` |

## Foreign-text repair

After a final or segment transcription, `ForeignLanguageGuard` runs NLLanguageRecognizer on the text. It is foreign when there are 4 or more words, the dominant language is not English, Spanish or German at 0.8 or more, and each of those three is below 0.1. Then the same samples are transcribed once more with gain to a peak of 0.5 (gain capped at 1,000, never clipping), and the second text is used only if it is non-empty and no longer foreign. Previews are never repaired. The repair is not a failure, does not consume the silent retry, obeys cancel, and keeps the first text on any error. The check took 1.05 ms median on a 22-word text (`foreignCheckIsFast`, limit 5 ms).

All 180 clips at 0.2, 0.1 and 0.05 of their level (`foreign-repair.txt`):

| Level | Language | Foreign before | Foreign after | Repaired | Right text made worse | WER before | WER after |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 0.2 | English | 3 | 0 | 3 | 0 | 0.1660 | 0.1359 |
| 0.1 | English | 6 | 0 | 6 | 0 | 0.4108 | 0.3480 |
| 0.05 | English | 5 | 0 | 5 | 0 | 0.6011 | 0.5628 |
| 0.2 / 0.1 / 0.05 | Spanish | 0 | 0 | 0 | 0 | 0.0381 / 0.0389 / 0.0385 | unchanged |

Foreign clips at 0.2: `10938576782105608041.wav`, `11596505942268625598.wav`, `10233995782544396174.wav`. At 0.1: `10335587906469246566.wav`, `10938576782105608041.wav`, `12239464249642485259.wav`, `1036771894648013441.wav`, `12200368278244671662.wav`, `1270296314827012368.wav`. At 0.05: `10335587906469246566.wav`, `12164368102080603077.wav`, `1038214857203833067.wav`, `11525263464519603482.wav`, `125194026787628519.wav`.

The reviewer's joined-segment Finnish example was not reproduced here, because this measurement transcribes single clips.

## Quiet audio by absolute peak

Each clip scaled to 0.2, 0.1 and 0.05 of its level, grouped by absolute peak, then transcribed raw and with gain to a peak of 0.5; the same with white noise at −65 dBFS added (`peak-groups.txt`):

| Peak group | Clips | Reference words | Raw WER | Gain WER | Raw + noise | Gain + noise |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| below 0.0005 | 66 | 1,342 | 0.9359 | 0.0447 | 1.0000 | 1.0000 |
| 0.0005–0.001 | 55 | 1,164 | 0.5558 | 0.0473 | 1.0000 | 0.9931 |
| 0.001–0.002 | 46 | 1,016 | 0.2136 | 0.0679 | 0.9242 | 0.8376 |
| 0.002–0.005 | 21 | 459 | 0.1634 | 0.1525 | 0.6100 | 0.4401 |
| 0.005–0.01 | 5 | 105 | 0.0476 | 0.0476 | 0.1429 | 0.1333 |
| 0.01–0.05 | 162 | 4,013 | 0.0416 | 0.0429 | 0.0434 | 0.0439 |

Gain repairs speech below a peak of about 0.005, with or without noise, and is neutral or slightly worse above it. It is shipped for final text, segments and previews below a peak of 0.005, decided by the orchestrator on 23 December after the earlier withhold rule was withdrawn: the 144 noise-only cases (12 noise profiles × 12 lengths from 0.3 to 30 s) gave text in 10 cases raw and 9 with gain, so the gain does not make that worse in sum. The one case with new text under gain is the −50 dBFS tone sweep at 5 s ("Yeah"), an artificial tone, the same in three repeats. The raw engine already invents text on noise (for example "Esta mañana temprano, mayor signa." on 8 s of −70 dBFS white noise). The foreign repair stays and makes no second request when the first pass already used the same gain.

## Live preview against final text

Each clip is fed in 4,800-frame steps and each preview is compared with the final text of exactly its own audio range, leaving out the preview's last word; final words after the last compared preview word are free. Per-language counts in `real-engine.txt`: English 2,000 settled previews (88 of 90 clips had one), 202 empty, 16,051 compared words, 866 differing, 5.40 %; Spanish 3,169 previews, 601 empty, 18,296 compared, 1,616 differing, 8.83 %. Ten most common differences, preview then final: English the→-, a→-, is→-, of→-, capitol→capital, fifty→-, and→-, in→-, to→-, three→53; Spanish la→-, de→-, el→-, que→-, a→-, un→-, y→-, se→-, en→-, fue→-. Empty previews mostly cover very quiet audio: re-transcribing the exact range returns nothing too (`again=""`).

## The cut

The pause cut waits 300 ms into the pause and at least 0.5 s into the segment; the forced cut takes the quietest frame in the last second before 20 s (`SegmentAnalyzerTests`).

## Decisions and deviations

- Very quiet audio is not amplified for normal transcription; the review showed no clear gain, and the foreign repair amplifies only when the text is foreign.
- The 50 ms first-frame bound is checked against a measured main-actor round trip (limit: baseline + 50 ms), and is printed but not asserted under TSan.
- No energy threshold gates speech. Digital silence is refused by `samples.contains { $0 != 0 }` plus the 0.3 s minimum.
- Previews run only in expanded Dictation, one at a time, and wait while a segment is transcribed.
- The Destination never delays recording: it is requested once, first; permission and the microphone follow. After Finish the answer is awaited at most 1 s. Cancel does not wait.
- `DictationDiagnostic` is an internal hook for measurement (`previewSettled`, `segmentCut`, `segmentRetried`, `foreignTextRepaired`); the frozen event protocol is unchanged.

## Not verified

- No real microphone was opened and no text was delivered into a real app; Delivery used `FakeDestinationDeliverer` only.
- The Capsule's drawing of preview text is T2-4's code; the coordinator emits `previewText` and `previewLocation`.
- macOS 15 was not available. German was not measured.
