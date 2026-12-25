import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

MUTATIONS = [
    (
        "Short paragraph no longer inherits the previous language",
        "Sources/AmapoaniSpeech/Engines/SpeechTextPlanner.swift",
        '''            } else if paragraphText.count < 20, let previous {
                language = previous''',
        '''            } else if paragraphText.count < 0, let previous {
                language = previous''',
    ),
    (
        "German is spoken as English instead of refused",
        "Sources/AmapoaniSpeech/Engines/SpeechTextPlanner.swift",
        '''        case "de": throw SpeechError.unsupportedLanguage("de")''',
        '''        case "de": return .english''',
    ),
    (
        "UTF-16 base offset is dropped from aligned word ranges",
        "Sources/AmapoaniSpeech/Engines/SpeechTextAlignment.swift",
        '''            let localLocation = range.location - baseOffset''',
        '''            let localLocation = range.location''',
    ),
    (
        "Unknown voice reports the wrong error",
        "Sources/AmapoaniSpeech/Engines/KokoroSpeechSynthesizer.swift",
        '''            guard let voice = voices[language] else { continue }
            guard KokoroVoiceCatalog.isKnown(voice) else {
                throw SpeechError.unknownVoice(voice)
            }''',
        '''            guard let voice = voices[language] else { continue }
            guard KokoroVoiceCatalog.isKnown(voice) else {
                throw SpeechError.engineFailure(voice)
            }''',
    ),
    (
        "Parakeet accepts an invalid sample rate",
        "Sources/AmapoaniSpeech/Engines/ParakeetSpeechTranscriber.swift",
        '''        guard request.sampleRate == TranscriptionRequest.sampleRate else {''',
        '''        guard request.sampleRate == TranscriptionRequest.sampleRate || request.sampleRate > 0 else {''',
    ),
]


def main():
    env = dict(os.environ)
    env.pop("AMAPOANI_SPEECH_MODELS", None)
    rows = []
    for name, relative, old, new in MUTATIONS:
        path = ROOT / relative
        original = path.read_text()
        if original.count(old) != 1:
            print(f"mutation pattern not unique for: {name}", file=sys.stderr)
            return 2
        try:
            path.write_text(original.replace(old, new, 1))
            result = subprocess.run(
                ["swift", "test", "--filter", "AmapoaniSpeechTests"],
                cwd=ROOT,
                env=env,
                capture_output=True,
                text=True,
            )
            output = result.stdout + "\n" + result.stderr
            failures = re.findall(r'✘ Test "([^"]+)"', output)
            if not failures and result.returncode != 0:
                failures = re.findall(r"error: .+", output)
            unique = []
            for failure in failures:
                if failure not in unique:
                    unique.append(failure)
            if result.returncode == 0 or not unique:
                print(f"fault not caught: {name}", file=sys.stderr)
                return 1
            for failure in unique:
                rows.append((name, failure, result.returncode))
        finally:
            path.write_text(original)
    subprocess.run(["swift", "build", "--build-tests"], cwd=ROOT, env=env, capture_output=True, text=True)
    print("| Fault | Failing test | Exit |")
    print("| --- | --- | ---: |")
    for name, failure, code in rows:
        print(f"| {name} | {failure} | {code} |")
    return 0


if __name__ == "__main__":
    sys.exit(main())
