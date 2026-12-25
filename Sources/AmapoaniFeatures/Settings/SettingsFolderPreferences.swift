import AmapoaniCore
import Foundation

public enum SettingsFolderPreferences {
    public static func canonicalPath(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
    }

    public static func canonicalPath(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    public static func isPath(_ candidate: String, inside folder: URL) -> Bool {
        let base = canonicalPath(folder)
        let rawPath = extractedPath(from: candidate)
        guard rawPath.hasPrefix("/") else { return false }
        let normalized = canonicalPath(rawPath)
        if base == "/" {
            return normalized.hasPrefix("/")
        }
        return normalized == base || normalized.hasPrefix(base + "/")
    }

    @discardableResult
    public static func clearDetachedModels(inside folder: URL, in defaults: UserDefaults) -> [String] {
        var prefs = Preferences(defaults: defaults)
        let existing = prefs.detachedModels
        guard !existing.isEmpty else { return [] }
        let retained = existing.filter { !isPath($0, inside: folder) }
        if retained.count != existing.count {
            prefs.detachedModels = retained
        }
        return retained
    }

    public static func setSharedFolder(_ folder: URL, in defaults: UserDefaults) {
        let path = folder.standardizedFileURL.path
        var prefs = Preferences(defaults: defaults)
        prefs.modelFolder = path
        clearDetachedModels(inside: folder, in: defaults)
    }

    @discardableResult
    public static func addSearchLocation(_ folder: URL, in defaults: UserDefaults) -> [String] {
        let path = folder.standardizedFileURL.path
        let canonical = canonicalPath(folder)
        var prefs = Preferences(defaults: defaults)
        var locations = prefs.modelSearchLocations
        if !locations.contains(where: { canonicalPath($0) == canonical }) {
            locations.append(path)
            prefs.modelSearchLocations = locations
        }
        clearDetachedModels(inside: folder, in: defaults)
        return locations
    }

    @discardableResult
    public static func removeSearchLocation(_ path: String, in defaults: UserDefaults) -> [String] {
        let target = canonicalPath(path)
        var prefs = Preferences(defaults: defaults)
        let updated = prefs.modelSearchLocations.filter { canonicalPath($0) != target }
        prefs.modelSearchLocations = updated
        return updated
    }

    private static func extractedPath(from entry: String) -> String {
        if let separator = entry.firstIndex(of: ":") {
            let prefix = entry[..<separator]
            if prefix == "reading" || prefix == "dictation" || prefix == "multilingualDictation" {
                return String(entry[entry.index(after: separator)...])
            }
        }
        return entry
    }
}
