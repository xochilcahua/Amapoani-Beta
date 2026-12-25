import Darwin
import Foundation
import Testing
@testable import AmapoaniSpeech

private func physicalFootprintBytes() -> UInt64 {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(
        MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), rebound, &count)
        }
    }
    guard result == KERN_SUCCESS else { return 0 }
    return info.phys_footprint
}

private func makeSparseFile(at url: URL, bytes: UInt64) throws {
    FileManager.default.createFile(atPath: url.path, contents: nil)
    let handle = try FileHandle(forWritingTo: url)
    defer { try? handle.close() }
    try handle.truncate(atOffset: bytes)
}

private func lowestFootprint(milliseconds: UInt64 = 400) async -> UInt64 {
    var lowest = physicalFootprintBytes()
    let deadline = ContinuousClock.now + .milliseconds(milliseconds)
    while ContinuousClock.now < deadline {
        try? await Task.sleep(nanoseconds: 20_000_000)
        lowest = min(lowest, physicalFootprintBytes())
    }
    return lowest
}

@Suite("Model check memory audit", .serialized)
struct MemoryFootprintAuditTests {
    @Test("Checking 500 MB of model files gives the memory back")
    func hashingFiveHundredMegabytesIsBounded() async throws {
        let directory = try makeTempDirectory("footprint-audit")
        defer { try? FileManager.default.removeItem(at: directory) }

        let size: UInt64 = 100 * 1_024 * 1_024
        var files: [URL] = []
        for index in 0..<5 {
            let url = directory.appendingPathComponent("weights-\(index).bin")
            try makeSparseFile(at: url, bytes: size)
            files.append(url)
        }

        let cache = ModelHashCache()
        let warmup = directory.appendingPathComponent("warmup.bin")
        try makeSparseFile(at: warmup, bytes: 1_024 * 1_024)
        _ = try await cache.hash(of: warmup)
        try FileManager.default.removeItem(at: warmup)

        let start = await lowestFootprint()
        for file in files.prefix(3) {
            _ = try await cache.hash(of: file)
        }
        for file in files.suffix(2) {
            _ = try await cache.freshGitBlobOid(of: file, size: Int64(size))
        }
        let growth = Int64(await lowestFootprint()) - Int64(start)

        #expect(growth < 60 * 1_024 * 1_024, "footprint grew by \(growth) bytes")
    }
}
