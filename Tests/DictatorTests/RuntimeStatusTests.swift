import Darwin
import XCTest
@testable import Dictator

final class RuntimeStatusTests: XCTestCase {
    func testLiveStatusIsBoundToPIDAndOwnerOnlyFileAndClearsOnQuit() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: dir) }
        let path = dir.appendingPathComponent(".instance")
        let pid = getpid()
        let fd = open(path.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_EXCL, 0o600)
        XCTAssertGreaterThanOrEqual(fd, 0)
        guard fd >= 0 else { return }
        defer { close(fd) }
        XCTAssertNil(RuntimeStatus.read(path, running: pid))
        for busy in [true, false] {
            let info = RuntimeStatus(pid: pid, microphone: true, accessibility: true,
                                     shortcuts: true, model: true, detector: false, busy: busy, paused: false)
            XCTAssertTrue(info.publish(to: fd))
            XCTAssertEqual(RuntimeStatus.read(path, running: pid), info)
            XCTAssertNil(RuntimeStatus.read(path, running: pid + 1))
        }
        let link = dir.appendingPathComponent("link")
        try fm.createSymbolicLink(at: link, withDestinationURL: path)
        XCTAssertNil(RuntimeStatus.read(link, running: pid))
        XCTAssertEqual(fchmod(fd, 0o644), 0)
        XCTAssertNil(RuntimeStatus.read(path, running: pid))
        XCTAssertEqual(fchmod(fd, 0o600), 0)
        RuntimeStatus.clear(fd)
        XCTAssertNil(RuntimeStatus.read(path, running: pid))
        XCTAssertEqual(try Data(contentsOf: path).count, 0)
    }
}
