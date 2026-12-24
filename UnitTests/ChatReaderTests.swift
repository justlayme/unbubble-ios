import CryptoKit
import XCTest
@testable import Unbubble

/// Reading a chat on the screen: its days, the stretch that has rows, jumps, search results one
/// after another, what is said about a message, and the files made from the gallery and the people.
@MainActor
final class ChatReaderTests: XCTestCase {
    private let start = 1_780_000_000.0
    private var utc: Calendar { var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "UTC")!; return calendar }

    private func record(_ times: [TimeInterval], text: (Int) -> String = { "message \($0)" }) -> ExportRecord {
        ExportRecord(chat: "Alex Rivera", messages: times.enumerated().map { ExportedMessage(time: $1, stamp: "\($1)", label: $0 % 3 == 0 ? "Jo" : "Alex Rivera", text: text($0), kind: "Message") },
                     sides: Sides(labels: ["alex rivera": 2, "jo": 1], names: ["Alex Rivera"], own: ["jo"]), attachments: [:], unread: 0, capped: 0)
    }

    // MARK: Days

    func testDaysAreThoseOfTheCalendar() {
        for zone in ["UTC", "America/Chicago", "America/Sao_Paulo", "Asia/Kathmandu", "Pacific/Apia"] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: zone)!
            // 17 minutes under two hours, over nine years.
            let times = (0..<40_000).map { 1_300_000_000 + Double($0) * 6_181 }, record = record(times), days = ChatDays(record.messages, calendar: calendar)
            let format = Exporter.fixed("yyyy-MM-dd", zone: calendar.timeZone), written = times.map { format.string(from: Date(timeIntervalSince1970: $0)) }
            XCTAssertEqual(days.days.count, Set(written).count, zone)
            XCTAssertEqual(days.days.reduce(0) { $0 + $1.count }, times.count, zone)
            for day in days.days { XCTAssertTrue(written[day.first] == format.string(from: day.start) && (day.first == 0 || written[day.first - 1] != written[day.first]), zone) }
            for index in stride(from: 0, to: times.count, by: 977) { XCTAssertTrue(days.day(of: index)!.range.contains(index)) }
            XCTAssertNil(days.day(of: times.count))
            // The calendar has every day of every month once, and the same counts.
            let months = days.months(), cells = months.flatMap(\.days)
            XCTAssertEqual(cells.compactMap(\.day), days.days, zone)
            XCTAssertEqual(months.reduce(0) { $0 + $1.count }, times.count)
            XCTAssertGreaterThanOrEqual(Set(cells.map { format.string(from: $0.date) }).count, cells.count - (zone == "Pacific/Apia" ? 1 : 0), "Samoa had no December 30 in 2011")
            for month in months {
                let weekday = calendar.component(.weekday, from: month.days[0].date)
                XCTAssertEqual((month.blanks + calendar.firstWeekday - 1) % 7 + 1, weekday, zone)
                XCTAssertEqual(month.days.map(\.number), Array(1...month.days.count))
            }
        }
    }

    func testTheNearestDay() {
        let days = ChatDays(record([start, start + 10, start + 5 * 86_400]).messages, calendar: utc)
        XCTAssertEqual(days.nearest(to: Date(timeIntervalSince1970: start))?.first, 0)
        XCTAssertEqual(days.nearest(to: Date(timeIntervalSince1970: start + 86_400))?.first, 2, "a quiet day goes on to the next with a message")
        XCTAssertEqual(days.nearest(to: .distantFuture)?.first, 2)
        XCTAssertEqual(days.nearest(to: .distantPast)?.first, 0)
        XCTAssertNil(ChatDays([], calendar: utc).nearest(to: Date()))
    }

    // MARK: Rows

    /// Going from one end to the other and back never keeps many rows, and leaves none out.
    func testRowsAreMadeWhereItIsReadAndLetGo() async {
        let reader = ChatReader(), count = 5_003
        XCTAssertNil(reader.row(0))
        await reader.open(record((0..<count).map { start + Double($0) * 700 }), marks: Marks(), calendar: utc)
        XCTAssertEqual(reader.goal, count - 1); XCTAssertNil(reader.landed); XCTAssertEqual(reader.kept, 0)
        for index in Array(0..<count) + (0..<count).reversed() {
            guard let row = reader.row(index) else { return XCTFail("no row \(index)") }
            XCTAssertTrue(row.id == index && row.message.text == "message \(index)")
            XCTAssertLessThanOrEqual(reader.kept, ChatReader.part * ChatReader.most)
        }
        XCTAssertNil(reader.row(-1)); XCTAssertNil(reader.row(count))
        reader.see(count - 100)
        XCTAssertEqual(reader.dayInSight?.range.contains(count - 100), true)
    }

    func testAJumpGoesAnywhereAndMarksThePlace() async {
        let reader = ChatReader()
        await reader.open(record((0..<3_000).map { start + Double($0) * 3_600 }), marks: Marks(), calendar: utc)
        for index in [0, 1, 1_500, 2_999, 1_400, 1_410] {
            reader.jump(to: index)
            XCTAssertEqual(reader.row(index)?.id, index); XCTAssertEqual(reader.goal, index); XCTAssertEqual(reader.landed, index)
        }
        reader.jump(to: -5); XCTAssertEqual(reader.goal, 0)
        reader.jump(to: 9_999); XCTAssertEqual(reader.goal, 2_999)
        reader.jump(to: Date(timeIntervalSince1970: start + 40 * 86_400))
        XCTAssertEqual(reader.goal.flatMap { reader.days?.day(of: $0)?.first }, reader.goal)
        XCTAssertEqual(reader.dayInSight?.start, utc.startOfDay(for: Date(timeIntervalSince1970: start + 40 * 86_400)))
        let short = ChatReader()
        await short.open(record([start]), marks: Marks(), calendar: utc)
        XCTAssertEqual(short.row(0)?.ends, true); short.see(0)
        await short.open(record([]), marks: Marks(), calendar: utc)
        XCTAssertNil(short.row(0)); short.jump(to: 4); short.see(0); XCTAssertNil(short.goal)
    }

    /// The fast way to a mark's name is the way the marks themselves are named.
    func testRefsAreThoseOfTheMarks() async {
        // Many alike in one second.
        let record = record((0..<600).map { start + Double($0 / 7) }) { $0 % 2 == 0 ? "same" : "other" }, all = Marks.refs(record.messages)
        for range in [0..<600, 3..<4, 10..<30, 599..<600, 0..<0] {
            XCTAssertEqual(ChatReader.refs(record.messages, in: range), range.map { all[$0]! })
        }
        let reader = ChatReader()
        await reader.open(record, marks: Marks(), calendar: utc)
        for index in stride(from: 0, to: 600, by: 13) { XCTAssertEqual(reader.place(of: all[index]!), index) }
        XCTAssertNil(reader.place(of: .init(id: "nothing", time: start))); XCTAssertNil(reader.place(of: .init(id: all[0]!.id, time: start + 1e6)))
    }

    func testRowsSayWhatIsMarkedAndLeftOut() async throws {
        let record = record((0..<50).map { start + Double($0) * 100 }) { $0 == 4 ? "call Sam at noon" : "message \($0)" }, refs = Marks.refs(record.messages)
        let reader = ChatReader()
        await reader.open(record, marks: Marks(), calendar: utc)
        var marks = Marks()
        marks.bookmarks = [.init(message: refs[40]!, label: "Key", note: "why", at: 1), .init(message: refs[3]!, at: 1), .init(message: .init(id: "gone", time: 1), at: 1)]
        marks.redactions = [.init(what: .phrase("SAM", in: nil), at: 1), .init(what: .message(refs[7]!), at: 1)]
        XCTAssertNil(reader.row(40)?.bookmark)
        let version = reader.version
        reader.take(marks)
        XCTAssertNotEqual(reader.version, version)
        let rows = (0..<50).compactMap(reader.row)
        XCTAssertEqual(reader.marked.map(\.index), [3, 40])
        XCTAssertEqual(rows[40].bookmark?.note, "why")
        XCTAssertEqual(rows[4].struck.map { String(rows[4].message.text[$0]) }, ["Sam"])
        XCTAssertTrue(rows[7].isGone); XCTAssertEqual(rows[7].message.text, "message 7", "it is still read here")
        XCTAssertEqual(reader.bookmark(after: 3), 40); XCTAssertEqual(reader.bookmark(before: 40), 3); XCTAssertNil(reader.bookmark(after: 40))
        XCTAssertEqual(rows[0].sender, "You"); XCTAssertEqual(rows[1].sender, "Alex Rivera")
        XCTAssertTrue(rows[1].begins && !rows[1].ends && !rows[2].begins && rows[2].ends)
        XCTAssertEqual(rows.filter { $0.day != nil }.count, reader.days?.days.count)
    }

    // MARK: Search results, one after another

    func testNextAndPreviousGoThroughEveryResult() async throws {
        // Two alike in one second, and one that waits to be sent.
        let record = record((0..<1_000).map { start + Double($0 / 2) * 60 }) { $0 % 20 < 2 ? "umbrella" : "message \($0)" }
        let wanted = record.messages.indices.filter { record.messages[$0].text == "umbrella" }
        var hits = wanted.reversed().enumerated().map { SearchIndex.Hit(id: Int64($0), chat: "a", message: record.messages[$1], side: .me) }
        hits.insert(.init(id: 9_999, chat: "a", message: ExportedMessage(time: start + 1e7, stamp: "", label: "Jo", text: "umbrella later", kind: "Scheduled"), side: .me), at: 0)
        let pages = stride(from: 0, to: hits.count, by: 30).map { Array(hits[$0..<min(hits.count, $0 + 30)]) }
        func results(_ page: Int) -> SearchIndex.Results { .init(hits: pages[page], total: hits.count, perChat: [:], next: page + 1 < pages.count ? .init(time: 0, row: Int64(page + 1)) : nil) }
        let reader = ChatReader()
        await reader.open(record, marks: Marks(), calendar: utc)
        XCTAssertFalse(reader.begin(.init(text: "umbrella"), results(0), at: 0), "that one was not sent")
        XCTAssertTrue(reader.begin(.init(text: "umbrella"), results(0), at: 1))
        var visited = [reader.goal!]
        for _ in 0..<200 {
            let before = reader.find?.at
            await reader.go(earlier: true) { _, place in results(Int(place.row)) }
            if reader.find?.at == before { break }
            visited.append(reader.goal!)
        }
        // Two people wrote the same in one second: every place is come to once.
        XCTAssertEqual(visited, wanted.reversed())
        XCTAssertEqual(reader.find?.number, 1); XCTAssertEqual(reader.find?.hasEarlier, false)
        visited = [reader.goal!]
        while reader.find?.hasLater == true {
            let before = reader.find?.at
            await reader.go(earlier: false) { _, _ in .init() }
            if reader.find?.at == before { break }
            visited.append(reader.goal!)
        }
        XCTAssertEqual(visited, wanted)
        reader.endFind(); XCTAssertNil(reader.find)
    }

    // MARK: Details

    func testDetailsSayWhatIsKnownAndHow() {
        let record = record([start, start + 1, start + 2])
        let mine = MessageDetails(record, at: 0, name: "You", zone: TimeZone(identifier: "UTC")!), theirs = MessageDetails(record, at: 1, name: "Alex Rivera")
        func value(_ details: MessageDetails, _ title: String) -> String { details.rows.first { $0.title == title }?.value ?? "" }
        XCTAssertEqual(value(mine, "Side"), "Yours"); XCTAssertTrue(value(mine, "How that is known").contains("Worked out")); XCTAssertEqual(value(mine, "Sender as given"), "Jo")
        XCTAssertTrue(value(mine, "Sent").contains("(UTC)") || value(mine, "Sent").contains("(GMT)"), value(mine, "Sent")); XCTAssertTrue(value(mine, "Number").hasPrefix("1 of 3"))
        XCTAssertEqual(value(theirs, "Side"), "Alex Rivera's"); XCTAssertTrue(value(theirs, "How that is known").contains("goes by the name"))
        let photo = MessageDetails(self.record([start]) { _ in "\u{FFFC}\u{FFFC}" }, at: 0, name: "You")
        XCTAssertEqual(value(photo, "Not saved here"), "2 photos or files")
    }

    // MARK: A hundred thousand messages

    func testALongChatOpensAndMovesFast() async throws {
        let record = ChatStatisticsTests.record(100_000, seed: 77), clock = ContinuousClock(), reader = ChatReader()
        let opening = await clock.measure { await reader.open(record, marks: Marks(), calendar: utc) }
        let jumping = clock.measure { for index in stride(from: 0, to: 100_000, by: 2_500) { reader.jump(to: index); _ = reader.row(index) } } / 40
        let reading = clock.measure { for index in 0..<100_000 { _ = reader.row(index) } }
        print("Ran reader 100,000: open \(opening), jump \(jumping), every row once \(reading)")
        XCTAssertLessThan(opening, .seconds(3)); XCTAssertLessThan(jumping, .milliseconds(100)); XCTAssertLessThan(reading, .seconds(20))
        XCTAssertLessThanOrEqual(reader.kept, ChatReader.part * ChatReader.most)
        let counting = try clock.measure { XCTAssertEqual(try ChatStatistics(record).messages.total, 100_000) }
        print("Ran statistics 100,000: \(counting)")
        XCTAssertLessThan(counting, .seconds(30))
    }
}

