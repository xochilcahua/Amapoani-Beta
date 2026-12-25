import Darwin
import Foundation
import Testing
@testable import AmapoaniSpeech

private func currentPhysicalFootprintMB() -> Double {
    var usage = rusage_info_v4()
    let result = withUnsafeMutablePointer(to: &usage) { pointer -> Int32 in
        pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rusagePtr in
            proc_pid_rusage(getpid(), RUSAGE_INFO_V4, rusagePtr)
        }
    }
    guard result == 0 else { return 0 }
    return Double(usage.ri_phys_footprint) / (1024.0 * 1024.0)
}

@Test func hashing500MBKeepsPhysicalFootprintBelow60MBDelta() async throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("model-hash-footprint-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }

    let fileURL = dir.appendingPathComponent("payload.bin")
    let blockSize = 1_048_576
    let blockCount = 100
    let block = Data(repeating: 0x5A, count: blockSize)
    fm.createFile(atPath: fileURL.path, contents: nil)
    let writer = try FileHandle(forWritingTo: fileURL)
    for _ in 0..<blockCount {
        try autoreleasepool {
            try writer.write(contentsOf: block)
        }
    }
    try writer.close()

    let cache = ModelHashCache()
    _ = try await cache.freshHash(of: fileURL)
    let baselineMB = currentPhysicalFootprintMB()

    for _ in 0..<5 {
        _ = try await cache.freshHash(of: fileURL)
    }

    let afterMB = currentPhysicalFootprintMB()
    let deltaMB = afterMB - baselineMB
    #expect(deltaMB < 60.0)
}
