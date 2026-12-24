import XCTest
@testable import Unbubble

/// Reading back to a chosen day, pausing, passing over a stretch and going back for it, with
/// a made-up phone in place of Shortcuts.
@MainActor
final class ReadPlanTests: XCTestCase {
    /// A phone's messages, and the Shortcut that hands them over.
    private struct Phone {
        struct Sent { let time: TimeInterval; let sender: String; let text: String; let chat: String }
        var sent: [Sent] = []
        /// A window that touches one of these ends the run.
        var broken: [ClosedRange<TimeInterval>] = []
        /// Ends the run, for good or by a pause, before it answers.
        var beforeBatch: (Int) -> Bool = { _ in true }
        var windows: [(from: TimeInterval, to: TimeInterval)] = []
    }

    private enum End { case finished, broke, stopped }

    private var phone = Phone()
    private var engine: ExportEngine!
    private let now = Date().timeIntervalSince1970.rounded(.down)
    private let clock = Exporter.fixed("yyyy-MM-dd HH:mm:ss")
    private let stamp = Exporter.fixed("yyyy-MM-dd'T'HH:mm:ssxxx")
    private let added = "shortcutAdded.\(ExportEngine.shortcutName)"

    override func setUp() async throws {
        UserDefaults.standard.set(true, forKey: added)
        ExportEngine.testToken = "plan"
        engine = ExportEngine()
        engine.clear()
        // Two a day for 400 days, and a busier chat beside it.
        for day in 0..<400 {
            let noon = now - 3_600 - Double(day) * 86_400
            phone.sent.append(.init(time: noon, sender: "Alex Rivera", text: "day \(day)", chat: "Alex Rivera"))
            phone.sent.append(.init(time: noon + 60, sender: "Jo Park", text: "yes \(day)", chat: "Alex Rivera"))
            for i in 0..<6 { phone.sent.append(.init(time: noon - 600 - Double(i), sender: "Sam", text: "\(day) \(i)", chat: "Sam")) }
        }
    }

    override func tearDown() async throws {
        engine.clear()
        ExportEngine.testToken = nil
        UserDefaults.standard.removeObject(forKey: added)
    }