/// The gallery, its zip, the statistics and the people, from a chat on disk with redactions.
@MainActor
final class GalleryAndPeopleTests: XCTestCase {
    private let start = 1_780_000_000.0
    private var root: URL!, engine: ExportEngine!, folder: URL!

    override func setUp() async throws {
        ExportEngine.testToken = nil
        root = URL.applicationSupportDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        folder = try chat("Alex Rivera", number: "+1 555 010 0199")
        _ = try chat("Sam, Lee", number: "sam@example.com")
        engine = ExportEngine(library: ChatLibrary(root: root.appending(path: "chats"), old: root.appending(path: "none")))
        XCTAssertTrue(engine.open(folder.lastPathComponent))
        XCTAssertEqual(engine.messageCount, 8)
    }

    override func tearDown() async throws {
        engine = nil
        try? FileManager.default.removeItem(at: root)
    }

    private func chat(_ name: String, number: String) throws -> URL {
        let folder = root.appending(path: "chats/\(UUID().uuidString)", directoryHint: .isDirectory), stamp = Exporter.fixed("yyyy-MM-dd'T'HH:mm:ssxxx")
        try FileManager.default.createDirectory(at: folder.appending(path: "attachments"), withIntermediateDirectories: true)
        let texts = ["Hi", "\u{FFFC}", "\u{FFFC}\u{FFFC}", "see https://one.example/a, or example.com", "Loved “https://one.example/a”", "\u{FFFC}", "zanzibar umbrella", "\u{FFFC}"]
        var lines = Data(), saved = Data()
        for (index, text) in texts.enumerated() {
            let time = start + Double(index) * 3_600
            lines += try JSONEncoder().encode(ExportedMessage(time: time, stamp: stamp.string(from: Date(timeIntervalSince1970: time)), label: index % 2 == 0 ? name : "Jo Park", text: text, kind: index == 4 ? "Reaction" : "Message")) + Data([10])
        }
        for (index, file, given) in [(1, "a.jpg", "IMG_1.jpg"), (2, "b.mov", "clip.mov"), (2, "c.m4a", "voice.m4a"), (5, "d.pdf", "IMG_1.jpg"), (7, "secret.png", "secret.png"), (7, "e.heic", nil as String?)] as [(Int, String, String?)] {
            try Data("bytes of \(file)".utf8).write(to: folder.appending(path: "attachments/\(file)"))
            var item = SavedAttachment(time: start + Double(index) * 3_600, file: file, bytes: "bytes of \(file)".utf8.count, name: given ?? "")
            item.stored = nil
            saved += try JSONEncoder().encode(item) + Data([10])
        }
        try lines.write(to: folder.appending(path: "messages.jsonl")); try saved.write(to: folder.appending(path: "attachments.jsonl"))
        var progress = ExportProgress(), store = ProgressStore(folder: folder)
        (progress.chat, progress.read, progress.finished, progress.isWhole, progress.readAt) = (name, texts.count, true, true, start + 90_000)
        (progress.labels, progress.shown, progress.readers) = ([name.lowercased(): 4, "jo park": 4], [name.lowercased(): name, "jo park": "Jo Park"], ["jo park": 5])
        progress.details = [.init(side: .them, value: number, source: .typed, added: start), .init(side: .me, value: "jo@example.com", source: .contacts, added: start)]
        store.save(progress)
        return folder
    }

