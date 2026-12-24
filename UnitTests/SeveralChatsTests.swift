import PDFKit
import XCTest
@testable import Unbubble

/// Several chats in one zip: each as it would be on its own, an index, and a list that checks out.
@MainActor
final class SeveralChatsTests: XCTestCase {
    private let made = MadeUpChats()
    private var ids: [String] = []

    override func setUp() async throws {
        ids = [
            try made.add("Alex Rivera", MadeUpChats.talk("Alex Rivera")),
            // Another person of the same name, on the same days.
            try made.add("Alex Rivera", MadeUpChats.talk("Alex Rivera", 60).map { var line = $0; line.text = "other " + line.text; return line }),
            try made.add("Sam", [.init(label: "Sam", text: "a photo \u{FFFC}", file: "beach.jpg"), .init(label: "Me", text: "nice")]) { $0.title = "Sam from work" },
        ]
    }

    override func tearDown() async throws { made.clear() }

    private func zip(_ engine: ExportEngine, _ order: SeveralChats.Order) async throws -> SeveralChats.Made {
        try await Exporter.$place.withValue(made.out) { try await engine.several(order) }
    }

    /// The file of a chat that isn't open is the one it gives when it is opened.
    func testEachFileIsTheOneTheChatGives() async throws {
        let engine = made.engine(), several = try await zip(engine, .init(chats: ids, kind: .csv)), inside = try made.unzipped(several.file.url)
        let files = inside.keys.filter { $0.hasSuffix(".csv") && $0 != SeveralChats.sheet }.sorted()
        XCTAssertEqual(files.count, 3)
        XCTAssertEqual(files.map { String($0.prefix(3)) }, ["01 ", "02 ", "03 "])
        for (id, file) in Swift.zip(ids, files) {
            XCTAssertTrue(engine.open(id))
            var options = ExportOptions()
            options.format = .csv
            let own = try await Exporter.$place.withValue(made.out.appending(path: "own")) {
                try FileManager.default.createDirectory(at: Exporter.place!, withIntermediateDirectories: true)
                return try await engine.file(options) { _ in }
            }
            XCTAssertEqual(try Data(contentsOf: own.url), inside[file], file)
        }
    }

    func testTheIndexTheListAndTheCheck() async throws {
        let several = try await zip(made.engine(), .init(chats: ids, kind: .both)), inside = try made.unzipped(several.file.url)
        XCTAssertEqual(inside.count, 6 + 4)
        let index = try XCTUnwrap(PDFDocument(data: try XCTUnwrap(inside["Index.pdf"]))?.string)
        for word in ["Index of 3 chats", "Alex Rivera", "Sam from work", "40", "60"] { XCTAssertTrue(index.contains(word), word) }
        let sheet = String(decoding: try XCTUnwrap(inside["Index.csv"]), as: UTF8.self)
        XCTAssertEqual(sheet.components(separatedBy: "\r\n").filter { !$0.isEmpty }.count, 4)
        XCTAssertEqual(several.file.several, .init(chats: 3, messages: 102, left: []))
        let report = try PackageCheck.run([several.file.url])
        XCTAssertEqual(report.result, .allMatch, "\(report.problems) \(report.warnings)")
        XCTAssertEqual(report.listSHA256, several.file.manifest)
        XCTAssertFalse(several.file.isPackage)
    }

