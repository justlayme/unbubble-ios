import XCTest
@testable import Unbubble

/// The place is written after every stretch, the plan of a look for photos only when it
/// changes (App Store diagnostics for 1.3: excessive disk writes in `windowFinished`).
final class ProgressStoreTests: XCTestCase {
    private var folder = URL.temporaryDirectory

    override func setUpWithError() throws {
        folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func longPass() -> ExportProgress {
        var progress = ExportProgress()
        progress.chat = "Sam Rivera"
        progress.files = FilePass(windows: (0..<6_700).map { .init(from: 1.7e12 - Double($0) * 1e7, to: 1.7e12 - Double($0) * 1e7 + 4_000) })
        return progress
    }

    private func size(_ url: URL) throws -> Int { try Data(contentsOf: url).count }

    func testALongPlanIsWrittenOnceAndThePlaceStaysSmall() throws {
        var store = ProgressStore(folder: folder)
        var progress = longPass()
        store.save(progress)
        XCTAssertGreaterThan(try size(store.planURL), 100_000)
        // Gone from under it: a save that wrote the plan again would put it back.
        try FileManager.default.removeItem(at: store.planURL)
        var bytes = 0
        for _ in 0..<200 {
            progress.files?.index += 1
            store.save(progress)
            bytes += try size(store.progressURL)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.planURL.path))
        XCTAssertLessThan(bytes / 200, 4_000)
    }

    func testTheAppComesBackToTheSamePlace() throws {
        var store = ProgressStore(folder: folder)
        var progress = longPass()
        progress.files?.index = 41
        store.save(progress)
        var next = ProgressStore(folder: folder)
        let back = try XCTUnwrap(next.load())
        XCTAssertEqual(back.files?.index, 41)
        XCTAssertEqual(back.files?.windows, progress.files?.windows)
        XCTAssertEqual(back.files?.isDone, false)
    }

    func testAStretchTakenApartIsKept() throws {
        var store = ProgressStore(folder: folder)
        var progress = longPass()
        store.save(progress)
        progress.files?.windows.replaceSubrange(3...3, with: [.init(from: 1, to: 2), .init(from: 3, to: 4)])
        store.save(progress)
        var next = ProgressStore(folder: folder)
        XCTAssertEqual(next.load()?.files?.windows, progress.files?.windows)
    }

    func testAPlanKeptWithThePlaceByAnEarlierVersion() throws {
        let old = #"{"chat":"Trisha","files":{"windows":[{"from":1,"to":2},{"from":3,"to":4}],"index":1,"tries":0,"skipped":0,"saved":0,"bytes":0,"runBytes":0,"runWindows":0,"stoppedEarly":true}}"#
        var store = ProgressStore(folder: folder)
        try Data(old.utf8).write(to: store.progressURL)
        let progress = try XCTUnwrap(store.load())
        XCTAssertEqual(progress.files?.windows.count, 2)
        store.save(progress)
        var next = ProgressStore(folder: folder)
        XCTAssertEqual(next.load()?.files?.windows, progress.files?.windows)
        XCTAssertEqual(next.load()?.files?.stoppedEarly, true)
    }

    func testAnotherLooksPlanIsNotTakenForThisOne() throws {
        var store = ProgressStore(folder: folder)
        store.save(longPass())
        let place = try Data(contentsOf: store.progressURL)
        store.save(longPass())
        try place.write(to: store.progressURL)
        var next = ProgressStore(folder: folder)
        let back = try XCTUnwrap(next.load())
        XCTAssertEqual(back.chat, "Sam Rivera")
        XCTAssertNil(back.files)
    }

    func testClearLeavesNothing() throws {
        var store = ProgressStore(folder: folder)
        store.save(longPass())
        store.clear()
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }
}
