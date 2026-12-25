import Darwin
import Foundation

enum ModelFileLock {
    static func acquire(at url: URL) async throws -> Int32 {
        let task = Task.detached(priority: .utility) { () throws -> Int32 in
            let fd = open(url.path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o644)
            if fd < 0 {
                let code = errno
                if code == ELOOP {
                    throw ModelLibraryError.symbolicLink(path: url.lastPathComponent)
                }
                throw ModelLibraryError.ioFailed(String(cString: strerror(code)))
            }
            do {
                while true {
                    try Task.checkCancellation()
                    if flock(fd, LOCK_EX | LOCK_NB) == 0 {
                        return fd
                    }
                    let code = errno
                    if code == EWOULDBLOCK {
                        try await Task.sleep(nanoseconds: 20_000_000)
                        continue
                    }
                    if code == EINTR { continue }
                    throw ModelLibraryError.ioFailed(String(cString: strerror(code)))
                }
            } catch {
                close(fd)
                throw error
            }
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    static func release(_ fd: Int32) {
        guard fd >= 0 else { return }
        flock(fd, LOCK_UN)
        close(fd)
    }
}
