import PDFKit
import XCTest
@testable import Unbubble

/// The statistics against a slow and simple way of counting the same thing: every number is
/// come to again by going through all the messages for it alone, with dates written out as text.
final class ChatStatisticsTests: XCTestCase {
    /// Always the same made-up chat for a seed.
    struct Dice {
        var state: UInt64
        mutating func roll(_ below: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(below))
        }
    }

    private static let lines = ["hello there friend", "see you at the station tomorrow", "ok", "pizza? pizza!", "that pizza place on station road", "\u{1F602}\u{1F602}", "love it \u{2764}\u{FE0F}", "\u{FFFC}", "",
                                "don't forget the umbrella", "10 4", "https://example.com/pizza/umbrella", "明日は東京", "Umbrella \u{1F44D}\u{1F3FD}", "two \u{FFFC}\u{FFFC} photos"]

    static func record(_ count: Int, seed: UInt64, start: TimeInterval = 1_700_000_000, labels: [String] = ["Alex Rivera", "Jo Park"], extra: [String: Int] = [:]) -> ExportRecord {
        var dice = Dice(state: seed), time = start, messages: [ExportedMessage] = []
        for _ in 0..<count {
            // Bursts, quiet hours, and now and then weeks of nothing.
            time += Double([1, 20, 90, 400, 4_000, 40_000, 90_000][min(6, dice.roll(9))] + dice.roll(60)) + (dice.roll(200) == 0 ? Double(dice.roll(40)) * 86_400 : 0)
            let isReaction = dice.roll(9) == 0, text = lines[dice.roll(lines.count)], label = dice.roll(40) == 0 && !extra.isEmpty ? extra.keys.sorted()[0] : labels[dice.roll(5) < 3 ? 0 : 1]
            messages.append(ExportedMessage(time: time.rounded(.down), stamp: "", label: label, text: isReaction ? "Loved “\(text)”" : text, kind: isReaction ? "Reaction" : "Message"))
        }
        var counts: [String: Int] = [:]
        for message in messages { counts[Sides.normalized(message.label), default: 0] += 1 }
        return ExportRecord(chat: "Alex Rivera", messages: messages, sides: Sides(labels: counts, names: ["Alex Rivera"], own: ["jo park"]), attachments: [:], unread: 0, capped: 0)
    }

    private func calendar(_ zone: String, firstWeekday: Int = 1) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        (calendar.timeZone, calendar.firstWeekday, calendar.locale) = (TimeZone(identifier: zone)!, firstWeekday, Locale(identifier: "en_US"))
        return calendar
    }

    /// Everything over again, one question at a time.
    private func check(_ record: ExportRecord, _ calendar: Calendar, _ name: String) throws {
        let found = try ChatStatistics(record, calendar: calendar), list = record.messages
        func written(_ format: String) -> (ExportedMessage) -> String {
            let format = Exporter.fixed(format, zone: calendar.timeZone)
            return { format.string(from: Date(timeIntervalSince1970: $0.time)) }
        }
        func split(_ messages: [ExportedMessage]) -> ChatStatistics.Split {
            .init(me: messages.filter { record.side(of: $0) == .me }.count, them: messages.filter { record.side(of: $0) == .them }.count, unknown: messages.filter { record.side(of: $0) == .unknown }.count)
        }
        let day = written("yyyy-MM-dd"), dayOf = list.map(day), dayFormat = Exporter.fixed("yyyy-MM-dd", zone: calendar.timeZone)
        XCTAssertEqual(found.messages, split(list), name)
        XCTAssertEqual(found.messages.total, list.count, name)
        XCTAssertEqual(found.reactions, split(list.filter(\.isReaction)), name)
        let shown = { (side: Sides.Side) in list.filter { record.side(of: $0) == side }.reduce(0) { $0 + $1.attachmentsShown } }
        XCTAssertEqual(found.attachments, .init(me: shown(.me), them: shown(.them), unknown: shown(.unknown)), name)

        // By hour and by day of the week.
        let hour = written("H"), hours = list.map { Int(hour($0))! }, weekday = written("e"), names = written("EEEE"), weekdays = list.map(names)
        for at in 0..<24 { XCTAssertEqual(found.hours[at], split(zip(list, hours).filter { $0.1 == at }.map(\.0)), "\(name), \(at) h") }
        let english = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        for at in 0..<7 { XCTAssertEqual(found.weekdays[at], split(zip(list, weekdays).filter { $0.1 == english[at] }.map(\.0)), "\(name), \(english[at])") }
        _ = weekday

        // By month, the empty ones too.
        let month = written("yyyy-MM"), monthOf = list.map(month), monthFormat = Exporter.fixed("yyyy-MM", zone: calendar.timeZone)
        XCTAssertEqual(found.months.filter { $0.messages.total > 0 }.map { monthFormat.string(from: $0.start) }, Set(monthOf).sorted(), name)
        for item in found.months { XCTAssertEqual(item.messages, split(zip(list, monthOf).filter { $0.1 == monthFormat.string(from: item.start) }.map(\.0)), name) }
        let ends = (monthOf.first!.split(separator: "-").map { Int($0)! }, monthOf.last!.split(separator: "-").map { Int($0)! })
        XCTAssertEqual(found.months.count, (ends.1[0] - ends.0[0]) * 12 + ends.1[1] - ends.0[1] + 1, name)

        // Days.
        let days = Set(dayOf).sorted()
        XCTAssertEqual(found.activeDays, days.count, name)
        var most = 0, busiest = ""
        for one in days { let count = dayOf.filter { $0 == one }.count; if count > most { (most, busiest) = (count, one) } }
        XCTAssertEqual(found.busiestDay?.count, most, name)
        XCTAssertEqual(found.busiestDay.map { dayFormat.string(from: $0.date) }, busiest, name)
        // Every date from the first to the last, written one after another at noon.
        var all: [String] = [], noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: Date(timeIntervalSince1970: list[0].time))!
        while all.last != days.last { all.append(dayFormat.string(from: noon)); noon = calendar.date(byAdding: .day, value: 1, to: noon)! }
        XCTAssertEqual(found.spanDays, all.count, name)
        var run = 0, longest = 0
        let has = Set(days)
        for one in all { run = has.contains(one) ? run + 1 : 0; longest = max(longest, run) }
        XCTAssertEqual(found.streak?.days, longest, name)

        // The longest silence.
        var silence = 0.0
        for index in list.indices.dropFirst() { silence = max(silence, list[index].time - list[index - 1].time) }
        XCTAssertEqual(found.silence?.length ?? 0, silence, name)

        // The first message of each day that isn't a reaction.
        let spoken = zip(list, dayOf).filter { !$0.0.isReaction }
        XCTAssertEqual(found.firsts, split(days.compactMap { one in spoken.first { $0.1 == one }?.0 }), name)

        // Answers.
        let words = list.filter { !$0.isReaction }
        for side in [Sides.Side.me, .them] {
            var waits: [Double] = []
            for index in words.indices.dropFirst() where record.side(of: words[index]) == side && record.side(of: words[index - 1]) == (side == .me ? .them : .me) && words[index].time - words[index - 1].time <= 86_400 {
                waits.append(words[index].time - words[index - 1].time)
            }
            waits.sort()
            XCTAssertEqual(found.replies[side]?.count, waits.isEmpty ? nil : waits.count, name)
            if !waits.isEmpty { XCTAssertEqual(found.replies[side]?.middle, (waits[(waits.count - 1) / 2] + waits[waits.count / 2]) / 2, name) }
        }

        // Words and emoji, of which this chat has only these.
        func count(_ word: String) -> Int { words.reduce(0) { sum, message in
            guard !message.text.contains("https") else { return sum }
            return sum + message.text.lowercased().split { !($0.isLetter || $0 == "'") }.filter { $0 == word }.count
        } }
        let telling = ["hello", "friend", "station", "pizza", "place", "road", "love", "forget", "umbrella", "photos"].map { ($0, count($0)) }.filter { $0.1 > 0 }
        let latin = found.topWords.filter { $0.text.allSatisfy(\.isASCII) }
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: latin.map { ($0.text, $0.count) }), Dictionary(uniqueKeysWithValues: telling), name)
        XCTAssertEqual(found.topWords.map(\.count), found.topWords.map(\.count).sorted(by: >), name)
        for emoji in ["\u{1F602}", "\u{2764}\u{FE0F}", "\u{1F44D}\u{1F3FD}"] {
            let slow = words.reduce(0) { $0 + $1.text.filter { String($0) == emoji }.count }
            XCTAssertEqual(found.topEmoji.first { $0.text == emoji }?.count ?? 0, slow, "\(name) \(emoji)")
        }
        XCTAssertLessThanOrEqual(found.topEmoji.count, 3, "digits are not emoji")

        // And the charts hold the same numbers.
        for chart in [SquareChart.hours(found), .weekdays(found), .months(found.months, calendar: calendar)] {
            XCTAssertEqual(chart.bars.reduce(0) { $0 + $1.count }, list.count, name)
            XCTAssertEqual(chart.peak.map { chart.bars[$0].count }, chart.bars.map(\.count).max(), name)
        }
    }

    func testEveryNumberIsTheSlowOne() throws {
        for (seed, zone) in [(1, "America/Chicago"), (2, "Europe/London"), (3, "Asia/Kathmandu"), (4, "Pacific/Apia"), (5, "UTC"), (6, "America/Sao_Paulo"), (7, "Australia/Lord_Howe")] as [(UInt64, String)] {
            // Brazil's clocks went on at midnight until 2019, so some days have no 0 o'clock.
            let start: TimeInterval = zone == "America/Sao_Paulo" ? 1_380_000_000 : 1_690_000_000 + Double(seed) * 1e6
            try check(Self.record(900, seed: seed, start: start, extra: ["Pat": 1]), calendar(zone, firstWeekday: Int(seed) % 7 + 1), zone)
        }
        try check(Self.record(1, seed: 9), calendar("UTC"), "one message")
    }

    func testAGapIsNotASilence() throws {
        var record = Self.record(300, seed: 11)
        let plain = try ChatStatistics(record, calendar: calendar("UTC")), silence = try XCTUnwrap(plain.silence)
        record.gaps = [.init(from: (silence.from.timeIntervalSince1970 + 5) * 1000, to: (silence.to.timeIntervalSince1970 - 5) * 1000)]
        let told = try ChatStatistics(record, calendar: calendar("UTC"))
        XCTAssertLessThan(try XCTUnwrap(told.silence).length, silence.length)
        XCTAssertTrue(told.hasGaps && !plain.hasGaps)
        XCTAssertTrue(told.method().contains { $0.contains("could not be read") })
    }

    func testAnEmptyChatHasNoNumbers() throws {
        let none = try ChatStatistics(ExportRecord(chat: "A", messages: [], sides: Sides(labels: [:], names: ["A"]), attachments: [:], unread: 0, capped: 0))
        XCTAssertEqual(none.messages.total, 0)
        XCTAssertNil(none.percents); XCTAssertNil(none.silence); XCTAssertNil(none.busiestDay)
        XCTAssertThrowsError(try StatisticsPage(statistics: none).picture(.tall))
    }

    // MARK: Charts

    /// A column is as high as its count, and what is under a finger is what is drawn there.
    func testAChartIsAsHighAsItsNumbers() {
        let chart = SquareChart([0, 1, 50, 100, 37].enumerated().map { .init(id: $0, label: "", name: "\($0)", count: $1) })
        let squares = chart.squares(in: .init(width: 300))
        for bar in chart.bars {
            let lit = squares.filter { $0.bar == bar.id && $0.level > 0 }.reduce(0) { $0 + $1.rect.height }, whole = squares.filter { $0.bar == 3 && $0.level > 0 }.reduce(0) { $0 + $1.rect.height }
            if bar.count == 0 { XCTAssertEqual(lit, 0) } else { XCTAssertEqual(lit / whole, max(CGFloat(bar.count) / 100, 0.01), accuracy: 0.02) }
        }
        for square in squares { XCTAssertEqual(chart.bar(at: CGPoint(x: square.rect.midX, y: square.rect.midY), in: .init(width: 300)), square.bar) }
        XCTAssertTrue(squares.allSatisfy { $0.rect.minX >= 0 && $0.rect.maxX <= 300 && $0.rect.minY >= 0 && $0.rect.maxY <= chart.height(in: .init(width: 300, labels: 0)) })
    }

    func testManyYearsAreRowsOfMonths() throws {
        let calendar = calendar("UTC"), start = calendar.date(from: DateComponents(year: 2015, month: 11, day: 3))!
        let months = (0..<130).map { ChatStatistics.Month(start: calendar.dateInterval(of: .month, for: calendar.date(byAdding: .month, value: $0, to: start)!)!.start, messages: .init(me: $0, them: 0, unknown: 0)) }
        let chart = SquareChart.months(months, calendar: calendar), squares = chart.squares(in: .init(width: 340))
        XCTAssertEqual(chart.rows.first, "2015"); XCTAssertEqual(chart.rows.last, "2026")
        XCTAssertEqual(squares.count, 130)
        XCTAssertEqual(squares[0].rect.minY, 0); XCTAssertEqual(squares[1].rect.minY, 0); XCTAssertGreaterThan(squares[2].rect.minY, 0, "January is a new row")
        for square in squares { XCTAssertEqual(chart.bar(at: CGPoint(x: square.rect.midX, y: square.rect.midY), in: .init(width: 340)), square.bar) }
        XCTAssertEqual(chart.height(in: .init(width: 900, most: 120)), 120, accuracy: 0.01, "as many years as there are, in the room there is")
        XCTAssertNil(chart.bar(at: CGPoint(x: 60, y: 2), in: .init(width: 340)), "nothing before November 2015")
        XCTAssertEqual(chart.labels(in: .init(width: 340)).filter { !$0.isLeading }.map(\.text).joined(), "JFMAMJJASOND")
    }

    // MARK: The picture and the page

    func testNobodyIsNamedUnlessAsked() throws {
        let statistics = try ChatStatistics(Self.record(4_000, seed: 21), calendar: calendar("America/Chicago"))
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for isNamed in [false, true] {
            let page = StatisticsPage(statistics: statistics, names: isNamed ? ("Jo Park", "Alex Rivera") : nil)
            for paper in ExportOptions.Paper.allCases {
                let url = folder.appending(path: "\(isNamed) \(paper).pdf")
                try page.pdf(to: url, paper: paper)
                let pdf = try XCTUnwrap(PDFDocument(url: url)), text = (pdf.string ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
                XCTAssertEqual(pdf.pageCount, 1)
                XCTAssertTrue(text.contains("4,000"), text)
                XCTAssertEqual(text.contains("Alex Rivera"), isNamed); XCTAssertEqual(text.contains("Jo Park"), isNamed)
                XCTAssertEqual(text.contains("umbrella"), isNamed, "words can be names")
                XCTAssertTrue(text.contains("How this was counted")); XCTAssertTrue(text.contains("does not say who sent"))
            }
            XCTAssertEqual(try Exporter.$place.withValue(folder) { try page.file().url.lastPathComponent }.contains("Alex"), isNamed)
        }
        for shape in StatisticsPage.Shape.allCases {
            let image = try XCTUnwrap(UIImage(data: StatisticsPage(statistics: statistics).picture(shape)))
            XCTAssertEqual(image.size, shape.size)
            XCTAssertNotEqual(try StatisticsPage(statistics: statistics).picture(shape), try StatisticsPage(statistics: statistics, names: ("Jo Park", "Alex Rivera")).picture(shape))
        }
    }

    func testWordsInManyLanguages() {
        var counter = WordCounter()
        XCTAssertEqual(counter.add("Don’t forget the umbrella, don't"), 5)
        XCTAssertGreaterThanOrEqual(counter.add("明日は東京に行きます"), 4)
        XCTAssertEqual(counter.add("https://example.com/umbrella"), 0)
        XCTAssertEqual(counter.add("1 2 3 # *"), 3, "digits are words and not emoji")
        XCTAssertTrue(counter.topEmoji(9).isEmpty)
        XCTAssertEqual(counter.topWords(50).first { $0.text == "umbrella" }?.count, 1)
        XCTAssertNil(counter.topWords(50).first { $0.text == "don't" })
        XCTAssertNotNil(counter.topWords(50).first { $0.text == "東京" })
    }
}
