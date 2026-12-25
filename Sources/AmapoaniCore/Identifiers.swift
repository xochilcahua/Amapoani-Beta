import Foundation

public struct SpeechTaskID: RawRepresentable, Hashable, Sendable, Codable, CustomStringConvertible {
    public typealias RawValue = UInt64

    public let rawValue: UInt64

    public init(rawValue: UInt64) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: UInt64) {
        self.rawValue = rawValue
    }

    public var description: String {
        String(rawValue)
    }
}

public struct InvocationID: RawRepresentable, Hashable, Sendable, Codable, CustomStringConvertible {
    public typealias RawValue = UInt64

    public let rawValue: UInt64

    public init(rawValue: UInt64) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: UInt64) {
        self.rawValue = rawValue
    }

    public var description: String {
        String(rawValue)
    }
}
