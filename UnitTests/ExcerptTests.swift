import PDFKit
import XCTest
@testable import Unbubble

/// A file of some messages only says so, everywhere, and holds those messages and no others.
@MainActor
final class ExcerptTests: XCTestCase {
    private let made = MadeUpChats()
    private var engine: ExportEngine!
    private var id = ""

    override func setUp() async throws {
        id = try made.add("Alex Rivera", MadeUpChats.talk("Alex Rivera"))
        engine = made.engine()
        XCTAssertTrue(engine.open(id))
    }

    override func tearDown() async throws {
        engine = nil
        made.clear()
    }

    private func bookmark(_ indexes: [Int], label: String = "") async throws -> Excerpt {
        let refs = Marks.refs(try await engine.whole().messages)
        for index in indexes { XCTAssertTrue(engine.bookmark(try XCTUnwrap(refs[index]), label: label)) }
        return Excerpt(bookmarks: engine.marks.marks.bookmarks, label: label)
    }

    private func file(_ format: ExportOptions.Format, _ excerpt: Excerpt?, _ change: (inout ExportOptions) -> Void = { _ in }) async throws -> ExportFile {
        var options = ExportOptions()
        (options.format, options.excerpt) = (format, excerpt)
        change(&options)
        let options2 = options, engine = engine!
        return try await Exporter.$place.withValue(made.out) { try await engine.file(options2) { _ in } }
    }

    func testOnlyTheBookmarkedMessagesWithTheirOwnNumbers() async throws {
        let excerpt = try await bookmark([3, 10, 11, 30])
        var options = ExportOptions()
        options.excerpt = excerpt
        let document = try await engine.document(options)
        XCTAssertEqual(document.record.messages.map(\.text), ["word 3", "word 10", "word 11", "word 30"])
        XCTAssertEqual(document.items.map(\.number), [4, 11, 12, 31], "the numbers of the whole chat, so that what is left out can be seen")
        let words = try XCTUnwrap(document.excerptWords)
        XCTAssertTrue(words.hasPrefix("4 bookmarked messages, of the 40 messages read. Picked by the person exporting."), words)
        XCTAssertEqual(document.facts(fingerprint: "").prefix(4).map(\.label), ["First message", "Last message", "Messages", "Excerpt"])
        XCTAssertTrue(document.doubts.contains { $0.label == "Excerpt" })
    }

    func testMessagesAroundThemComeAlongOnce() async throws {
        var excerpt = try await bookmark([0, 3, 39])
        excerpt.around = 2
        var options = ExportOptions()
        options.excerpt = excerpt
        let document = try await engine.document(options)
        XCTAssertEqual(document.items.map(\.number), [1, 2, 3, 4, 5, 6, 38, 39, 40])
        XCTAssertTrue(try XCTUnwrap(document.excerptWords).hasPrefix("3 bookmarked messages, with up to 2 messages before and after each: 9 in all, of the 40 messages read"))
    }

