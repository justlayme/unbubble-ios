import XCTest
@testable import Unbubble

/// The loopback receiver only takes a file from the current export's Shortcut.
final class ReceiverSecurityTests: XCTestCase {
    func testNoTokenNoFile() {
        let receiver = LocalReceiver()
        XCTAssertFalse(receiver.accepts(nil))
        XCTAssertFalse(receiver.accepts(""), "an empty token never matches, even with no export running")
    }

    func testOnlyTheCurrentToken() {
        let receiver = LocalReceiver()
        receiver.allow(token: "abc")
        XCTAssertTrue(receiver.accepts("abc"))
        XCTAssertFalse(receiver.accepts("abd"))
        receiver.allow(token: "")
        XCTAssertFalse(receiver.accepts("abc"), "a finished or cleared export takes nothing")
    }

    func testOldExportsAreSwept() throws {
        let stale = URL.temporaryDirectory.appending(path: "Unbubble - Test - 2026.csv")
        try Data("x".utf8).write(to: stale)
        ExportEngine.sweepOldExports()
        XCTAssertFalse(FileManager.default.fileExists(atPath: stale.path))
    }
}
