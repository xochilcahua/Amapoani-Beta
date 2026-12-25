import Foundation
import Synchronization

public struct KeyMapping: Equatable, Sendable {
    public let source: UInt64
    public let destination: UInt64

    public init(source: UInt64, destination: UInt64) {
        self.source = source
        self.destination = destination
    }
}

public final class MicrophoneKey: @unchecked Sendable {
    public enum Status: Equatable, Sendable {
        case off
        case checking
        case active
        case conflict(String)
        case problem(String)
    }

    public enum Mapping: Equatable, Sendable {
        case unavailable
        case empty
        case ownPair
        case other
    }

    public static let microphoneKeySource: UInt64 = 0xC000000CF
    public static let microphoneKeyDestination: UInt64 = 0x700000068
    public static let ownershipDefaultsKey = "ownsMicrophoneKeyMapping"
    public static let matchingProperties = #"{"Product":"Apple Internal Keyboard / Trackpad","PrimaryUsagePage":1,"PrimaryUsage":6}"#
    public static let earlierMatchingProperties = #"{"VendorID":1452,"PrimaryUsagePage":1,"PrimaryUsage":6}"#
    private static let blockedMessage = "macOS didn't apply the keyboard change. See Setup Help or use the global shortcut."
    private static let missingMessage = "No supported built-in microphone key was found. Use the global shortcut."
    private static let conflictMessage = "Another tool already remaps the microphone key. Remove that remap or use the global shortcut."

    private struct QuitState: Sendable {
        var isQuitting = false
        var releaseStarted = false
        var inFlightEnable = false
        var deadline: DispatchTime?
    }

    public let hid: any HIDUtility
    public let defaults: UserDefaults
    private let currentStatus = Mutex(Status.off)
    private let quitState = Mutex(QuitState())
    private let earlierMappingChecked = Mutex(false)
    private let claimedThisRun = Mutex(false)
    private let releaseGroup = DispatchGroup()
    private let queue = DispatchQueue(label: "local.ahampo.microphone-key", qos: .userInitiated)

    public init(hid: any HIDUtility, defaults: UserDefaults = .standard) {
        self.hid = hid
        self.defaults = defaults
    }

    public var status: Status {
        currentStatus.withLock { $0 }
    }

    private var ownMapping: KeyMapping {
        KeyMapping(
            source: Self.microphoneKeySource,
            destination: Self.microphoneKeyDestination
        )
    }

    public static func parse(_ output: String) -> Mapping {
        guard let parsed = mappings(from: output) else { return .unavailable }
        if parsed.isEmpty { return .empty }
        if parsed.count == 1,
           parsed[0] == KeyMapping(
               source: microphoneKeySource,
               destination: microphoneKeyDestination
           ) {
            return .ownPair
        }
        return .other
    }

    public static func mappings(from output: String) -> [KeyMapping]? {
        let lines = output.split(whereSeparator: \.isNewline).map(String.init)
        var rowIndices: [Int] = []
        for (index, line) in lines.enumerated() {
            let columns = line.split(whereSeparator: \.isWhitespace)
            if columns.count >= 2,
               columns[1] == "UserKeyMapping",
               UInt64(columns[0], radix: 16) != nil {
                rowIndices.append(index)
            }
        }
        guard rowIndices.count == 1, let rowIndex = rowIndices.first else { return nil }
        let row = lines[rowIndex]
        guard let range = row.range(of: "UserKeyMapping") else { return nil }
        var raw = String(row[range.upperBound...])
        if rowIndex + 1 < lines.count {
            raw += "\n" + lines[(rowIndex + 1)...].joined(separator: "\n")
        }
        let compact = raw.filter { !$0.isWhitespace }
        if compact == "(null)" || compact == "()" { return [] }
        guard compact.hasPrefix("("), compact.hasSuffix(")") else { return nil }
        let inside = compact.dropFirst().dropLast()
        if inside.isEmpty { return [] }
        var remaining = inside[...]
        var result: [KeyMapping] = []
        while !remaining.isEmpty {
            guard remaining.first == "{" else { return nil }
            guard let close = remaining.firstIndex(of: "}") else { return nil }
            let block = remaining[remaining.index(after: remaining.startIndex)..<close]
            guard let mapping = parseBlock(String(block)) else { return nil }
            result.append(mapping)
            remaining = remaining[remaining.index(after: close)...]
            if remaining.isEmpty { break }
            guard remaining.first == "," else { return nil }
            remaining = remaining.dropFirst()
            if remaining.isEmpty { return nil }
        }
        return result
    }