    private func job<T>(_ work: () async throws -> T) async throws -> T {
        let place = root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        return try await Exporter.$place.withValue(place) { try await work() }
    }

    private func read(_ zip: ZipReader, _ entry: ZipReader.Entry) throws -> Data {
        var data = Data()
        try zip.read(entry) { data += $0 }
        return data
    }

    func testTheGalleryHasEverythingByKind() async throws {
        let whole = try await engine.whole(), gallery = Gallery(whole)
        XCTAssertEqual(gallery.kinds.map { "\($0.rawValue) \(gallery.count($0))" }, ["photo 3", "video 1", "audio 1", "document 1", "link 2"])
        XCTAssertEqual(gallery.items.map(\.index), [7, 7, 5, 2, 2, 1], "newest first")
        XCTAssertEqual(gallery.links.map(\.index), [3, 3], "a reaction repeats no link")
        XCTAssertEqual(gallery.links.map(\.text), ["https://one.example/a", "example.com"])
        XCTAssertEqual(Gallery.Kind(file: "x"), .document); XCTAssertEqual(Gallery.Kind(file: "a.CAF"), .audio); XCTAssertEqual(Gallery.Kind(file: "a.GIF"), .photo); XCTAssertEqual(Gallery.Kind(file: "a.MP4"), .video)
    }

