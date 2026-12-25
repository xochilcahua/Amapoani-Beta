import Darwin
import Foundation

enum ModelPathSafety {
    static func ensureDirectoryNotSymlink(_ directory: URL) throws {
        let path = directory.path
        var info = stat()
        if lstat(path, &info) != 0 {
            if errno == ENOENT { return }
            throw ModelLibraryError.ioFailed(String(cString: strerror(errno)))
        }
        let type = info.st_mode & S_IFMT
        if type == S_IFLNK {
            throw ModelLibraryError.symbolicLink(path: directory.lastPathComponent)
        }
        if type != S_IFDIR {
            throw ModelLibraryError.fileConflict(path: directory.lastPathComponent)
        }
    }

    static func ensureNoSymlink(path: URL, root: URL) throws {
        let rootPath = root.standardizedFileURL.path
        let targetPath = path.standardizedFileURL.path
        guard targetPath == rootPath || targetPath.hasPrefix(rootPath + "/") else {
            throw ModelLibraryError.invalidReceiptPath(path.path)
        }
        let relative = targetPath == rootPath ? "" : String(targetPath.dropFirst(rootPath.count + 1))
        var rootInfo = stat()
        if lstat(rootPath, &rootInfo) == 0, (rootInfo.st_mode & S_IFMT) == S_IFLNK {
            throw ModelLibraryError.symbolicLink(path: root.lastPathComponent)
        }
        var current = root
        var traversed = root.lastPathComponent
        for component in relative.split(separator: "/") where !component.isEmpty {
            traversed += "/\(component)"
            current.appendPathComponent(String(component))
            var info = stat()
            if lstat(current.path, &info) != 0 {
                if errno == ENOENT { return }
                throw ModelLibraryError.ioFailed(String(cString: strerror(errno)))
            }
            if (info.st_mode & S_IFMT) == S_IFLNK {
                throw ModelLibraryError.symbolicLink(path: traversed)
            }
        }
    }
}