    private static func parseBlock(_ block: String) -> KeyMapping? {
        var source: UInt64?
        var destination: UInt64?
        for segment in block.split(separator: ";") {
            let parts = segment.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            let value: UInt64?
            let raw = parts[1]
            if raw.hasPrefix("0x") || raw.hasPrefix("0X") {
                value = UInt64(raw.dropFirst(2), radix: 16)
            } else {
                value = UInt64(raw, radix: 10)
            }
            guard let value else { return nil }
            switch parts[0] {
            case "HIDKeyboardModifierMappingSrc":
                guard source == nil else { return nil }
                source = value
            case "HIDKeyboardModifierMappingDst":
                guard destination == nil else { return nil }
                destination = value
            default:
                return nil
            }
        }
        guard let source, let destination else { return nil }
        return KeyMapping(source: source, destination: destination)
    }

    public static func mergedMappings(_ existing: [KeyMapping], addingOwnPair: Bool) -> [KeyMapping]? {
        let own = KeyMapping(
            source: microphoneKeySource,
            destination: microphoneKeyDestination
        )
        if addingOwnPair {
            if existing.contains(own) { return existing }
            return existing + [own]
        }
        return existing.filter { $0 != own }
    }

    public static func json(for mappings: [KeyMapping]) -> String {
        let entries = mappings.map { mapping in
            #"{"HIDKeyboardModifierMappingSrc":\#(mapping.source),"HIDKeyboardModifierMappingDst":\#(mapping.destination)}"#
        }
        return #"{"UserKeyMapping":[\#(entries.joined(separator: ","))]}"#
    }

    public func configure(_ enabled: Bool) async -> Status {
        let alreadyQuitting = quitState.withLock { $0.isQuitting }
        if alreadyQuitting {
            currentStatus.withLock { $0 = .off }
            return .off
        }
        currentStatus.withLock { $0 = .checking }
        return await withCheckedContinuation { continuation in
            queue.async { [self] in
                if quitState.withLock({ $0.isQuitting }) {
                    currentStatus.withLock { $0 = .off }
                    continuation.resume(returning: .off)
                    return
                }
                let result = enabled ? enable() : disable()
                let finalResult = quitState.withLock({ $0.isQuitting }) ? .off : result
                currentStatus.withLock { $0 = finalResult }
                continuation.resume(returning: finalResult)
            }
        }
    }

    public func releaseOnQuit() {
        let decision = quitState.withLock { state -> (start: Bool, deadline: DispatchTime)? in
            state.isQuitting = true
            if state.releaseStarted {
                guard let deadline = state.deadline else { return nil }
                return (false, deadline)
            }
            state.releaseStarted = true
            let shouldWait = state.inFlightEnable || defaults.bool(forKey: Self.ownershipDefaultsKey)
            guard shouldWait else { return nil }
            let deadline = DispatchTime.now() + DesktopTimeouts.quitRelease
            state.deadline = deadline
            releaseGroup.enter()
            return (true, deadline)
        }
        guard let decision else { return }
        if decision.start {
            queue.async { [self] in
                if defaults.bool(forKey: Self.ownershipDefaultsKey) {
                    _ = disable()
                }
                releaseGroup.leave()
            }
        }
        _ = releaseGroup.wait(timeout: decision.deadline)
    }

    private func readMappings(matching: String = matchingProperties) throws -> [KeyMapping] {
        let output = try hid.run([
            "property",
            "--matching",
            matching,
            "--get",
            "UserKeyMapping"
        ])
        guard let parsed = Self.mappings(from: output) else {
            throw HIDUtilityError.unavailable
        }
        return parsed
    }

    private func setMappings(
        _ mappings: [KeyMapping],
        matching: String = matchingProperties
    ) throws {
        _ = try hid.run([
            "property",
            "--matching",
            matching,
            "--set",
            Self.json(for: mappings)
        ])
    }

    private func writeAndReadBack(_ mappings: [KeyMapping]) throws -> [KeyMapping] {
        try setMappings(mappings)
        return try readMappings()
    }

