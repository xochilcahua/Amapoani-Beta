import Foundation

public enum SpeechWorkerEnvironment {
    public static let allowedKeys: [String] = [
        "HOME",
        "LANG",
        "LC_ALL",
        "LC_CTYPE",
        "LOGNAME",
        "PATH",
        "SHELL",
        "TMPDIR",
        "TZ",
        "USER",
    ]

    public static func filtered(_ environment: [String: String]) -> [String: String] {
        var result: [String: String] = [:]
        for key in allowedKeys {
            if let value = environment[key] {
                result[key] = value
            }
        }
        return result
    }
}
