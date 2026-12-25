import Foundation

enum ModelVoiceConverter {
    static let rows = 510
    static let columns = 256

    static func convert(json: Data) throws -> Data {
        let decoded: [String: [Float]]
        do {
            decoded = try JSONDecoder().decode([String: [Float]].self, from: json)
        } catch {
            throw ModelLibraryError.voiceConversionFailed(
                path: "voice", detail: "invalid JSON rows: \(error.localizedDescription)")
        }
        var output = Data(capacity: rows * columns * MemoryLayout<Float>.size)
        for index in 1...rows {
            guard let row = decoded[String(index)], row.count == columns,
                row.allSatisfy(\.isFinite)
            else {
                throw ModelLibraryError.voiceConversionFailed(
                    path: "voice", detail: "invalid voice row \(index)")
            }
            for value in row {
                var bits = value.bitPattern.littleEndian
                withUnsafeBytes(of: &bits) { output.append(contentsOf: $0) }
            }
        }
        return output
    }

    static func rows(fromBinary data: Data) throws -> [String: [Float]] {
        guard data.count == rows * columns * MemoryLayout<Float>.size else {
            throw ModelLibraryError.voiceConversionFailed(
                path: "voice", detail: "invalid voice binary size")
        }
        var result: [String: [Float]] = [:]
        let bytes = [UInt8](data)
        for rowIndex in 0..<rows {
            var values: [Float] = []
            values.reserveCapacity(columns)
            let rowStart = rowIndex * columns * 4
            for column in 0..<columns {
                let offset = rowStart + column * 4
                let bits = UInt32(bytes[offset])
                    | (UInt32(bytes[offset + 1]) << 8)
                    | (UInt32(bytes[offset + 2]) << 16)
                    | (UInt32(bytes[offset + 3]) << 24)
                values.append(Float(bitPattern: bits))
            }
            result[String(rowIndex + 1)] = values
        }
        return result
    }
}
