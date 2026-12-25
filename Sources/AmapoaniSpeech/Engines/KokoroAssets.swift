import Foundation

enum KokoroAssets {
    static let revision = "8707eee7982d47e7d8010b20af482dff78ef3ca4"
    static let languageRootRelative = "kokoro-82m-coreml/ANE-v3/\(revision)/en"
    static let buckets = [100, 120, 140, 160, 180, 200, 240]
    static let baseBundleNames = [
        "base/KokoroAlbert.mlmodelc",
        "base/KokoroPostAlbert.mlmodelc",
        "base/KokoroProsody_v2.mlmodelc",
        "base/KokoroTail_v2.mlmodelc",
        "base/KokoroNoise_v2.mlmodelc",
        "base/KokoroVocoder.mlmodelc",
        "base/KokoroVocoder_v2.mlmodelc",
    ]
    static let fastAlbertNames = [
        "fast/KokoroAlbert_32.mlmodelc",
        "fast/KokoroAlbert_64.mlmodelc",
        "fast/KokoroAlbert_128.mlmodelc",
    ]
    static let decoderNames = buckets.map { "decoder/KokoroDecoderPre_\($0).mlmodelc" }
    static let foldNames = buckets.map { "fold/KokoroGeneratorFold_\($0).mlmodelc" }
    static let g2pNames = [
        "kokoro/G2PEncoder.mlmodelc",
        "kokoro/G2PDecoder.mlmodelc",
        "kokoro/g2p_vocab.json",
    ]

    static var currentMajorVersion: Int {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    }

    static func isMetalFreeOS(macOSMajorVersion: Int = currentMajorVersion) -> Bool {
        macOSMajorVersion >= 27
    }

    static func usesFastVocoder(macOSMajorVersion: Int = currentMajorVersion) -> Bool {
        !isMetalFreeOS(macOSMajorVersion: macOSMajorVersion)
    }

    static func usesFoldedGenerator(_ enabled: Bool, macOSMajorVersion: Int = currentMajorVersion) -> Bool {
        isMetalFreeOS(macOSMajorVersion: macOSMajorVersion) && enabled
    }

    static func requiredEntries(
        languages: Set<SpeechLanguage>,
        voices: Set<String>,
        foldedGenerator: Bool,
        macOSMajorVersion: Int = currentMajorVersion
    ) -> [String] {
        var entries: [String] = []
        let root = languageRootRelative
        entries.append("\(root)/manifest.json")
        entries.append("\(root)/vocab.json")
        entries.append("\(root)/base-index-v3.json")
        entries.append("\(root)/vocoder-v2-index-v3.json")
        entries.append(contentsOf: baseBundleNames.map { "\(root)/\($0)" })
        entries.append(contentsOf: fastAlbertNames.map { "\(root)/\($0)" })
        if usesFastVocoder(macOSMajorVersion: macOSMajorVersion) {
            entries.append("\(root)/fast/KokoroSourceGenerator.mlmodelc")
            entries.append("\(root)/fast/native-source.json")
            entries.append(contentsOf: decoderNames.map { "\(root)/\($0)" })
        } else if usesFoldedGenerator(foldedGenerator, macOSMajorVersion: macOSMajorVersion) {
            entries.append("\(root)/fast/native-source.json")
            entries.append(contentsOf: decoderNames.map { "\(root)/\($0)" })
            entries.append(contentsOf: foldNames.map { "\(root)/\($0)" })
        }
        if languages.contains(.english) {
            entries.append(contentsOf: g2pNames)
            entries.append("kokoro/us_lexicon_cache.json")
        }
        if languages.contains(.spanish) {
            entries.append("kokoro/es_lexicon_cache.json")
        }
        for voice in voices.sorted() {
            entries.append("\(root)/voices/\(voice).bin")
        }
        return entries.sorted()
    }