    private func sameMappings(_ left: [KeyMapping], _ right: [KeyMapping]) -> Bool {
        guard left.count == right.count else { return false }
        return left.allSatisfy { right.contains($0) } && right.allSatisfy { left.contains($0) }
    }

    private func removeEarlierMapping() -> Bool {
        guard defaults.bool(forKey: Self.ownershipDefaultsKey),
              !earlierMappingChecked.withLock({ $0 }) else { return true }
        let matching = Self.earlierMatchingProperties
        if let existing = try? readMappings(matching: matching), existing.contains(ownMapping) {
            let remaining = existing.filter { $0 != ownMapping }
            guard (try? setMappings(remaining, matching: matching)) != nil,
                  let readBack = try? readMappings(matching: matching),
                  !readBack.contains(ownMapping) else { return false }
            if !claimedThisRun.withLock({ $0 }),
               let current = try? readMappings(),
               !current.contains(ownMapping) {
                defaults.removeObject(forKey: Self.ownershipDefaultsKey)
            }
        }
        earlierMappingChecked.withLock { $0 = true }
        return true
    }

    private func enable() -> Status {
        let canStart = quitState.withLock { state -> Bool in
            guard !state.isQuitting else { return false }
            state.inFlightEnable = true
            return true
        }
        guard canStart else { return .off }
        defer { quitState.withLock { $0.inFlightEnable = false } }

        _ = removeEarlierMapping()
        let existing: [KeyMapping]
        do {
            existing = try readMappings()
        } catch {
            return quitState.withLock({ $0.isQuitting }) ? .off : .problem(Self.missingMessage)
        }
        if quitState.withLock({ $0.isQuitting }) {
            return .off
        }
        if existing.contains(ownMapping) {
            return .active
        }
        if existing.contains(where: { $0.source == Self.microphoneKeySource }) {
            return .conflict(Self.conflictMessage)
        }
        guard let merged = Self.mergedMappings(existing, addingOwnPair: true) else {
            return .problem(Self.blockedMessage)
        }
        if quitState.withLock({ $0.isQuitting }) {
            return .off
        }
        if !defaults.bool(forKey: Self.ownershipDefaultsKey) {
            earlierMappingChecked.withLock { $0 = true }
        }
        claimedThisRun.withLock { $0 = true }
        defaults.set(true, forKey: Self.ownershipDefaultsKey)
        if quitState.withLock({ $0.isQuitting }) {
            defaults.removeObject(forKey: Self.ownershipDefaultsKey)
            return .off
        }
        do {
            try setMappings(merged)
        } catch {
            defaults.removeObject(forKey: Self.ownershipDefaultsKey)
            return quitState.withLock({ $0.isQuitting }) ? .off : .problem(Self.blockedMessage)
        }
        if quitState.withLock({ $0.isQuitting }) {
            _ = disable()
            return .off
        }
        do {
            let readBack = try readMappings()
            if quitState.withLock({ $0.isQuitting }) {
                _ = disable()
                return .off
            }
            guard readBack.contains(ownMapping), sameMappings(readBack, merged) else {
                return .problem(Self.blockedMessage)
            }
            return .active
        } catch {
            if quitState.withLock({ $0.isQuitting }) {
                _ = disable()
                return .off
            }
            return .problem(Self.blockedMessage)
        }
    }

    private func disable() -> Status {
        guard defaults.bool(forKey: Self.ownershipDefaultsKey) else { return .off }
        guard removeEarlierMapping() else { return .problem(Self.blockedMessage) }
        guard defaults.bool(forKey: Self.ownershipDefaultsKey) else { return .off }
        let existing: [KeyMapping]
        do {
            existing = try readMappings()
        } catch {
            return .problem(Self.blockedMessage)
        }
        if existing.contains(ownMapping) {
            guard let merged = Self.mergedMappings(existing, addingOwnPair: false) else {
                return .problem(Self.blockedMessage)
            }
            do {
                let readBack = try writeAndReadBack(merged)
                guard !readBack.contains(ownMapping), sameMappings(readBack, merged) else {
                    return .problem(Self.blockedMessage)
                }
            } catch {
                return .problem(Self.blockedMessage)
            }
        }
        defaults.removeObject(forKey: Self.ownershipDefaultsKey)
        return .off
    }
}

public enum HIDUtilityError: Error, Equatable, Sendable {
    case unavailable
}
