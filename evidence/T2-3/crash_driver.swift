import CryptoKit
import Darwin
import Foundation

struct DriverError: Error {}

@main
struct CrashDriver {
    struct Stop: Error {}

    static func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    static func sourceSet() -> ModelAssetSet {
        let prefix = "models/Test"
        let files: [(String, Data)] = [
            ("\(prefix).mlpackage/Manifest.json", Data("{\"manifest\":true}".utf8)),
            ("\(prefix).mlpackage/Data/com.apple.CoreML/model.mlmodel", Data(repeating: 0x11, count: 128)),
            ("\(prefix).mlpackage/Data/com.apple.CoreML/weights/weight.bin", Data(repeating: 0x22, count: 256)),
        ]
        return ModelAssetSet(
            capability: .reading, repository: "Test/driver",
            files: files.map { item in
                ModelFile(
                    remotePath: item.0, localPath: item.0, revision: "rev-1",
                    size: Int64(item.1.count), hashKind: .sha256,
                    hashValue: sha256(item.1), gitObjectID: "")
            })
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func basicSet() -> ModelAssetSet {
        let data = Data("model bytes".utf8)
        return ModelAssetSet(
            capability: .reading, repository: "Test/driver",
            files: [
                ModelFile(
                    remotePath: "model.bin", localPath: "model.bin", revision: "rev-1",
                    size: Int64(data.count), hashKind: .sha256,
                    hashValue: sha256(data), gitObjectID: "")
            ])
    }

    static func indexSet() -> ModelAssetSet {
        let anchor = "kokoro-82m-coreml/ANE-v3/\(ModelCatalog.kokoroV3Revision)/en"
        let manifest = Data("{\"manifest\":true}".utf8)
        let base = Data("{\"manifest\":true}".utf8)
        let vocoder = Data("vocoder".utf8)
        func file(_ remote: String, _ local: String, _ data: Data, _ rev: String, _ oid: String) -> ModelFile {
            ModelFile(
                remotePath: remote, localPath: local, revision: rev,
                size: Int64(data.count), hashKind: .sha256,
                hashValue: sha256(data), gitObjectID: oid)
        }
        return ModelAssetSet(
            capability: .reading, repository: "Test/driver",
            files: [
                file("ANE-v3/manifest.json", anchor + "/manifest.json", manifest, ModelCatalog.kokoroV3Revision, "manifest"),
                file("ANE/KokoroAlbert.mlpackage/Manifest.json", anchor + "/base/KokoroAlbert.mlpackage/Manifest.json", base, ModelCatalog.kokoroBaseRevision, "base"),
                file("ANE/KokoroVocoder_v2.mlmodelc/model.mil", anchor + "/base/KokoroVocoder_v2.mlmodelc/model.mil", vocoder, ModelCatalog.kokoroVocoderRevision, "voc"),
            ])
    }

    static func voiceSet() -> ModelAssetSet {
        let anchor = "kokoro-82m-coreml/ANE-v3/\(ModelCatalog.kokoroV3Revision)/en"
        return ModelAssetSet(
            capability: .reading, repository: "Test/driver",
            files: [
                ModelFile(
                    remotePath: "voices/af_bella.json",
                    localPath: anchor + "/voices/af_bella.json",
                    revision: ModelCatalog.kokoroBaseRevision,
                    size: 2_678_538,
                    hashKind: .gitBlobOid,
                    hashValue: "9988dab5bfcebb4335d2f41f3e3da8ce82012807",
                    gitObjectID: "9988dab5bfcebb4335d2f41f3e3da8ce82012807")
            ])
    }

    static func fakeCompiler(_ package: URL) async throws -> URL {
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("driver-compiled-\(UUID().uuidString).mlmodelc", isDirectory: true)
        try write(Data("core".utf8), to: output.appendingPathComponent("coremldata.bin"))
        try write(Data("mil".utf8), to: output.appendingPathComponent("model.mil"))
        try write(Data("weight".utf8), to: output.appendingPathComponent("weights/weight.bin"))
        return output
    }

    static func setupSource(mode: String, source: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        switch mode {
        case "file":
            try write(Data("model bytes".utf8), to: source.appendingPathComponent("model.bin"))
        case "compile":
            for file in sourceSet().files {
                let name = file.localPath
                let data: Data
                if name.hasSuffix("Manifest.json") {
                    data = Data("{\"manifest\":true}".utf8)
                } else if name.hasSuffix("model.mlmodel") {
                    data = Data(repeating: 0x11, count: 128)
                } else {
                    data = Data(repeating: 0x22, count: 256)
                }
                try write(data, to: source.appendingPathComponent(name))
            }
        case "derived":
            let anchor = "kokoro-82m-coreml/ANE-v3/\(ModelCatalog.kokoroV3Revision)/en"
            try write(Data("{\"manifest\":true}".utf8), to: source.appendingPathComponent(anchor + "/manifest.json"))
            try write(Data("{\"manifest\":true}".utf8), to: source.appendingPathComponent(anchor + "/base/KokoroAlbert.mlpackage/Manifest.json"))
            try write(Data("vocoder".utf8), to: source.appendingPathComponent(anchor + "/base/KokoroVocoder_v2.mlmodelc/model.mil"))
        case "voice":
            let work = URL(fileURLWithPath: "work/bakeoff/home/.cache/fluidaudio/Models/kokoro-82m-coreml/ANE-v3/\(ModelCatalog.kokoroV3Revision)/en/voices/af_bella.bin")
            let data = try Data(contentsOf: work)
            try write(data, to: source.appendingPathComponent("voices/af_bella.bin"))
        default:
            throw DriverError()
        }
    }

    static func makeLibrary(
        mode: String,
        root: URL,
        source: URL,
        point: String?,
        target: String = ""
    ) -> ModelLibrary {
        let set: ModelAssetSet
        switch mode {
        case "file": set = basicSet()
        case "compile": set = sourceSet()
        case "derived": set = indexSet()
        case "voice": set = voiceSet()
        default: set = basicSet()
        }
        var environment = ModelLibraryEnvironment(
            osBuild: { "DriverBuild" },
            macOSMajorVersion: { 27 },
            compileModel: { package in try await fakeCompiler(package) })
        if let point {
            environment = ModelLibraryEnvironment(
                osBuild: { "DriverBuild" },
                macOSMajorVersion: { 27 },
                compileModel: { package in try await fakeCompiler(package) },
                crashPoint: { name in
                    if name.hasPrefix("\(point):"), target.isEmpty || name.contains(target) {
                        kill(getpid(), SIGKILL)
                    }
                })
        }
        let configuration = ModelLibraryConfiguration(
            modelRoot: root,
            searchLocations: [source],
            baseURL: URL(string: "http://127.0.0.1:9")!,
            fluidAudioCaches: [],
            huggingFaceCaches: [])
        return ModelLibrary(
            configuration: configuration,
            catalogs: [.reading: set],
            environment: environment,
            hashCache: ModelHashCache())
    }

    static func isDirectory(_ url: URL) -> Bool {
        var value: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &value) && value.boolValue
    }