    /// Whatever is made of it says that it is an excerpt, by its name and inside.
    func testEveryFormatSaysSo() async throws {
        let excerpt = try await bookmark([3, 10], label: "Rent")
        for format in ExportOptions.Format.allCases where format != .bundle {
            let file = try await file(format, excerpt)
            XCTAssertTrue(file.url.lastPathComponent.contains(" - excerpt"), file.url.lastPathComponent)
            XCTAssertEqual(file.made?.excerpt, "bookmarks")
            XCTAssertEqual(file.made?.messages, 2)
            switch format {
            case .pdf:
                let pdf = try XCTUnwrap(PDFDocument(url: file.url)), cover = pdf.page(at: 0)?.string ?? ""
                XCTAssertTrue(cover.contains("Excerpt"), cover)
                XCTAssertTrue(cover.contains("Rent"), cover)
                for page in 0..<pdf.pageCount { XCTAssertTrue(pdf.page(at: page)?.string?.contains("Excerpt of the conversation with Alex Rivera") == true, "page \(page + 1)") }
                XCTAssertFalse((pdf.string ?? "").contains("word 11"))
            case .text, .html:
                let text = try String(contentsOf: file.url, encoding: .utf8)
                XCTAssertTrue(text.contains("2 bookmarked messages with the label"), text)
                XCTAssertFalse(text.contains("word 11"))
            case .json:
                let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file.url)) as? [String: Any]), found = try XCTUnwrap(json["excerpt"] as? [String: Any])
                XCTAssertEqual(found["by"] as? String, "bookmarks")
                XCTAssertEqual(found["messagesInWholeChat"] as? Int, 40)
            case .package:
                let inside = try made.unzipped(file.url)
                XCTAssertTrue(String(decoding: try XCTUnwrap(inside["Read me first.txt"]), as: UTF8.self).contains("This is an excerpt."))
                XCTAssertTrue(String(decoding: try XCTUnwrap(inside["manifest.json"]), as: UTF8.self).contains("\"excerpt\" : \"2 bookmarked messages"))
            default: break
            }
        }
    }

    /// Without one, every file is what it was: no word, column or key more.
    func testNothingChangesWithoutOne() async throws {
        let json = try String(contentsOf: try await file(.json, nil).url, encoding: .utf8), text = try String(contentsOf: try await file(.text, nil).url, encoding: .utf8)
        XCTAssertFalse(json.lowercased().contains("excerpt"))
        XCTAssertFalse(text.lowercased().contains("excerpt"))
        let pdf = try await file(.pdf, nil)
        XCTAssertFalse(try XCTUnwrap(PDFDocument(url: pdf.url)?.string).lowercased().contains("excerpt"))
        XCTAssertNil(pdf.made?.excerpt)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(try XCTUnwrap(pdf.made)), as: UTF8.self).contains("excerpt"))
    }

    /// A later file must never lack messages because of an excerpt that was made before.
    func testItIsNeverRemembered() async throws {
        let excerpt = try await bookmark([3])
        engine.options.excerpt = excerpt
        engine.options.caseName = "A v. B"
        let kept = ExportOptions.remembered(folder: made.chats.appending(path: id))
        XCTAssertEqual(kept.caseName, "A v. B")
        XCTAssertNil(kept.excerpt)
        XCTAssertNil(engine.options.usual(.pdf).excerpt)
        XCTAssertNil(engine.options.forAnyChat.excerpt)
        XCTAssertEqual(engine.options.applying(.court).excerpt, excerpt, "a preset doesn't make the file one of the whole chat")
    }

    func testASearchTakesEveryResultAndTheTwinsOfASecond() async throws {
        let twins = try made.add("Sam", [.init(label: "Sam", text: "rent", hour: 0), .init(label: "Sam", text: "rent", hour: 0), .init(label: "Me", text: "no", hour: 1), .init(label: "Me", text: "Rent is due", hour: 2)])
        engine = made.engine()
        XCTAssertTrue(engine.open(twins))
        await engine.library.refreshIndex()
        let query = SearchIndex.Query(text: "rent", chats: [twins])
        let hits = await engine.library.everything(query)
        XCTAssertEqual(hits.count, 3)
        var options = ExportOptions()
        options.excerpt = Excerpt(search: query, hits: hits)
        let document = try await engine.document(options)
        XCTAssertEqual(document.record.messages.map(\.text), ["rent", "rent", "Rent is due"])
        XCTAssertTrue(try XCTUnwrap(document.excerptWords).hasPrefix("3 messages found by a search for “rent”, of the 4 messages read"))
    }

    /// A page of results is not all of them.
    func testASearchLongerThanAPage() async throws {
        let long = try made.add("Kim", (0..<1_200).map { .init(label: $0 % 2 == 0 ? "Kim" : "Me", text: $0 % 3 == 0 ? "apple \($0)" : "pear \($0)", hour: Double($0) / 60) })
        engine = made.engine()
        await engine.library.refreshIndex()
        let hits = await engine.library.everything(.init(text: "apple", chats: [long]))
        XCTAssertEqual(hits.count, 400)
        XCTAssertEqual(Set(hits.map(\.message.text)).count, 400)
    }

    /// A redacted message among the results of a search would say what is under the mark.
    func testASearchDoesNotGiveAwayWhatIsRedacted() async throws {
        let refs = Marks.refs(try await engine.whole().messages)
        XCTAssertTrue(engine.redact(.message(try XCTUnwrap(refs[12]))))
        XCTAssertTrue(engine.redact(.phrase("word 15", in: nil)))
        await engine.library.refreshIndex()
        let query = SearchIndex.Query(text: "word 1", chats: [id]), hits = await engine.library.everything(query)
        XCTAssertEqual(hits.count, 11)
        var options = ExportOptions()
        options.excerpt = Excerpt(search: query, hits: hits)
        let document = try await engine.document(options)
        XCTAssertEqual(document.items.map(\.number), [2, 11, 12, 14, 15, 17, 18, 19, 20])
        XCTAssertTrue(try XCTUnwrap(document.excerptWords).contains("Messages that are redacted are not among those a search finds"))
        // A bookmark says nothing of the words, so there the mark stands in its place.
        options.excerpt = try await bookmark([12, 13])
        let marked = try await engine.document(options)
        XCTAssertEqual(marked.record.messages.map(\.text), ["[Redacted]", "word 13"])
    }

    /// What was typed can be the very thing that is left out.
    func testTheSearchItselfIsRedacted() async throws {
        XCTAssertTrue(engine.redact(.phrase("zanzibar", in: nil)))
        var options = ExportOptions()
        let refs = Marks.refs(try await engine.whole().messages)
        var excerpt = Excerpt(search: .init(text: "Zanzibar word"), hits: [])
        excerpt.messages = [try XCTUnwrap(refs[1])]
        options.excerpt = excerpt
        let document = try await engine.document(options)
        XCTAssertFalse(try XCTUnwrap(document.excerptWords).lowercased().contains("zanzibar"))
    }

    func testDatesOnTopOfAnExcerpt() async throws {
        let excerpt = try await bookmark([1, 2, 38]), day = Date(timeIntervalSince1970: MadeUpChats.start)
        var options = ExportOptions()
        (options.excerpt, options.days) = (excerpt, .init(from: day, to: day))
        let document = try await engine.document(options)
        XCTAssertEqual(document.items.map(\.number), [2, 3])
        let facts = document.facts(fingerprint: "")
        XCTAssertTrue(try XCTUnwrap(document.excerptWords).hasPrefix("2 bookmarked messages, of the 40 messages read"))
        XCTAssertTrue(try XCTUnwrap(facts.first { $0.label == "Dates chosen" }).value.hasSuffix("2 of the 40 messages read"))
    }

    func testNothingLeftOfItIsSaid() async throws {
        let excerpt = try await bookmark([1]), day = Date(timeIntervalSince1970: MadeUpChats.start - 900_000)
        do {
            _ = try await file(.pdf, excerpt) { $0.days = .init(from: day, to: day) }
            XCTFail("a file of nothing")
        } catch { XCTAssertTrue(error.localizedDescription.hasPrefix("None of the messages you picked"), error.localizedDescription) }
    }

    /// The log says that a file is an excerpt, and not what was looked for.
    func testTheLog() async throws {
        let entry = ExportLog.Entry(.fileMade, file: try await file(.csv, try await bookmark([3], label: "Rent")).made)
        let text = ExportLog.text([entry])
        XCTAssertTrue(text.contains("an excerpt of the chat picked by bookmarks"), text)
        XCTAssertFalse(text.contains("Rent"))
    }
}
