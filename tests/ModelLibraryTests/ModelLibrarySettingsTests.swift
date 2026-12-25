import Foundation
import Testing
@testable import AmapoaniSpeech

@Suite("Model library settings support", .serialized)
struct ModelLibrarySettingsTests {
    @Test("Disk usage is reported per model and drops to zero after removal")
    func diskUsagePerModel() async throws {
        let root = try makeTempDirectory("settings-usage")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTempDirectory("settings-usage-source")
        defer { try? FileManager.default.removeItem(at: source) }
        let reading = makeAssetSet(
            capability: .reading, files: [("tiny/alpha.bin", Data("alpha".utf8), "rev")])
        let dictation = makeAssetSet(
            capability: .dictation, files: [("tiny/beta.bin", Data("beta".utf8), "rev")])
        try writeFile(Data("alpha".utf8), to: source.appendingPathComponent("tiny/alpha.bin"))
        try writeFile(Data("beta".utf8), to: source.appendingPathComponent("tiny/beta.bin"))
        let library = makeLibrary(
            root: root, catalogs: [.reading: reading, .dictation: dictation],
            searchLocations: [source])
        #expect(await library.diskUsage(for: .reading) == 0)
        #expect(try await library.prepare(.reading) { _, _ in } == .ready)
        let readingUsage = await library.diskUsage(for: .reading)
        #expect(readingUsage > 0)
        #expect(await library.diskUsage(for: .dictation) == 0)
        let directory = library.assetDirectory(for: .reading)
        let expected = try totalFileSize(in: directory)
        #expect(readingUsage == expected)
        #expect(try await library.prepare(.dictation) { _, _ in } == .ready)
        #expect(await library.diskUsage(for: .dictation) > 0)
        try await library.remove(.reading)
        #expect(await library.diskUsage(for: .reading) == 0)
        #expect(await library.diskUsage(for: .dictation) > 0)
    }

    @Test("Search locations can change while the library runs")
    func searchLocationsChangeAtRuntime() async throws {
        let root = try makeTempDirectory("settings-search")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTempDirectory("settings-search-source")
        defer { try? FileManager.default.removeItem(at: source) }
        let set = makeAssetSet(
            capability: .reading, files: [("tiny/alpha.bin", Data("alpha".utf8), "rev")])
        try writeFile(Data("alpha".utf8), to: source.appendingPathComponent("tiny/alpha.bin"))
        let server = try TestHTTPServer { _ in .status(500, "no network") }
        defer { server.stop() }
        let library = makeLibrary(root: root, catalogs: [.reading: set], baseURL: server.baseURL)
        #expect(await library.currentSearchLocations().isEmpty)
        do {
            _ = try await library.prepare(.reading) { _, _ in }
            Issue.record("prepare without a source or server should fail")
        } catch {
        }
        await library.updateSearchLocations([source, source])
        #expect(await library.currentSearchLocations() == [source])
        server.clearRequests()
        #expect(try await library.prepare(.reading) { _, _ in } == .ready)
        #expect(server.requests().isEmpty)
        await library.updateSearchLocations([])
        #expect(await library.currentSearchLocations().isEmpty)
    }
}