    static func main() async throws {
        let args = CommandLine.arguments
        guard args.count >= 4 else {
            print("usage: crash-driver prepare|verify mode root source [point]")
            exit(2)
        }
        let action = args[1]
        let mode = args[2]
        let root = URL(fileURLWithPath: args[3], isDirectory: true)
        let source = URL(fileURLWithPath: args[4], isDirectory: true)
        if action == "prepare" {
            let point = args.count > 5 ? args[5] : nil
            let target = args.count > 6 ? args[6] : ""
            try setupSource(mode: mode, source: source)
            let library = makeLibrary(
                mode: mode, root: root, source: source, point: point, target: target)
            _ = try await library.prepare(.reading) { _, _ in }
            print("NO_CRASH mode=\(mode) point=\(point ?? "none")")
        } else if action == "verify" {
            let library = makeLibrary(mode: mode, root: root, source: source, point: nil)
            let state = try await library.prepare(.reading) { _, _ in }
            guard state == .ready else { throw DriverError() }
            let directory = library.assetDirectory(for: .reading)
            let receipt = try String(
                contentsOf: directory.appendingPathComponent(".receipt.json"), encoding: .utf8)
            guard !receipt.contains("\"pending\"") else { throw DriverError() }
            switch mode {
            case "file":
                guard FileManager.default.fileExists(atPath: directory.appendingPathComponent("model.bin").path) else { throw DriverError() }
            case "compile":
                guard FileManager.default.fileExists(atPath: directory.appendingPathComponent("models/Test.mlmodelc/coremldata.bin").path) else { throw DriverError() }
            case "derived":
                let anchor = "kokoro-82m-coreml/ANE-v3/\(ModelCatalog.kokoroV3Revision)/en"
                guard FileManager.default.fileExists(atPath: directory.appendingPathComponent(anchor + "/base-index-v3.json").path) else { throw DriverError() }
            case "voice":
                let anchor = "kokoro-82m-coreml/ANE-v3/\(ModelCatalog.kokoroV3Revision)/en"
                guard FileManager.default.fileExists(atPath: directory.appendingPathComponent(anchor + "/voices/af_bella.bin").path) else { throw DriverError() }
            default:
                throw DriverError()
            }
            let staging = directory.appendingPathComponent(".staging", isDirectory: true)
            if FileManager.default.fileExists(atPath: staging.path) {
                let enumerator = FileManager.default.enumerator(
                    at: staging, includingPropertiesForKeys: [.isRegularFileKey])
                while let item = enumerator?.nextObject() as? URL {
                    if FileManager.default.fileExists(atPath: item.path) && !isDirectory(item) {
                        throw DriverError()
                    }
                }
            }
            try await library.remove(.reading)
            guard !FileManager.default.fileExists(atPath: staging.path) else { throw DriverError() }
            let left = try FileManager.default.contentsOfDirectory(atPath: directory.path)
                .filter { FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) && !isDirectory(directory.appendingPathComponent($0)) }
            guard left == [".lock"] else { throw DriverError() }
            print("PASS mode=\(mode)")
        } else {
            exit(2)
        }
    }
}

