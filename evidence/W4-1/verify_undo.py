import shutil
import subprocess
import tempfile
from pathlib import Path

root = Path.cwd()

probe_swift = r"""
import Foundation

func dumpUnits(_ s: String) -> String {
    s.unicodeScalars.map { String(format: "U+%04X", $0.value) }.joined(separator: " ")
}

func modelChange(from old: String, to new: String) -> (location: Int, removed: String, inserted: String) {
    let oldCharacters = Array(old)
    let newCharacters = Array(new)
    var prefix = 0
    while prefix < oldCharacters.count, prefix < newCharacters.count,
          oldCharacters[prefix] == newCharacters[prefix] {
        prefix += 1
    }
    var suffix = 0
    while suffix < oldCharacters.count - prefix, suffix < newCharacters.count - prefix,
          oldCharacters[oldCharacters.count - 1 - suffix] == newCharacters[newCharacters.count - 1 - suffix] {
        suffix += 1
    }
    let removed = String(oldCharacters[prefix..<(oldCharacters.count - suffix)])
    let inserted = String(newCharacters[prefix..<(newCharacters.count - suffix)])
    let location = String(newCharacters[0..<prefix]).utf16.count
    return (location, removed, inserted)
}

let a = "be\u{0301}ta"
let b = "b\u{00E9}taX"
let mc = modelChange(from: a, to: b)
let tc = TextEditing.minimalDelta(from: a, to: b)
let mUndone = (b as NSString).replacingCharacters(in: NSRange(location: mc.location, length: mc.inserted.utf16.count), with: mc.removed)
let tUndone = (b as NSString).replacingCharacters(in: NSRange(location: tc.location, length: tc.inserted.utf16.count), with: tc.removed)
print("CANONICAL CHECK:")
print("  old      = \(dumpUnits(a)) (utf16=\(a.utf16.count))")
print("  new      = \(dumpUnits(b)) (utf16=\(b.utf16.count))")
print("  model    = loc=\(mc.location) rem=[\(dumpUnits(mc.removed))] ins=[\(dumpUnits(mc.inserted))] undone=[\(dumpUnits(mUndone))] utf16=\(mUndone.utf16.count)")
print("  reducer  = loc=\(tc.location) rem=[\(dumpUnits(tc.removed))] ins=[\(dumpUnits(tc.inserted))] undone=[\(dumpUnits(tUndone))] utf16=\(tUndone.utf16.count)")

let base = String(repeating: "a", count: 200_000)
let edited = base + "X"
let dictatedBase = base + " word"
let midEdit = (base as NSString).replacingCharacters(in: NSRange(location: 100_000, length: 0), with: "Z")

func median(_ body: () -> Void) -> Double {
    var samples: [Double] = []
    for _ in 0..<9 {
        let start = DispatchTime.now().uptimeNanoseconds
        body()
        samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000.0)
    }
    samples.sort()
    return samples[4]
}

var baseState = reduce(InteractionState(), .changeDraft(text: base, selection: TextRange(location: 200_000, length: 0))).state
let startDict = reduce(baseState, .startDictation(expanded: true, destination: .none))
let taskID = startDict.state.activeTaskID!
let afterSeg = reduce(startDict.state, .dictationSegment(taskID: taskID, text: "word")).state
let afterUser = reduce(afterSeg, .changeDraft(text: dictatedBase + "X", selection: TextRange(location: dictatedBase.utf16.count + 1, length: 0))).state
let afterSeg2 = reduce(afterUser, .dictationSegment(taskID: taskID, text: "tail")).state
let finished = reduce(reduce(afterSeg2, .finishDictation).state, .dictationFinished(taskID: taskID, remainingText: "")).state

let tEditEnd = median { _ = reduce(afterSeg, .changeDraft(text: dictatedBase + "X", selection: TextRange(location: dictatedBase.utf16.count + 1, length: 0))) }
let tEditMid = median { _ = reduce(baseState, .changeDraft(text: midEdit, selection: TextRange(location: 100_001, length: 0))) }
let tSeg = median { _ = reduce(afterUser, .dictationSegment(taskID: taskID, text: "tail")) }
let tUndoDuring = median { _ = reduce(afterSeg2, .undoDraft) }
let tRedoDuring = median { _ = reduce(reduce(afterSeg2, .undoDraft).state, .redoDraft) }
let tFinish = median { _ = reduce(reduce(afterSeg2, .finishDictation).state, .dictationFinished(taskID: taskID, remainingText: "")) }
let tUndoAfter = median { _ = reduce(finished, .undoDraft) }
let tRedoAfter = median { _ = reduce(reduce(finished, .undoDraft).state, .redoDraft) }

print(String(format: "PERF_200K_MS edit_end=%.3f edit_mid=%.3f segment=%.3f undo_during=%.3f redo_during=%.3f finish=%.3f undo_after=%.3f redo_after=%.3f", tEditEnd, tEditMid, tSeg, tUndoDuring, tRedoDuring, tFinish, tUndoAfter, tRedoAfter))
assert(max(tEditEnd, tEditMid, tSeg, tUndoDuring, tRedoDuring, tFinish, tUndoAfter, tRedoAfter) < 5.0)
_ = edited
"""

with tempfile.TemporaryDirectory(prefix="w4-1-probe-") as tmp:
    src_dir = Path(tmp) / "src"
    src_dir.mkdir()
    for p in sorted((root / "Sources/AmapoaniCore").glob("*.swift")):
        shutil.copy2(p, src_dir / p.name)
    (src_dir / "main.swift").write_text(probe_swift)
    binary = Path(tmp) / "probe"
    sources = sorted(str(p) for p in src_dir.glob("*.swift"))
    subprocess.run(["swiftc", "-O", "-swift-version", "6", "-o", str(binary), *sources], check=True)
    subprocess.run([str(binary)], check=True)
