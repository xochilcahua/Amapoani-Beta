import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT_PATH = os.path.join(ROOT, "evidence", "W4-3", "faults.txt")

FAULTS = [
    (
        "skip-model-block-check",
        "Sources/AmapoaniFeatures/Shell/AppShell.swift",
        "        guard dependencies.modelLibrary != nil else { return nil }",
        "        return nil",
    ),
    (
        "skip-unload-before-remove",
        "Sources/AmapoaniFeatures/Settings/SettingsController.swift",
        "        await changeGuard.prepareForModelChange(capability)\n        do {\n            try await modelLibrary.remove(capability)",
        "        do {\n            try await modelLibrary.remove(capability)",
    ),
    (
        "allow-active-mic-key-when-off",
        "Sources/AmapoaniFeatures/Settings/SettingsController.swift",
        "        if !prefs.microphoneKeyShortcut && microphoneKeyStatus == .active {\n            effectiveMicrophoneKeyStatus = .off",
        "        if false && !prefs.microphoneKeyShortcut && microphoneKeyStatus == .active {\n            effectiveMicrophoneKeyStatus = .off",
    ),
    (
        "skip-stop-voice-preview-on-read",
        "Sources/AmapoaniFeatures/Shell/AppShell.swift",
        "        case .startReading(let start):\n            dependencies.settings.stopVoicePreview()",
        "        case .startReading(let start):",
    ),
    (
        "ignore-configured-reading-language",
        "Sources/AmapoaniFeatures/Shell/ShellContracts.swift",
        "        let language = Preferences(defaults: defaults).speechLanguage",
        "        let language = AmapoaniCore.SpeechLanguage.automatic",
    ),
]


def main():
    lines = []
    all_caught = True
    for name, rel_path, target, replacement in FAULTS:
        full_path = os.path.join(ROOT, rel_path)
        with open(full_path, "r", encoding="utf-8") as handle:
            original = handle.read()
        if target not in original:
            print(f"FAULT TARGET NOT FOUND: {name} in {rel_path}", file=sys.stderr)
            sys.exit(1)
        mutated = original.replace(target, replacement, 1)
        try:
            with open(full_path, "w", encoding="utf-8") as handle:
                handle.write(mutated)
            proc = subprocess.run(
                ["swift", "test", "--filter", "WiringTests"],
                cwd=ROOT,
                capture_output=True,
                text=True,
                timeout=120,
            )
            caught = proc.returncode != 0
            status = "CAUGHT" if caught else "MISSED"
            lines.append(f"{name}: {status} (exit {proc.returncode})")
            print(lines[-1])
            if not caught:
                all_caught = False
        finally:
            with open(full_path, "w", encoding="utf-8") as handle:
                handle.write(original)
    with open(OUT_PATH, "w", encoding="utf-8") as handle:
        handle.write("\n".join(lines) + "\n")
    if not all_caught:
        sys.exit(1)


if __name__ == "__main__":
    main()
