import os
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "evidence/W4-2/pictures"
OUT.mkdir(parents=True, exist_ok=True)

DRIVER = """import AppKit
import Foundation

_ = NSApplication.shared
NSApplication.shared.setActivationPolicy(.prohibited)

let outputDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let suiteName = "local.amapoani.settings-pictures.\\(UUID().uuidString)"
let defaults = UserDefaults(suiteName: suiteName)!
defer { defaults.removePersistentDomain(forName: suiteName) }

var prefs = Preferences(defaults: defaults)
prefs.readingVoice = .heart
prefs.spanishReadingVoice = .alex
prefs.readingSpeedPercent = 115
prefs.idleMinutes = 5
prefs.readingMinutes = 30
prefs.dictationMinutes = 10
prefs.speechLanguage = .automatic
prefs.capsuleExpansion = .upward
prefs.capsulePosition = .bottomCenter
prefs.appearance = .system
prefs.iconStyle = .automatic
let sharedFolderPath = "/Users/owner/Library/Application Support/Local Speech Models"
prefs.modelFolder = sharedFolderPath

let readingPath = "/Users/owner/Library/Application Support/Local Speech Models/ahampo-kokoro-v3"
let dictationPath = "/Users/owner/Library/Application Support/Local Speech Models/ahampo-parakeet-ultra"
let sampleSearchPaths = [
    "/Volumes/ExternalDrive/Shared Speech Models",
    "/Users/owner/.cache/fluidaudio/Models",
]

func makeState(
    readingStatus: SettingsModelStatus = .missing,
    readingDisk: Int64 = 0,
    dictationStatus: SettingsModelStatus = .missing,
    dictationDisk: Int64 = 0,
    searchPaths: [String] = sampleSearchPaths,
    statusMessage: String = "",
    micKey: SettingsMicrophoneKeyState = .active,
    accessibilityAllowed: Bool = true,
    clipboardAllowed: Bool = false,
    voicePreviewMessage: String = ""
) -> SettingsViewState {
    SettingsViewState(
        models: SettingsModelsState(
            sharedFolderPath: sharedFolderPath,
            searchPaths: searchPaths,
            rows: [
                SettingsModelRowState(
                    id: .reading,
                    status: readingStatus,
                    diskUsageBytes: readingDisk,
                    expectedBytes: 382_000_000,
                    folderPath: readingPath
                ),
                SettingsModelRowState(
                    id: .dictation,
                    status: dictationStatus,
                    diskUsageBytes: dictationDisk,
                    expectedBytes: 632_000_000,
                    folderPath: dictationPath
                ),
            ],
            statusMessage: statusMessage
        ),
        access: SettingsAccessState(
            accessibilityAllowed: accessibilityAllowed,
            clipboardAllowed: clipboardAllowed,
            clipboardSupported: true,
            appBundlePath: "/Applications/Amapoani.app",
            microphoneMessage: "Microphone ready for a five-second test.",
            isMicrophoneCheckRunning: false
        ),
        microphoneKey: micKey,
        voicePreview: SettingsVoicePreviewState(playingVoice: nil, message: voicePreviewMessage),
        subtitle: "Version 2.0 (preview)"
    )
}

let defaultState = makeState(
    readingStatus: .ready,
    readingDisk: 382_000_000,
    dictationStatus: .missing,
    dictationDisk: 0,
    voicePreviewMessage: "Reference sample · Natural pauses · 1×"
)

let appearances: [(String, CapsuleAppearance)] = [
    ("light", CapsuleAppearance(isDark: false)),
    ("dark", CapsuleAppearance(isDark: true)),
]

for (mode, appearance) in appearances {
    for page in SettingsPage.allCases {
        let url = outputDir.appendingPathComponent("page-\\(page.rawValue)-\\(mode).png")
        try SettingsSnapshot.writePNG(
            page: page,
            defaults: defaults,
            state: defaultState,
            appearance: appearance,
            to: url
        )
    }

    try SettingsSnapshot.writePNG(
        page: .models,
        defaults: defaults,
        state: makeState(
            readingStatus: .downloading(received: 164_000_000, expected: 382_000_000),
            dictationStatus: .downloading(received: 410_000_000, expected: 632_000_000)
        ),
        appearance: appearance,
        to: outputDir.appendingPathComponent("models-downloading-\\(mode).png")
    )

    try SettingsSnapshot.writePNG(
        page: .models,
        defaults: defaults,
        state: makeState(
            readingStatus: .preparing,
            readingDisk: 382_000_000,
            dictationStatus: .ready,
            dictationDisk: 632_000_000
        ),
        appearance: appearance,
        to: outputDir.appendingPathComponent("models-preparing-\\(mode).png")
    )

    try SettingsSnapshot.writePNG(
        page: .models,
        defaults: defaults,
        state: makeState(
            readingStatus: .failed(
                reason: "Could not reach the server. Your partial download was kept; resume to continue.",
                canResume: true
            ),
            readingDisk: 148_000_000,
            dictationStatus: .failed(
                reason: "First-time preparation was cancelled. Try again to finish setup.",
                canResume: false
            ),
            dictationDisk: 632_000_000
        ),
        appearance: appearance,
        to: outputDir.appendingPathComponent("models-failed-\\(mode).png")
    )

    try SettingsSnapshot.writePNG(
        page: .models,
        defaults: defaults,
        state: makeState(
            readingStatus: .ready,
            readingDisk: 382_000_000,
            dictationStatus: .ready,
            dictationDisk: 632_000_000
        ),
        appearance: appearance,
        to: outputDir.appendingPathComponent("models-ready-\\(mode).png")
    )
}

try SettingsSnapshot.writePNG(
    page: .capsule,
    defaults: defaults,
    state: defaultState,
    appearance: CapsuleAppearance(isDark: false),
    labels: .spanishStress,
    size: SettingsStyle.minimumWindowSize,
    to: outputDir.appendingPathComponent("stress-spanish-capsule-min-light.png")
)

try SettingsSnapshot.writePNG(
    page: .speech,
    defaults: defaults,
    state: defaultState,
    appearance: CapsuleAppearance(isDark: false),
    labels: .spanishStress,
    size: SettingsStyle.minimumWindowSize,
    to: outputDir.appendingPathComponent("stress-spanish-speech-min-light.png")
)

try SettingsSnapshot.writePNG(
    page: .models,
    defaults: defaults,
    state: makeState(
        readingStatus: .preparing,
        readingDisk: 382_000_000,
        dictationStatus: .failed(
            reason: "No se pudo completar la descarga; se conservó el progreso parcial.",
            canResume: true
        ),
        dictationDisk: 210_000_000
    ),
    appearance: CapsuleAppearance(isDark: true),
    labels: .spanishStress,
    size: SettingsStyle.minimumWindowSize,
    to: outputDir.appendingPathComponent("stress-spanish-models-min-dark.png")
)

let timingSuite = "local.amapoani.settings-timing.\\(UUID().uuidString)"
let timingDefaults = UserDefaults(suiteName: timingSuite)!
defer { timingDefaults.removePersistentDomain(forName: timingSuite) }
let clock = ContinuousClock()
var openRuns: [Double] = []
var modelsRuns: [Double] = []
for _ in 0..<9 {
    let t0 = clock.now
    let c = SettingsWindowController(defaults: timingDefaults, initialPage: .capsule)
    c.refreshPreferences()
    let d0 = t0.duration(to: clock.now)
    openRuns.append(Double(d0.components.seconds) * 1000.0 + Double(d0.components.attoseconds) / 1e15)

    let t1 = clock.now
    let m = SettingsWindowController(defaults: timingDefaults, initialPage: .models)
    m.refreshPreferences()
    let d1 = t1.duration(to: clock.now)
    modelsRuns.append(Double(d1.components.seconds) * 1000.0 + Double(d1.components.attoseconds) / 1e15)
}
let openSorted = openRuns.sorted()
let modelsSorted = modelsRuns.sorted()
print(String(format: "release open median capsule: %.2f ms (min %.2f, max %.2f)", openSorted[4], openSorted[0], openSorted[8]))
print(String(format: "release open median models: %.2f ms (min %.2f, max %.2f)", modelsSorted[4], modelsSorted[0], modelsSorted[8]))
print("rendered 21 pictures to \\(outputDir.path)")
"""