    func testTheZipHasDatedNamesAndNothingRedacted() async throws {
        XCTAssertTrue(engine.redact(.file("secret.png")))
        XCTAssertTrue(engine.redact(.phrase("clip", in: nil)))
        let before = try Data(contentsOf: folder.appending(path: "messages.jsonl")), made = try await job { try await self.engine.galleryFile(named: "Photos and files") { _ in } }
        XCTAssertEqual(made.photos, .init(added: 5, missing: 0))
        XCTAssertTrue(made.url.lastPathComponent.contains("redacted"))
        let zip = try ZipReader(made.url), names = zip.entries.map(\.name), day = Exporter.fixed("yyyy-MM-dd HH.mm.ss").string(from: Date(timeIntervalSince1970: start + 3_600))
        XCTAssertEqual(names.count, 6)
        XCTAssertTrue(names.contains("\(day) Jo Park IMG_1.jpg"), "\(names)")
        let all = try zip.entries.map { $0.name + String(decoding: try read(zip, $0), as: UTF8.self) }.joined()
        XCTAssertFalse(all.contains("secret")); XCTAssertFalse(names.contains { $0.contains("clip") })
        let list = String(decoding: try read(zip, try XCTUnwrap(zip.entries.last)), as: UTF8.self)
        XCTAssertEqual(list.components(separatedBy: "\r\n").count, 7)
        let sum = SHA256.hash(data: Data("bytes of a.jpg".utf8)).map { String(format: "%02x", $0) }.joined()
        XCTAssertTrue(list.contains(sum))
        XCTAssertEqual(try Data(contentsOf: folder.appending(path: "messages.jsonl")), before)

        // Picked ones only, and one that is gone from the phone is said to be.
        try FileManager.default.removeItem(at: folder.appending(path: "attachments/d.pdf"))
        let few = try await job { try await self.engine.galleryFile(only: ["a.jpg", "d.pdf", "secret.png"], named: "Picked") { _ in } }
        XCTAssertEqual(few.photos, .init(added: 1, missing: 1))
        do { _ = try await job { try await self.engine.galleryFile(only: ["secret.png"], named: "Picked") { _ in } }; XCTFail("it is left out of every file") } catch {}
    }