    static func missingFiles(
        in root: URL,
        languages: Set<SpeechLanguage>,
        voices: Set<String>,
        foldedGenerator: Bool,
        macOSMajorVersion: Int = currentMajorVersion
    ) -> [String] {
        var missing: [String] = []
        for entry in requiredEntries(
            languages: languages, voices: voices, foldedGenerator: foldedGenerator,
            macOSMajorVersion: macOSMajorVersion)
        {
            if entry.contains("/voices/") && entry.hasSuffix(".bin") {
                continue
            }
            if !entryExists(root, entry) {
                missing.append(entry)
            }
        }
        for voice in voices.sorted() {
            if !voiceExists(root, voice: voice) {
                let canonical = "\(languageRootRelative)/voices/\(voice).bin"
                if !missing.contains(canonical), !missing.contains("\(languageRootRelative)/\(voice).bin") {
                    missing.append(canonical)
                }
            }
        }
        return Array(Set(missing)).sorted()
    }

    static func entryExists(_ root: URL, _ entry: String) -> Bool {
        let url = root.appendingPathComponent(entry)
        if entry.hasSuffix(".mlmodelc") {
            if isCompleteCompiledBundle(url) {
                return true
            }
            let package = URL(fileURLWithPath: String(url.path.dropLast(".mlmodelc".count)) + ".mlpackage")
            return isCompletePackage(package)
        }
        if entry.hasSuffix(".mlpackage") {
            return isCompletePackage(url)
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
            !isDirectory.boolValue
        else { return false }
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
        return size > 0
    }

    static func voiceExists(_ root: URL, voice: String) -> Bool {
        for path in [
            "\(languageRootRelative)/voices/\(voice).bin",
            "\(languageRootRelative)/\(voice).bin",
        ] {
            let url = root.appendingPathComponent(path)
            if let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?
                .int64Value, size > 0
            {
                return true
            }
        }
        return false
    }

    static func isCompleteCompiledBundle(_ url: URL) -> Bool {
        let required = ["coremldata.bin", "model.mil", "weights/weight.bin"]
        return required.allSatisfy { item in
            let path = url.appendingPathComponent(item).path
            return FileManager.default.fileExists(atPath: path)
        }
    }

    static func isCompletePackage(_ url: URL) -> Bool {
        let required = [
            "Manifest.json",
            "Data/com.apple.CoreML/model.mlmodel",
            "Data/com.apple.CoreML/weights/weight.bin",
        ]
        return required.allSatisfy { item in
            FileManager.default.fileExists(atPath: url.appendingPathComponent(item).path)
        }
    }

    static func diskSizeBytes(
        in root: URL,
        languages: Set<SpeechLanguage>,
        voices: Set<String>,
        foldedGenerator: Bool,
        macOSMajorVersion: Int = currentMajorVersion
    ) -> Int64 {
        var seen = Set<String>()
        var total: Int64 = 0
        func add(_ url: URL) {
            let path = url.standardizedFileURL.path
            guard seen.insert(path).inserted else { return }
            total += directorySize(url)
        }
        for entry in requiredEntries(
            languages: languages, voices: voices, foldedGenerator: foldedGenerator,
            macOSMajorVersion: macOSMajorVersion)
        {
            let url = root.appendingPathComponent(entry)
            if entry.hasSuffix(".mlmodelc") {
                let package = URL(fileURLWithPath: String(url.path.dropLast(".mlmodelc".count)) + ".mlpackage")
                add(url)
                add(package)
            } else if entry.hasSuffix(".bin"), entry.contains("/voices/") {
                let voice = url.deletingPathExtension().lastPathComponent
                let alt = root.appendingPathComponent("\(languageRootRelative)/\(voice).bin")
                if FileManager.default.fileExists(atPath: url.path) {
                    add(url)
                } else if FileManager.default.fileExists(atPath: alt.path) {
                    add(alt)
                }
            } else {
                add(url)
            }
        }
        return total
    }

    static func directorySize(_ url: URL) -> Int64 {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return 0 }
        if !isDirectory.boolValue {
            return (try? fm.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
        }
        guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
        else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            if values?.isRegularFile == true {
                total += Int64(values?.fileSize ?? 0)
            }
        }
        return total
    }
}