    private func post(_ path: String, _ body: [String: String]) async throws -> [String: Any] {
        let data = try JSONSerialization.data(withJSONObject: body)
        let reply = await engine.receive(.init(path: "/unbubble/\(path)", headers: ["x-unbubble-token": "plan"], body: data, file: nil))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: reply) as? [String: Any])
    }

    /// One run of the Shortcut, as Unbubble Export 5 goes about it.
    @discardableResult
    private func run() async throws -> End {
        var next = try await post("begin", ["conversationName": "Alex Rivera", "shortcutVersion": "5"])
        for turn in 0..<2_000 {
            guard next["next"] as? String == "batch" else {
                _ = try await post("finalize", [:])
                return .finished
            }
            let from = try XCTUnwrap(clock.date(from: next["wf"] as? String ?? "")).timeIntervalSince1970
            let to = try XCTUnwrap(clock.date(from: next["wt"] as? String ?? "")).timeIntervalSince1970
            XCTAssertLessThan(from, to)
            phone.windows.append((from, to))
            guard phone.beforeBatch(turn) else { return .stopped }
            let found = phone.sent.filter { $0.time > from && $0.time < to }
            if phone.broken.contains(where: { $0.lowerBound < to && from < $0.upperBound }) { return .broke }
            func column(_ value: (Phone.Sent) -> String) -> String { found.map(value).joined(separator: "\u{241E}") }
            let zone = Exporter.fixed("yyyy-MM-dd'T'HH:mm:ssxxx")
            next = try await post("batch", [
                "n": "\(found.count)", "t": column { stamp.string(from: Date(timeIntervalSince1970: $0.time)) }, "s": column(\.sender), "b": column(\.text),
                "ty": column { _ in "Message" }, "c": column(\.chat), "bs": zone.string(from: Date(timeIntervalSince1970: from)), "be": zone.string(from: Date(timeIntervalSince1970: to))])
            if "\(next["hop"] ?? 0)" == "1", next["next"] as? String == "batch" { next = try await post("begin", ["conversationName": "Alex Rivera"]) }
        }
        throw XCTSkip("the read never ended")
    }

    private func texts() async throws -> [String] { try await engine.record().messages.map(\.text) }
    private func expected(since floor: TimeInterval = 0, without gone: [ClosedRange<TimeInterval>] = []) -> [String] {
        phone.sent.filter { sent in sent.chat == "Alex Rivera" && sent.time >= floor && !gone.contains { $0.contains(sent.time) } }.sorted { $0.time < $1.time }.map(\.text)
    }

    /// Says what differs, and not eight hundred messages.
    private func same(_ read: [String], _ wanted: [String], line: UInt = #line) {
        let missing = Set(wanted).subtracting(read), extra = Set(read).subtracting(wanted)
        XCTAssertTrue(read == wanted, "missing \(missing.sorted().prefix(8)), extra \(extra.sorted().prefix(8)), \(read.count) of \(wanted.count)", line: line)
    }

    // MARK: How far back

    func testDaysToReadBackTo() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 31, hour: 15)))
        func day(_ reach: Reach) -> DateComponents? { reach.floor(now: now, calendar: calendar).map { calendar.dateComponents([.year, .month, .day, .hour], from: $0) } }
        XCTAssertEqual(day(.month), DateComponents(year: 2026, month: 2, day: 28, hour: 0))
        XCTAssertEqual(day(.threeMonths), DateComponents(year: 2025, month: 12, day: 31, hour: 0))
        XCTAssertEqual(day(.year), DateComponents(year: 2025, month: 3, day: 31, hour: 0))
        XCTAssertNil(day(.everything))
        XCTAssertEqual(day(.since(now.addingTimeInterval(-86_400))), DateComponents(year: 2026, month: 3, day: 30, hour: 0))
        XCTAssertEqual(day(.since(now.addingTimeInterval(9e6))), DateComponents(year: 2026, month: 3, day: 31, hour: 0), "a day to come is today")
        XCTAssertNil(day(.since(Date(timeIntervalSince1970: 0))), "before the first iPhone is everything")
    }

    func testAReadStopsAtTheDayChosenAndSaysSo() async throws {
        engine.reach = .month
        await engine.start()
        let floor = try XCTUnwrap(engine.progress.floorMs) / 1000
        // On the first second of the day, and in the second before it.
        phone.sent.append(.init(time: floor, sender: "Alex Rivera", text: "first second", chat: "Alex Rivera"))
        phone.sent.append(.init(time: floor - 1, sender: "Alex Rivera", text: "the day before", chat: "Alex Rivera"))
        let end = try await run()
        XCTAssertEqual(end, .finished)
        XCTAssertEqual(engine.phase, .finished)
        XCTAssertTrue(phone.windows.allSatisfy { $0.from >= floor - 1 }, "nothing older is asked for")
        XCTAssertFalse(engine.progress.isCut)
        XCTAssertNil(engine.historyEdge)
        let read = try await texts()
        same(read, expected(since: floor))
        XCTAssertTrue(read.contains("first second"))
        let document = try await engine.document(ExportOptions())
        XCTAssertTrue(document.facts(fingerprint: "").contains { $0.label == "Read from" && $0.value.contains("anything older was not asked for") })
        XCTAssertEqual(engine.reach, .everything, "the next chat is read whole unless asked otherwise")
        XCTAssertTrue(ExportLog.text(ExportLog.entries(ExportEngine.folder.appending(path: "log.jsonl"))).contains("as far as was asked for"))

        // And further back later, with nothing twice and nothing lost at the seam.
        await engine.readFurther(to: .threeMonths)
        try await run()
        let older = try XCTUnwrap(engine.progress.floorMs) / 1000
        XCTAssertLessThan(older, floor)
        let more = try await texts()
        same(more, expected(since: older))
        await engine.readFurther(to: .month)
        XCTAssertEqual(engine.phase, .finished, "not back up again")
        await engine.readFurther(to: .everything)
        try await run()
        XCTAssertNil(engine.progress.floorMs)
        XCTAssertTrue(engine.progress.isWhole)
        let all = try await texts()
        same(all, expected())
        let whole = try await engine.document(ExportOptions())
        XCTAssertFalse(whole.facts(fingerprint: "").contains { $0.label == "Read from" })
    }

    // MARK: Pausing

    func testAPauseKeepsThePlaceAndBlamesNoStretch() async throws {
        await engine.start()
        phone.beforeBatch = { [unowned self] in
            if $0 == 6 { engine.pauseReading() }
            return true
        }
        let end = try await run()
        XCTAssertEqual(end, .finished, "the run is walked to its end")
        XCTAssertEqual(engine.phase, .paused)
        XCTAssertTrue(engine.isHeld)
        XCTAssertNil(engine.skippable)
        let place = engine.progress.endMs, asked = phone.windows.last
        XCTAssertGreaterThan(engine.messageCount, 0)
        phone.beforeBatch = { _ in true }
        await engine.resume()
        XCTAssertFalse(engine.isHeld)
        XCTAssertEqual(engine.progress.endMs, place)
        let before = phone.windows.count
        try await run()
        XCTAssertEqual(phone.windows[before].to, asked?.to)
        XCTAssertEqual(phone.windows[before].from, asked?.from, "asked for again as it was, not in smaller pieces")
        XCTAssertTrue(engine.progress.gaps.isEmpty)
        let read = try await texts()
        same(read, expected())
    }

    func testAPauseBeforeAnythingCameStartsOver() async {
        await engine.start()
        engine.pauseReading()
        XCTAssertEqual(engine.phase, .idle)
    }

    // MARK: Passing over

    private let day = 86_400.0

    func testAStretchIsSkippedThenReadAgain() async throws {
        let bad = (now - 100.4 * day)...(now - 100 * day)
        phone.broken = [bad]
        await engine.start()
        let first = try await run()
        XCTAssertEqual(first, .broke)
        XCTAssertNil(engine.skippable, "still being read")
        // The run is started again, and ends there again.
        await engine.resume()
        try await run()
        engine.pauseReading()
        XCTAssertNil(engine.skippable, "paused by the reader")
        await engine.resume()
        try await run()
        await engine.returned(RunReturn(try XCTUnwrap(URL(string: "unbubble://messages?result=cancel&run=plan"))))
        XCTAssertEqual(engine.phase, .paused)
        let stretch = try XCTUnwrap(engine.skippable)
        XCTAssertLessThanOrEqual(stretch.from, bad.lowerBound * 1000)
        XCTAssertGreaterThan(stretch.to, bad.lowerBound * 1000)
        await engine.skipStretch()
        try await run()
        XCTAssertEqual(engine.phase, .finished)
        XCTAssertTrue(engine.progress.isWhole)
        XCTAssertEqual(engine.progress.skipped.map(\.what), [.messages])
        XCTAssertEqual(engine.missedMessages, 1)
        let gone = (stretch.from / 1000 + 1)...(stretch.to / 1000)
        let partly = try await texts()
        same(partly, expected(without: [gone]))
        let document = try await engine.document(ExportOptions())
        XCTAssertTrue(document.facts(fingerprint: "").contains { $0.label == "Skipped" && $0.value.hasPrefix("By choice of the person exporting") })

        // Tried again while the phone still can't: stopped, it is missing as before.
        await engine.trySkippedAgain()
        XCTAssertNotNil(engine.progress.secondLook)
        try await run()
        engine.finishNow()
        XCTAssertNil(engine.progress.secondLook)
        XCTAssertGreaterThanOrEqual(engine.missedMessages, 1)
        XCTAssertTrue(engine.progress.isWhole)
        XCTAssertFalse(engine.progress.isCut)

        // And once it can, everything is there, once.
        phone.broken = []
        let windows = phone.windows.count
        await engine.trySkippedAgain()
        try await run()
        XCTAssertEqual(engine.phase, .finished)
        XCTAssertEqual(engine.missedMessages, 0)
        XCTAssertTrue(phone.windows[windows...].allSatisfy { $0.from >= stretch.from / 1000 - 1 && $0.to <= stretch.to / 1000 + 2 }, "nothing else is read again")
        XCTAssertNil(engine.progress.stopMs)
        XCTAssertFalse(engine.progress.isCut)
        let whole = try await texts()
        same(whole, expected())
    }

    /// Several parts, one after the other, and one that never comes.
    func testASecondLookGoesThroughEveryPart() async throws {
        let noon = now - 3_600, bad = (noon - 50 * day)...(noon - 50 * day), worse = (noon - 200 * day)...(noon - 200 * day)
        phone.broken = [bad, worse]
        await engine.start()
        var end = try await run(), tries = 0
        while end == .broke, tries < 60 {
            tries += 1
            await engine.resume()
            end = try await run()
        }
        XCTAssertEqual(end, .finished, "given up on by itself in the end")
        XCTAssertGreaterThanOrEqual(engine.progress.gaps.count, 2)
        phone.broken = [worse]
        await engine.trySkippedAgain()
        end = try await run()
        while end == .broke, tries < 120 {
            tries += 1
            await engine.resume()
            end = try await run()
        }
        XCTAssertEqual(engine.phase, .finished)
        XCTAssertFalse(engine.progress.gaps.isEmpty)
        XCTAssertTrue(engine.progress.gaps.allSatisfy { $0.to / 1000 > worse.lowerBound - 2 * day && $0.from / 1000 < worse.upperBound + 2 * day })
        let gone = engine.progress.gaps.map { ($0.from / 1000 + 1)...($0.to / 1000) }
        let read = try await texts()
        same(read, expected(without: gone))
    }

    func testTwoStretchesSkippedInARowAreOne() {
        var progress = ExportProgress()
        (progress.endMs, progress.topMs, progress.lowMs) = (2e12, 2e12, 2e12)
        XCTAssertNil(progress.skip(), "nothing has been read")
        (progress.density, progress.spanMs) = (1e-6, 1e9)
        XCTAssertEqual(progress.skip(), Stretch(from: 2e12 - 1e9, to: 2e12))
        XCTAssertEqual(progress.skip(), Stretch(from: 2e12 - 2e9, to: 2e12 - 1e9))
        XCTAssertEqual(progress.skipped, [SkippedStretch(from: 2e12 - 2e9, to: 2e12, what: .messages)])
        XCTAssertEqual(progress.lowMs, 2e12 - 2e9)
        progress.floorMs = 2e12 - 2.5e9
        XCTAssertEqual(progress.skip()?.from, 2e12 - 2.5e9 - 1000, "not past the day that was chosen")
        XCTAssertNil(progress.skip())
    }

    func testASecondLookSurvivesTheAppClosing() throws {
        var progress = ExportProgress()
        (progress.endMs, progress.lowMs, progress.isWhole) = (1.2e12, 1.2e12, true)
        progress.gaps = [Stretch(from: 1.5e12, to: 1.6e12)]
        progress.skipped = [SkippedStretch(from: 1.7e12, to: 1.8e12, what: .messages), SkippedStretch(from: 1, to: 2, what: .files)]
        XCTAssertTrue(progress.beginSecondLook(spans: 1...1e10, aim: 180))
        XCTAssertEqual(progress.endMs, 1.8e12)
        var back = try JSONDecoder().decode(ExportProgress.self, from: JSONEncoder().encode(progress))
        XCTAssertEqual(back.secondLook, progress.secondLook)
        back.endMs = 1.75e12
        back.endSecondLook()
        XCTAssertEqual(back.gaps, progress.secondLook.map { [Stretch(from: $0.parts[1].from, to: $0.parts[1].to)] })
        XCTAssertEqual(back.skipped.last, SkippedStretch(from: 1.7e12, to: 1.75e12, what: .messages))
        XCTAssertEqual(back.endMs, 1.2e12)
        XCTAssertNil(back.stopMs)
    }
}