    func testFilesAreWrittenDownInTheLog() async throws {
        let maker = FileMaker(name: "test"), engine = engine!
        engine.make("picture", in: maker) { _ in try await engine.statisticsFile(.picture(.tall), isNamed: false, showsEmoji: true) }
        for _ in 0..<400 where maker.isBusy { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertNil(maker.failure); XCTAssertEqual(maker.ready?.url.pathExtension, "png")
        let entry = try XCTUnwrap(ExportLog.entries(folder.appending(path: "log.jsonl")).last)
        XCTAssertEqual(entry.event, "fileMade"); XCTAssertEqual(entry.file?.format, "statistics, picture"); XCTAssertEqual(entry.file?.messages, 8)
        XCTAssertEqual(entry.file?.sha256, try Exporter.fingerprint(of: try XCTUnwrap(maker.ready?.url)))
        XCTAssertTrue(ExportLog.text([entry]).contains("Made a file (statistics, picture)"))
        XCTAssertTrue(engine.madeFiles.isEmpty, "a picture is no exhibit")
    }

    /// The counts on the page are the whole chat's, and what is redacted is on none of it.
    func testStatisticsLeaveOutWhatIsRedacted() async throws {
        let whole = try await engine.statistics()
        XCTAssertEqual(whole.topWords.map(\.text).sorted(), ["umbrella", "zanzibar"])
        XCTAssertTrue(engine.redact(.phrase("Zanzibar", in: nil), reason: "Zebra"))
        let told = try await engine.statistics(asFile: true)
        XCTAssertEqual(told.messages, whole.messages); XCTAssertTrue(told.topWords.isEmpty); XCTAssertEqual(told.unread, 1)
        let file = try await job { try await self.engine.statisticsFile(.pdf, isNamed: true, showsEmoji: true) }
        XCTAssertEqual(file.pages, 1); XCTAssertTrue(file.url.lastPathComponent.contains("Alex Rivera"))
    }

    // MARK: People

    func testPeopleAsCardsAndASpreadsheet() async throws {
        XCTAssertTrue(engine.name(.them, "Alex; \"Lex\", R"))
        let one = try await job { String(decoding: try Data(contentsOf: try await self.engine.peopleFile(.cards, ofAll: false).url), as: UTF8.self) }
        XCTAssertEqual(one.components(separatedBy: "BEGIN:VCARD").count, 3)
        XCTAssertTrue(one.contains("FN:Alex\\; \"Lex\"\\, R\r\n")); XCTAssertTrue(one.contains("TEL;TYPE=VOICE:+1 555 010 0199\r\n")); XCTAssertTrue(one.contains("EMAIL;TYPE=INTERNET:jo@example.com\r\n"))
        XCTAssertFalse(one.contains("sam@"))
        let all = try await job { String(decoding: try Data(contentsOf: try await self.engine.peopleFile(.spreadsheet, ofAll: true).url), as: UTF8.self) }
        let rows = all.components(separatedBy: "\r\n").filter { !$0.isEmpty }
        XCTAssertEqual(rows.count, 4, "two others, and the owner of the phone once: \(rows)")
        XCTAssertTrue(all.contains("\"Alex Rivera\"")); XCTAssertTrue(all.contains("\"'+1 555 010 0199\"") || all.contains("\"+1 555 010 0199\"")); XCTAssertTrue(all.contains("sam@example.com"))
        // A number that is redacted is on no card.
        XCTAssertTrue(engine.redact(.phrase("555 010 0199", in: nil)))
        let struck = try await job { String(decoding: try Data(contentsOf: try await self.engine.peopleFile(.cards, ofAll: true).url), as: UTF8.self) }
        XCTAssertFalse(struck.contains("0199")); XCTAssertFalse(struck.contains("TEL"))
        // Marks that can't be read: nothing is made.
        try Data("{".utf8).write(to: folder.appending(path: "marks.json"))
        do { _ = try await job { try await self.engine.peopleFile(.cards, ofAll: true) }; XCTFail("nothing may be made") } catch {}
    }

    func testLongLinesOfACardAreFolded() {
        for name in [String(repeating: "Ünïcode Näme ", count: 12), "short"] {
            let folded = PeopleFiles.folded("FN:" + name)
            XCTAssertTrue(folded.components(separatedBy: "\r\n").allSatisfy { $0.utf8.count <= 75 })
            XCTAssertEqual(folded.replacingOccurrences(of: "\r\n ", with: ""), "FN:\(name)\r\n")
        }
    }
}
