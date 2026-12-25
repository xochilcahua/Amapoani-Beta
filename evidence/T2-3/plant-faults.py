import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

MUTATIONS = [
    (
        "Resume ignores the existing partial and sends no Range header",
        "Sources/AmapoaniSpeech/Models/ModelHTTP.swift",
        '''        if existingBytes > 0 {
            request.setValue("bytes=\\(existingBytes)-", forHTTPHeaderField: "Range")
        }''',
        '''        if existingBytes > 0 {
            _ = existingBytes
        }''',
    ),
    (
        "Corrupt download accepted without checksum verification",
        "Sources/AmapoaniSpeech/Models/ModelLibrary.swift",
        '''        guard fileSize(at: staging.url) == file.size else {
            try? FileManager.default.removeItem(at: staging.url)
            receipt.remove(path: staging.relative)
            try? receipt.save(to: directory)
            throw ModelLibraryError.checksumMismatch(path: file.localPath)
        }
        guard try await verifyCatalogFile(staging.url, file, fresh: true) else {''',
        '''        guard fileSize(at: staging.url) == file.size else {
            try? FileManager.default.removeItem(at: staging.url)
            receipt.remove(path: staging.relative)
            try? receipt.save(to: directory)
            throw ModelLibraryError.checksumMismatch(path: file.localPath)
        }
        guard try await verifyCatalogFile(staging.url, file, fresh: true) || true else {''',
    ),
    (
        "Preparation is not rerun after a system update",
        "Sources/AmapoaniSpeech/Models/ModelLibrary.swift",
        '''        if receipt.preparedBuild == build, sameCatalog,''',
        '''        if receipt.preparedBuild != nil, sameCatalog,''',
    ),
    (
        "Hash cache ignores modification time",
        "Sources/AmapoaniSpeech/Models/ModelHashCache.swift",
        '''            modificationSeconds: Int64(info.st_mtimespec.tv_sec),
            modificationNanoseconds: Int64(info.st_mtimespec.tv_nsec))''',
        '''            modificationSeconds: 0,
            modificationNanoseconds: 0)''',
    ),
    (
        "Removal deletes the whole folder instead of only receipt files",
        "Sources/AmapoaniSpeech/Models/ModelLibrary.swift",
        '''        for url in urls {
            do {
                if FileManager.default.fileExists(atPath: url.path) {
                    try FileManager.default.removeItem(at: url)
                }''',
        '''        for url in urls {
            do {
                if FileManager.default.fileExists(atPath: url.path) {
                    try FileManager.default.removeItem(at: directory)
                }''',
    ),
    (
        "Crash recovery loses the pending intention before a move",
        "Sources/AmapoaniSpeech/Models/ModelLibrary.swift",
        '''        receipt.files = finalFiles
        receipt.pending = pending
        try receipt.save(to: directory)''',
        '''        receipt.files = finalFiles
        receipt.pending = nil
        try receipt.save(to: directory)''',
    ),
    (
        "Symlink check below the model root is disabled",
        "Sources/AmapoaniSpeech/Models/ModelPathSafety.swift",
        '''            if (info.st_mode & S_IFMT) == S_IFLNK {''',
        '''            if false, (info.st_mode & S_IFMT) == S_IFLNK {''',
    ),
    (
        "Legacy macOS reading set loses the fast Kokoro files",
        "Sources/AmapoaniSpeech/Models/ModelCatalog.swift",
        '''            files: macOSMajorVersion < 27 ? readingFiles27 + readingLegacyFiles : readingFiles27)''',
        '''            files: macOSMajorVersion < 0 ? readingFiles27 + readingLegacyFiles : readingFiles27)''',
    ),
    (
        "Capability lock no longer blocks a second instance",
        "Sources/AmapoaniSpeech/Models/ModelFileLock.swift",
        '''                    if flock(fd, LOCK_EX | LOCK_NB) == 0 {''',
        '''                    if true {''',
    ),
    (
        "Voice rows are written in reverse order",
        "Sources/AmapoaniSpeech/Models/ModelVoiceConverter.swift",
        '''        for index in 1...rows {''',
        '''        for index in (1...rows).reversed() {''',
    ),
    (
        "HTTP 416 no longer retries once from zero",
        "Sources/AmapoaniSpeech/Models/ModelLibrary.swift",
        '''                if case .rangeNotSatisfiable = error, existingBytes > 0, !retriedFromZero {''',
        '''                if case .rangeNotSatisfiable = error, existingBytes > 0, retriedFromZero {''',
    ),
    (
        "Retry-After limit is ignored",
        "Sources/AmapoaniSpeech/Models/ModelHTTP.swift",
        '''                let delay = min(max(0, error.retryAfter ?? 1), maxRetryAfterSeconds)''',
        '''                let delay = max(0, error.retryAfter ?? 1)''',
    ),
    (
        "HTTP 404 is reported as an unexpected page",
        "Sources/AmapoaniSpeech/Models/ModelHTTP.swift",
        '''        case 404:
            finish(.failure(ModelLibraryError.notFound(path: displayPath)))''',
        '''        case 404:
            finish(.failure(ModelLibraryError.unexpectedPage(path: displayPath)))''',
    ),
    (
        "Staging cleanup leaves orphaned compile and copy leftovers",
        "Sources/AmapoaniSpeech/Models/ModelLibrary.swift",
        '''        var keep = Set<String>()
        for child in children {''',
        '''        var keep = Set<String>()
        for child in children where false {''',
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
                ["swift", "test", "--filter", "ModelLibraryTests"],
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