def copy_stripped(src: Path, dst: Path):
    text = src.read_text(encoding="utf-8")
    text = re.sub(r"^import AmapoaniCore\n", "", text, flags=re.M)
    dst.write_text(text, encoding="utf-8")

def cleanup_old():
    for obsolete in ["render-pictures.sh", "list_files.py"]:
        path = ROOT / "evidence/W4-2" / obsolete
        if path.exists():
            path.unlink()

cleanup_old()

with tempfile.TemporaryDirectory(prefix="amapoani-settings-pics-") as tmp:
    src_dir = Path(tmp) / "src"
    src_dir.mkdir()
    for p in sorted((ROOT / "Sources/AmapoaniCore").glob("*.swift")):
        shutil.copy2(p, src_dir / p.name)
    copy_stripped(ROOT / "Sources/AmapoaniUI/Capsule/CapsuleTheme.swift", src_dir / "CapsuleTheme.swift")
    for p in sorted((ROOT / "Sources/AmapoaniUI/Settings").glob("*.swift")):
        copy_stripped(p, src_dir / p.name)
    (src_dir / "main.swift").write_text(DRIVER, encoding="utf-8")
    binary = Path(tmp) / "render-settings"
    sources = [str(p) for p in sorted(src_dir.glob("*.swift"))]
    subprocess.run(
        ["swiftc", "-O", "-swift-version", "6", "-o", str(binary), *sources, "-framework", "AppKit"],
        check=True,
    )
    subprocess.run([str(binary), str(OUT)], check=True)
