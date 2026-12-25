import Foundation

public enum CommandKeyForwarding {
    public static let waitLimitMilliseconds: UInt64 = 300
    public static let pollMilliseconds: UInt64 = 20

    @MainActor
    public static func waitForOtherApplication(
        elapsedMilliseconds: @escaping @MainActor () -> UInt64,
        isFrontmostSelf: @escaping @MainActor () -> Bool,
        sleep: @escaping @MainActor (UInt64) async -> Void
    ) async -> Bool {
        let start = elapsedMilliseconds()
        while isFrontmostSelf() {
            if elapsedMilliseconds() &- start >= waitLimitMilliseconds { return false }
            await sleep(pollMilliseconds)
        }
        return true
    }
}
