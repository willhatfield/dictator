import Darwin
import Foundation

/// macOS can attribute a command-line launch to the terminal instead of
/// the signed menu bar app. Read only the running instance's own flags.
/// No text, dates, app names, device identifiers or audio are published.
struct RuntimeStatus: Codable, Equatable {
    let pid: pid_t
    let microphone: Bool
    let accessibility: Bool
    let shortcuts: Bool
    let model: Bool
    let detector: Bool
    let busy: Bool
    let paused: Bool

    private static let length = 192

    /// Use the app's existing locked, owner-only regular file. One small
    /// positional write replaces the snapshot. There is no activity log.
    private static func safe(_ fd: Int32) -> Bool {
        var info = stat()
        return fd >= 0 && fstat(fd, &info) == 0 &&
            info.st_uid == geteuid() && info.st_nlink == 1 &&
            info.st_mode & S_IFMT == S_IFREG && info.st_mode & 0o077 == 0 &&
            (info.st_size == 0 || info.st_size == length)
    }

    func publish(to fd: Int32) -> Bool {
        guard Self.safe(fd), var bytes = try? JSONEncoder().encode(self),
              bytes.count <= Self.length else { return false }
        bytes.append(contentsOf: repeatElement(UInt8(32), count: Self.length - bytes.count))
        return bytes.withUnsafeBytes { pwrite(fd, $0.baseAddress!, $0.count, 0) == $0.count }
    }

    static func clear(_ fd: Int32) {
        if safe(fd) { _ = ftruncate(fd, 0) }
    }

    /// The caller independently matches the live process by bundle URL.
    /// Stale bytes after a crash never establish authorization.
    static func read(_ url: URL, running pid: pid_t) -> Self? {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        guard safe(fd) else { return nil }
        var data = Data(count: length)
        let n = data.withUnsafeMutableBytes { pread(fd, $0.baseAddress!, $0.count, 0) }
        guard n == length, let result = try? JSONDecoder().decode(Self.self, from: data),
              result.pid == pid else { return nil }
        return result
    }
}