    /// What can't be made is named with its reason, and the rest is made all the same.
    func testOneThatCannotBeMade() async throws {
        let open = try made.add("Kim", MadeUpChats.talk("Kim", 4), isFinished: false)
        let shut = try made.add("Zanzibar", MadeUpChats.talk("Zanzibar", 4))
        try Data("not json".utf8).write(to: made.chats.appending(path: "\(shut)/marks.json"))
        let several = try await zip(made.engine(), .init(chats: [ids[0], open, shut], kind: .text)), inside = try made.unzipped(several.file.url)
        XCTAssertEqual(several.file.several?.chats, 1)
        XCTAssertEqual(several.lines.map { $0.left == nil }, [true, false, false])
        let read = String(decoding: try XCTUnwrap(inside["Read me first.txt"]), as: UTF8.self)
        XCTAssertTrue(read.contains("Kim: It has not been read to the end yet."), read)
        // Its name may be the very thing that was left out of files, and nobody can tell.
        XCTAssertFalse(read.contains("Zanzibar"))
        XCTAssertTrue(read.contains("Chat 3: What you redacted in it can't be read just now"), read)
        do {
            _ = try await zip(made.engine(), .init(chats: [open], kind: .pdf))
            XCTFail("a zip of nothing")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Kim: It has not been read"), error.localizedDescription) }
    }

    /// Each chat's own redactions hold, in its file and in the index.
    func testRedactionsHold() async throws {
        let engine = made.engine()
        XCTAssertTrue(engine.open(ids[2]))
        XCTAssertTrue(engine.redact(.phrase("Sam", in: nil), reason: "Name"))
        XCTAssertTrue(engine.redact(.phrase("nice", in: nil)))
        for kind in SeveralChats.Order.Kind.allCases {
            let several = try await zip(engine, .init(chats: ids, kind: kind))
            for (name, data) in try made.unzipped(several.file.url) {
                var text = name + String(decoding: data, as: UTF8.self)
                if let pdf = PDFDocument(data: data) { text = name + (pdf.string ?? "") + "\(pdf.documentAttributes ?? [:])" }
                XCTAssertFalse(text.contains("Sam"), "\(kind) \(name)")
                XCTAssertFalse(text.contains("nice"), "\(kind) \(name)")
            }
        }
    }

    func testDatesAndNames() async throws {
        let day = Date(timeIntervalSince1970: MadeUpChats.start), several = try await zip(made.engine(), .init(chats: ids, kind: .text, days: .init(from: day, to: day), usesOwnNames: true))
        XCTAssertLessThan(try XCTUnwrap(several.lines.first).messages, 40)
        let inside = try made.unzipped(several.file.url)
        XCTAssertTrue(inside.keys.contains { $0.hasPrefix("03 Sam from work") }, "\(inside.keys)")
    }

    /// Every chat's own log says what was made of it, open or not, and once.
    func testTheLogs() async throws {
        let engine = made.engine()
        XCTAssertTrue(engine.open(ids[0]))
        engine.make(SeveralChats.Order(chats: Array(ids.prefix(2)), kind: .pdf))
        for _ in 0..<400 where engine.maker.ready == nil { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertNotNil(engine.maker.ready?.several, engine.maker.failure ?? "")
        for id in ids.prefix(2) {
            let entries = made.log(id).filter { $0.event == ExportLog.Event.fileMade.rawValue }
            XCTAssertEqual(entries.count, 1)
            XCTAssertEqual(entries.first?.file?.format, "pdf")
        }
        XCTAssertEqual(engine.madeFiles.count, 1)
        XCTAssertTrue(engine.madeFiles[0].exhibit.file.hasPrefix("01 "))
        XCTAssertTrue(made.log(ids[2]).allSatisfy { $0.event != ExportLog.Event.fileMade.rawValue })
        XCTAssertTrue(engine.open(ids[1]))
        XCTAssertEqual(engine.madeFiles.count, 1)
        engine.maker.cancel()
    }

    /// Messages a search found in several chats go in as excerpts.
    func testAnExcerptOfEach() async throws {
        let engine = made.engine()
        await engine.library.refreshIndex()
        let query = SearchIndex.Query(text: "\"word 7\""), hits = await engine.library.everything(query), found = Dictionary(grouping: hits, by: \.chat)
        XCTAssertEqual(Set(found.keys), Set(ids.prefix(2)))
        let several = try await zip(engine, .init(chats: Array(ids.prefix(2)), kind: .text, excerpts: found.mapValues { Excerpt(search: query, hits: $0) }))
        XCTAssertTrue(several.file.url.lastPathComponent.hasSuffix(" - excerpt.zip"))
        XCTAssertEqual(several.lines.map(\.messages), [1, 1])
        let index = try XCTUnwrap(PDFDocument(data: try XCTUnwrap(try made.unzipped(several.file.url)["Index.pdf"]))?.string)
        XCTAssertTrue(index.contains("Excerpt"))
    }

    // MARK: For Siri

    func testTheLastChat() async throws {
        let engine = made.engine()
        XCTAssertTrue(engine.open(ids[1]))
        XCTAssertEqual(engine.lastChat?.id, ids[1])
        engine.close()
        XCTAssertNotNil(engine.lastChat)
        let file = try await engine.file(of: ids[0], as: .csv)
        defer { try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent()) }
        XCTAssertEqual(try String(contentsOf: file.url, encoding: .utf8).components(separatedBy: "\r\n").filter { !$0.isEmpty }.count, 41)
        XCTAssertEqual(made.log(ids[0]).last?.file?.format, "csv")
        XCTAssertFalse(engine.isSaved, "nothing was opened for it")
    }

    // MARK: Deleting several

    func testSeveralComeBackTogether() async throws {
        let engine = made.engine()
        XCTAssertTrue(engine.open(ids[1]))
        engine.delete(ids)
        XCTAssertEqual(engine.library.entries.count, 0)
        XCTAssertEqual(engine.library.deleted.count, 3)
        engine.undoDelete()
        XCTAssertEqual(Set(engine.library.entries.map(\.id)), Set(ids))
        XCTAssertEqual(engine.id, ids[1], "the one that was open is open again")
        XCTAssertEqual(engine.messageCount, 60)
        engine.delete(Array(ids.prefix(2)))
        engine.library.finishDelete()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: made.chats.path).filter { $0.hasPrefix(".deleted") }, [])
        XCTAssertEqual(engine.library.entries.map(\.id), [ids[2]])
    }

    // MARK: Looking at redactions first

    func testTheReview() async throws {
        let engine = made.engine()
        XCTAssertTrue(engine.open(ids[2]))
        XCTAssertTrue(engine.redact(.phrase("nice", in: nil), reason: "Opinion"))
        XCTAssertTrue(engine.redact(.file("beach.jpg")))
        let review = try await engine.review(ExportOptions())
        XCTAssertEqual([review.messages, review.passages, review.files], [0, 1, 1])
        XCTAssertEqual(review.rows.map(\.text), ["a photo [Photo or file redacted]", "[Redacted: Opinion]"])
        XCTAssertTrue(review.isClean)
        XCTAssertTrue(engine.needsReview(ExportOptions()))
        engine.reviewed(review)
        XCTAssertFalse(engine.needsReview(ExportOptions()), "once is enough while nothing changes")
        XCTAssertTrue(engine.redact(.phrase("photo", in: nil)))
        XCTAssertTrue(engine.needsReview(ExportOptions()))
        var uncut = ExportOptions()
        uncut.showsRedacted = true
        XCTAssertFalse(engine.needsReview(uncut))
        let document = try await engine.document(uncut), found = try RedactionReview(document, words: ["nice"])
        XCTAssertEqual(found.still, ["nice"], "the look finds what is still there")
    }
}
