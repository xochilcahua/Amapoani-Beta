import Foundation
import Testing
@testable import AmapoaniSpeech

@Suite("Model catalog")
struct ModelCatalogTests {
    static let repositoryRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    @Test("Catalog lists published source files with explicit hash kinds")
    func catalogShape() throws {
        let dictation = ModelCatalog.dictation
        #expect(dictation.capability == .dictation)
        #expect(dictation.repository == "FluidInference/parakeet-ultra-coreml")
        #expect(dictation.files.count == 18)
        #expect(dictation.totalBytes == 632_162_964)
        #expect(ModelCatalog.kokoroV3Revision == "8707eee7982d47e7d8010b20af482dff78ef3ca4")
        #expect(ModelCatalog.kokoroBaseRevision == "006395f65025af251858b1ab0a7178a6a1e73f9f")
        #expect(ModelCatalog.kokoroVocoderRevision == "89102029b6d998c48a76a613805905a9704f1055")
        #expect(ModelCatalog.parakeetRevision == "95eaa59a39d4394f047a4dc5cce480388a60d1b6")
        #expect(Set(dictation.files.map(\.revision)) == [ModelCatalog.parakeetRevision])
        for file in dictation.files {
            #expect(!file.remotePath.isEmpty)
            #expect(!file.localPath.isEmpty)
            #expect(!file.remotePath.hasPrefix("/"))
            #expect(!file.localPath.hasPrefix("/"))
            #expect(file.size > 0)
            #expect(file.hashValue.count >= 40)
            #expect(file.sha256?.count == 64 || file.gitBlobOid?.count == 40)
        }
        #expect(Set(dictation.files.map(\.localPath)).count == dictation.files.count)
        #expect(Set(dictation.files.map(\.remotePath)).count == dictation.files.count)
        #expect(dictation.files.allSatisfy { $0.hashKind == .sha256 })

        let kokoroRevisions = Set([
            ModelCatalog.kokoroV3Revision,
            ModelCatalog.kokoroBaseRevision,
            ModelCatalog.kokoroVocoderRevision,
        ])
        let expectedVoiceOIDs: [String: String] = [
            "voices/af_bella.json": "9988dab5bfcebb4335d2f41f3e3da8ce82012807",
            "voices/am_michael.json": "305dc5909f1b576076705a0f4679930ce9f70926",
            "voices/bf_emma.json": "cdd485eece9d71abce05d4781c3677a779210043",
            "voices/ef_dora.json": "f8548bd1849b896e0c28837abe4c761a44dc372b",
            "voices/em_alex.json": "fc7e31f40ae459a6f92d64f78c18f75f6bdbc5e7",
        ]
        func verifyReading(_ reading: ModelAssetSet, version: Int) throws {
            let legacy = version < 27
            #expect(reading.capability == .reading)
            #expect(reading.repository == "FluidInference/kokoro-82m-coreml")
            #expect(reading.files.count == (legacy ? 81 : 56))
            #expect(reading.totalBytes == (legacy ? 454_640_214 : 178_807_964))
            #expect(Set(reading.files.map(\.revision)) == kokoroRevisions)
            for file in reading.files {
                #expect(!file.remotePath.isEmpty)
                #expect(!file.localPath.isEmpty)
                #expect(!file.remotePath.hasPrefix("/"))
                #expect(!file.localPath.hasPrefix("/"))
                #expect(file.size > 0)
                #expect(file.hashValue.count >= 40)
                #expect(file.sha256?.count == 64 || file.gitBlobOid?.count == 40)
            }
            #expect(Set(reading.files.map(\.localPath)).count == reading.files.count)
            #expect(Set(reading.files.map { "\($0.revision):\($0.remotePath)" }).count == reading.files.count)
            #expect(reading.files.filter { $0.hashKind == .gitBlobOid }.count == (legacy ? 6 : 5))
            #expect(reading.files.filter { $0.hashKind == .sha256 }.count == (legacy ? 75 : 51))
            #expect(reading.files.contains { $0.localPath.contains(".mlpackage/") })
            #expect(reading.files.contains { $0.localPath.hasSuffix("/en/voices/af_heart.bin") })
            #expect(!reading.files.contains { $0.localPath.hasSuffix("base-index-v3.json") })
            #expect(!reading.files.contains { $0.localPath.hasSuffix("vocoder-v2-index-v3.json") })
            let voiceJSONs = reading.files.filter {
                $0.remotePath.hasPrefix("voices/") && $0.remotePath.hasSuffix(".json")
            }
            #expect(voiceJSONs.count == 5)
            for file in voiceJSONs {
                #expect(file.revision == ModelCatalog.kokoroBaseRevision)
                #expect(file.hashKind == .gitBlobOid)
                #expect(file.hashValue == expectedVoiceOIDs[file.remotePath])
                #expect(file.localPath.hasSuffix(".json"))
            }
            let heart = try #require(reading.files.first { $0.remotePath == "ANE/af_heart.bin" })
            #expect(heart.localPath.hasSuffix("/en/voices/af_heart.bin"))
            #expect(heart.revision == ModelCatalog.kokoroBaseRevision)
            #expect(
                heart.hashValue
                    == "d583ccff3cdca2f7fae535cb998ac07e9fcb90f09737b9a41fa2734ec44a8f0b")
            #expect(heart.lfsObjectID == heart.hashValue)
            let generator = reading.files.filter {
                $0.remotePath.hasPrefix("ANE-v3/fast/KokoroSourceGenerator.mlpackage/")
            }
            #expect(generator.count == (legacy ? 3 : 0))
            let nativeSource = reading.files.filter {
                $0.remotePath == "ANE-v3/fast/native-source.json"
            }
            #expect(nativeSource.count == (legacy ? 1 : 0))
            let decoders = reading.files.filter { $0.remotePath.hasPrefix("ANE-v3/decoder/") }
            #expect(!decoders.isEmpty == legacy)
        }
        try verifyReading(ModelCatalog.reading(macOSMajorVersion: 27), version: 27)
        try verifyReading(ModelCatalog.reading(macOSMajorVersion: 26), version: 26)
        try verifyReading(ModelCatalog.reading(macOSMajorVersion: 15), version: 15)
        #expect(ModelCatalog.reading(macOSMajorVersion: 26) == ModelCatalog.reading(macOSMajorVersion: 15))
        #expect(ModelCatalog.assetSet(for: .reading) == ModelCatalog.reading)
        #expect(ModelCatalog.assetSet(for: .dictation) == dictation)
        #expect(ModelCatalog.voiceBinDigests.count == 6)
    }

    @Test("Catalog maps published paths to local engine paths")
    func pathMapping() throws {
        for version in [27, 26] {
            let reading = ModelCatalog.reading(macOSMajorVersion: version)
            let manifest = try #require(reading.files.first { $0.remotePath == "ANE-v3/manifest.json" })
            #expect(manifest.revision == ModelCatalog.kokoroV3Revision)
            #expect(
                manifest.localPath
                    == "kokoro-82m-coreml/ANE-v3/\(ModelCatalog.kokoroV3Revision)/en/manifest.json")
            let g2p = try #require(reading.files.first { $0.remotePath == "G2PEncoder.mlmodelc/model.mil" })
            #expect(g2p.localPath == "kokoro/G2PEncoder.mlmodelc/model.mil")
            #expect(g2p.revision == ModelCatalog.kokoroV3Revision)
            let lexicon = try #require(reading.files.first { $0.remotePath == "us_lexicon_cache.json" })
            #expect(lexicon.localPath == "kokoro/us_lexicon_cache.json")
            let base = try #require(reading.files.first { $0.remotePath == "ANE/KokoroAlbert.mlpackage/Manifest.json" })
            #expect(base.revision == ModelCatalog.kokoroBaseRevision)
            #expect(base.localPath.hasSuffix("/en/base/KokoroAlbert.mlpackage/Manifest.json"))
            let vocoder = try #require(reading.files.first { $0.remotePath == "ANE/KokoroVocoder_v2.mlmodelc/model.mil" })
            #expect(vocoder.revision == ModelCatalog.kokoroVocoderRevision)
            #expect(vocoder.localPath.hasSuffix("/en/base/KokoroVocoder_v2.mlmodelc/model.mil"))
            let vocab = try #require(reading.files.first { $0.remotePath == "ANE/vocab.json" })
            #expect(vocab.localPath.hasSuffix("/en/vocab.json"))
        }
        let dictation = ModelCatalog.dictation
        let parakeetVocab = try #require(dictation.files.first { $0.remotePath == "parakeet_vocab.json" })
        #expect(parakeetVocab.localPath == "parakeet_vocab.json")
    }

    @Test("Catalog entries exist in the saved Hugging Face lists")
    func catalogMatchesSavedTrees() throws {
        let treeDirectory = Self.repositoryRoot.appendingPathComponent("work/hf-trees")
        guard FileManager.default.fileExists(atPath: treeDirectory.path) else { return }
        let treeFiles = try FileManager.default.contentsOfDirectory(
            at: treeDirectory, includingPropertiesForKeys: nil)
        var trees: [String: [String: [String: Any]]] = [:]
        for url in treeFiles where url.pathExtension == "json" {
            let stem = url.deletingPathExtension().lastPathComponent
            guard let at = stem.lastIndex(of: "@") else { continue }
            let revision = String(stem[stem.index(after: at)...])
            let data = try Data(contentsOf: url)
            let array = try #require(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
            var byPath: [String: [String: Any]] = [:]
            for item in array {
                if let path = item["path"] as? String { byPath[path] = item }
            }
            trees[revision] = byPath
        }
        let readingFiles =
            ModelCatalog.reading(macOSMajorVersion: 27).files
            + ModelCatalog.reading(macOSMajorVersion: 26).files
        for file in readingFiles + ModelCatalog.dictation.files {
            let tree = try #require(trees[file.revision], "missing tree for \(file.revision)")
            let entry = try #require(tree[file.remotePath], "missing \(file.remotePath)")
            #expect((entry["size"] as? NSNumber)?.int64Value == file.size)
            let oid = try #require(entry["oid"] as? String)
            #expect(file.gitObjectID == oid)
            if let lfs = entry["lfs"] as? [String: Any], let lfsOID = lfs["oid"] as? String {
                #expect(file.hashKind == .sha256)
                #expect(file.hashValue == lfsOID)
                #expect(file.lfsObjectID == lfsOID)
            } else {
                #expect(file.lfsObjectID == nil)
                if file.hashKind == .gitBlobOid {
                    #expect(file.hashValue == oid)
                } else {
                    #expect(file.sha256?.count == 64)
                }
            }
        }
    }

    @Test("Fake model library satisfies the shared contract")
    func fakeLibraryContract() async throws {
        let fake = FakeModelLibrary()
        let stream = await fake.updates()
        let readySeen = Task { () -> Bool in
            for await (capability, state) in stream {
                if capability == .reading, state == .ready { return true }
            }
            return false
        }
        let state = try await fake.prepare(.reading) { _, _ in }
        #expect(state == .ready)
        #expect(await fake.state(for: .reading) == .ready)
        #expect(await readySeen.value)
        #expect(await fake.prepareCalls == [.reading])
        try await fake.remove(.reading)
        #expect(await fake.state(for: .reading) == .missing)
        #expect(await fake.removeCalls == [.reading])
    }
}
