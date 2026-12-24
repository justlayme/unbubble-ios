import SQLite3
import XCTest
@testable import Unbubble

final class SearchIndexTests: XCTestCase {
    private var folder = URL.temporaryDirectory
    private var index: SearchIndex!
    private var files: [String: URL] = [:]

    override func setUp() async throws {
        folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        index = SearchIndex(folder: folder.appending(path: "search"))
        files = [:]
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func write(_ chat: String, _ texts: [(String, String)], from start: Double = 1_790_000_000) throws {
        let url = folder.appending(path: "\(chat).jsonl")
        var data = (try? Data(contentsOf: url)) ?? Data()
        for (index, (label, text)) in texts.enumerated() {
            data += try JSONEncoder().encode(ExportedMessage(time: start + Double(index) * 60, stamp: "s\(start)\(index)", label: label, text: text, kind: "Message")) + Data([10])
        }
        try data.write(to: url)
        files[chat] = url
    }

    private func update() async throws {
        try await index.update(files.keys.sorted().map { .init(id: $0, messages: files[$0]!, sides: Sides(labels: ["alex": 5, "jo": 5], names: ["Alex"])) })
    }

    private func found(_ text: String, _ change: (inout SearchIndex.Query) -> Void = { _ in }) async throws -> [String] {
        var query = SearchIndex.Query(text: text)
        change(&query)
        return try await index.search(query, files: files).hits.map(\.message.text)
    }

    private func same(_ text: String, _ wanted: [String], line: UInt = #line) async throws {
        let read = try await found(text)
        XCTAssertEqual(Set(read), Set(wanted), text, line: line)
    }

    func testWordsInEveryScript() async throws {
        let texts = ["Meet José at the Café", "I don’t know", "our phone is 555-010-2000", "明日は東京タワーに行きます", "我們明天在北京見面吧", "พรุ่งนี้ไปกินข้าวกันไหม", "هذا هو الكتابُ الجديد", "أحمد في البيت",
                     "학교에서 만나요", "Привет, ёлка", "ＦＵＬＬ width", "straße 12", "see you 🎉 soon", "カフェで会おう"]
        try write("a", texts.map { ("Alex", $0) })
        try await update()
        for (typed, wanted) in [("jose", 0), ("CAFÉ", 0), ("don't", 1), ("dont", 1), ("know", 1), ("555-010", 2), ("東京", 3), ("行きます", 3), ("北京", 4), ("กินข้าว", 5), ("كتاب", 6), ("الكتاب", 6), ("احمد", 7), ("학교", 8),
                                ("елка", 9), ("привет", 9), ("full", 10), ("strasse", 11), ("🎉", 12), ("かふぇ", 13), ("mee jos", 0)] {
            try await same(typed, [texts[wanted]])
        }
        try await same("京東", [])
        try await same("北 京", [texts[4]])
        try await same("!!", [])
        try await same("cafeteria", [])
    }

    func testPhrasesAndWholeWords() async throws {
        try write("a", [("Alex", "see you at eight"), ("Jo", "you see at eight"), ("Alex", "seeing is believing")])
        try await update()
        try await same("see at", ["see you at eight", "you see at eight"])
        try await same("\"you at\"", ["see you at eight"])
        try await same("“see”", ["see you at eight", "you see at eight"])
        try await same("see", ["see you at eight", "you see at eight", "seeing is believing"])
        // What means something to SQLite means nothing here.
        for typed in ["see OR", "NOT see", "see*", "words:see", "\"see", "(see", "^see", "a\"b\"c", "';--"] { _ = try await found(typed) }
        XCTAssertEqual(SearchIndex.match("NEAR(a b)"), "\"near a\" * \"b\" *")
    }

    func testFilters() async throws {
        try write("a", [("Alex", "red one"), ("Jo", "red two"), ("Alex", "\u{FFFC}"), ("Alex", "red \u{FFFC}")])
        try write("b", [("Alex", "red three")], from: 1_791_000_000)
        try await update()
        let all = try await found("red")
        XCTAssertEqual(all, ["red three", "red \u{FFFC}", "red two", "red one"], "the newest first")
        let mine = try await found("red") { $0.side = .me }
        XCTAssertEqual(mine, ["red two"])
        let one = try await found("red") { $0.chats = ["b"] }
        XCTAssertEqual(one, ["red three"])
        let shown = try await found("") { $0.hasAttachment = true }
        XCTAssertEqual(shown.count, 2)
        let days = try await found("red") { ($0.from, $0.to) = (1_790_000_060, 1_790_000_180) }
        XCTAssertEqual(days, ["red two"])
        let results = try await index.search(.init(text: "red"), files: files, limit: 2)
        XCTAssertEqual([results.total, results.perChat["a"] ?? 0], [4, 3])
        let more = try await index.search(.init(text: "red"), files: files, limit: 2, after: results.next)
        XCTAssertEqual(more.hits.map(\.message.text), ["red two", "red one"])
    }

    func testTheIndexFollowsTheChats() async throws {
        try write("a", [("Alex", "first")])
        try write("b", [("Alex", "first too")])
        try await update()
        try write("a", [("Jo", "second")], from: 1_790_100_000)
        // A line that is still being written waits for its end.
        let handle = try FileHandle(forWritingTo: files["a"]!)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"time\":1,\"stamp\":\"\",".utf8))
        try await update()
        try await same("second", ["second"])
        try handle.write(contentsOf: Data("\"label\":\"Jo\",\"text\":\"third\",\"kind\":\"\"}\n".utf8))
        try handle.close()
        try await update()
        try await same("third", ["third"])
        try await same("first", ["first", "first too"])
        files["b"] = nil
        try await update()
        let gone = try Data(contentsOf: index.url)
        try await same("first", ["first"])
        XCTAssertFalse(gone.isEmpty)
        // The reader says the other name is theirs.
        try await index.update([.init(id: "a", messages: files["a"]!, sides: Sides(labels: ["alex": 5, "jo": 5], names: ["Alex", "Jo"], own: []))])
        let mine = try await found("second") { $0.side = .them }
        XCTAssertEqual(mine, ["second"])
    }

    /// Missing, cut short, overwritten, or from a version to come: it is made again.
    func testTheIndexIsMadeAgain() async throws {
        try write("a", (0..<400).map { ("Alex", "message number \($0) apple") })
        for damage in 0..<4 {
            index = SearchIndex(folder: folder.appending(path: "search"))
            try await update()
            var results = try await index.search(.init(text: "apple"), files: files)
            XCTAssertEqual(results.total, 400, "after damage \(damage)")
            await index.reset(keepingFile: true)
            let url = index.url
            switch damage {
            case 0: try FileManager.default.removeItem(at: url)
            case 1: try Data("not a database at all, by any means, and long enough to look".utf8).write(to: url)
            case 2:
                var data = try Data(contentsOf: url)
                data.replaceSubrange(4_096..<min(data.count, 60_000), with: Data(repeating: 7, count: min(data.count, 60_000) - 4_096))
                try data.write(to: url)
            default:
                var database: OpaquePointer?
                sqlite3_open(url.path, &database)
                sqlite3_exec(database, "PRAGMA user_version = 99", nil, nil, nil)
                sqlite3_close(database)
            }
            index = SearchIndex(folder: folder.appending(path: "search"))
            try await update()
            results = try await index.search(.init(text: "apple"), files: files)
            if results.total != 400 { try await update(); results = try await index.search(.init(text: "apple"), files: files) }
            XCTAssertEqual(results.total, 400, "damage \(damage)")
        }
    }

    func testWhereTheWordsAre() {
        func marked(_ typed: String, _ text: String) -> [String] { SearchIndex.ranges(of: typed, in: text).map { String(text[$0]) } }
        XCTAssertEqual(marked("cafe jose", "José at the CAFÉ"), ["José", "CAFÉ"])
        XCTAssertEqual(marked("\"at the\"", "José at  the CAFÉ"), ["at  the"])
        XCTAssertEqual(marked("東京", "明日は東京へ"), ["東京"])
        XCTAssertEqual(marked("strasse", "Die Straße"), ["Straße"])
    }
}
