import Foundation
import NaturalLanguage

/// What a chat comes to in numbers, counted on this phone. Every count is of the messages the
/// record holds and nothing is estimated. Reactions are messages here, as everywhere in the
/// app, but nobody opens a day, answers or says a word with one.
struct ChatStatistics: Sendable, Equatable {
    /// One count for each side. Whoever can't be told apart is never put on either.
    struct Split: Sendable, Equatable {
        var me = 0, them = 0, unknown = 0
        var total: Int { me + them + unknown }

        mutating func add(_ side: Sides.Side) { add(1, side) }
        mutating func add(_ count: Int, _ side: Sides.Side) {
            switch side {
            case .me: me += count
            case .them: them += count
            case .unknown: unknown += count
            }
        }

        subscript(_ side: Sides.Side) -> Int { side == .me ? me : side == .them ? them : unknown }
    }

    struct Month: Sendable, Equatable, Identifiable {
        let start: Date
        var messages = Split()
        var id: Date { start }
    }

    struct Tally: Sendable, Equatable, Identifiable {
        let text: String
        let count: Int
        var id: String { text }
    }

    struct Stretch: Sendable, Equatable {
        let from: Date
        let to: Date
        var length: TimeInterval { to.timeIntervalSince(from) }
    }

    /// How long somebody took to write back, in the middle case, of `count` answers.
    struct Reply: Sendable, Equatable {
        let middle: TimeInterval
        let count: Int
    }

    private(set) var messages = Split()
    private(set) var reactions = Split()
    /// Photos and files the messages show a place for, saved or not.
    private(set) var attachments = Split()
    private(set) var words = Split()
    private(set) var first: Date?
    private(set) var last: Date?
    /// Days with a message on them, and days from the first to the last.
    private(set) var activeDays = 0
    private(set) var spanDays = 0
    private(set) var busiestDay: (date: Date, count: Int)?
    /// The most days in a row with a message on each.
    private(set) var streak: (days: Int, from: Date, to: Date)?
    /// Every month from the first message to the last.
    private(set) var months: [Month] = []
    /// Sunday first, and from midnight on.
    private(set) var weekdays = [Split](repeating: Split(), count: 7)
    private(set) var hours = [Split](repeating: Split(), count: 24)
    /// The longest time between two messages, when it isn't one that could not be read.
    private(set) var silence: Stretch?
    /// Who sent the first message of each day.
    private(set) var firsts = Split()
    private(set) var replies: [Sides.Side: Reply] = [:]
    private(set) var topWords: [Tally] = []
    private(set) var topEmoji: [Tally] = []
    /// Messages with something left out of them, none of whose words are counted.
    private(set) var unread = 0
    /// Parts of the chat that could not be read or were skipped, which these numbers know nothing of.
    private(set) var hasGaps = false
    let calendar: Calendar

    static let mostWords = 20, mostEmoji = 12
    /// An answer later than this is a new conversation, and not a slow reply.
    static let slowest: TimeInterval = 86_400

    static func == (a: ChatStatistics, b: ChatStatistics) -> Bool {
        a.messages == b.messages && a.reactions == b.reactions && a.attachments == b.attachments && a.words == b.words && a.first == b.first && a.last == b.last
            && a.activeDays == b.activeDays && a.spanDays == b.spanDays && a.months == b.months && a.weekdays == b.weekdays && a.hours == b.hours && a.silence == b.silence
            && a.firsts == b.firsts && a.replies == b.replies && a.topWords == b.topWords && a.topEmoji == b.topEmoji && a.unread == b.unread
    }

    /// Goes over the messages once. Call it off the main thread; it stops when its task is cancelled.
    init(_ record: ExportRecord, calendar: Calendar = ChatStatistics.usualCalendar) throws {
        self.calendar = calendar
        let list = record.messages
        first = list.first.map { Date(timeIntervalSince1970: $0.time) }
        last = list.last.map { Date(timeIntervalSince1970: $0.time) }
        let holes = record.gaps.map { ($0.from / 1000, $0.to / 1000) } + record.skipped.filter { $0.what == .messages }.map { ($0.from / 1000, $0.to / 1000) }
        hasGaps = !holes.isEmpty || record.unread > 0 || record.capped > 0

        let days = ChatDays(list, calendar: calendar)
        activeDays = days.days.count
        if let first, let last {
            spanDays = (calendar.dateComponents([.day], from: calendar.startOfDay(for: first), to: calendar.startOfDay(for: last)).day ?? 0) + 1
        }
        busiestDay = days.days.reduce(nil as ChatDays.Day?) { best, day in best.map { day.count > $0.count } ?? true ? day : best }.map { ($0.start, $0.count) }
        streak = Self.streak(days.days, calendar)

        var hourEnd = -TimeInterval.infinity, hour = 0
        var before: TimeInterval?, longest: (from: TimeInterval, to: TimeInterval)?
        var asked: (side: Sides.Side, time: TimeInterval)?, waits: [Sides.Side: [TimeInterval]] = [:]
        var sides: [String: Sides.Side] = [:], counter = WordCounter()
        for day in days.days {
            try Task.checkCancellation()
            let weekday = calendar.component(.weekday, from: day.start) - 1
            var isOpened = false, ofDay = Split()
            for index in day.range {
                let message = list[index], time = message.time
                let side = sides[message.label] ?? { let side = record.side(of: message); sides[message.label] = side; return side }()
                ofDay.add(side)
                if time >= hourEnd {
                    let date = Date(timeIntervalSince1970: time)
                    hour = calendar.component(.hour, from: date)
                    hourEnd = (calendar.dateInterval(of: .hour, for: date)?.end ?? date).timeIntervalSince1970
                }
                hours[hour].add(side)
                if let before, time - before > (longest.map { $0.to - $0.from } ?? 0), !holes.contains(where: { $0.1 > before && $0.0 < time }) { longest = (before, time) }
                before = time
                attachments.add(message.attachmentsShown, side)
                guard !message.isReaction else { reactions.add(side); continue }
                if !isOpened { firsts.add(side); isOpened = true }
                if let last = asked, last.side != side {
                    if last.side != .unknown, side != .unknown, time - last.time <= Self.slowest { waits[side, default: []].append(time - last.time) }
                }
                // From their last message on: that is the one that is answered.
                asked = (side, time)
                if message.redacted.isAny { unread += 1 } else if !message.text.isEmpty { words.add(counter.add(message.text), side) }
            }
            messages.me += ofDay.me; messages.them += ofDay.them; messages.unknown += ofDay.unknown
            weekdays[weekday].me += ofDay.me; weekdays[weekday].them += ofDay.them; weekdays[weekday].unknown += ofDay.unknown
            addMonth(of: day.start, ofDay)
        }
        silence = longest.map { Stretch(from: Date(timeIntervalSince1970: $0.from), to: Date(timeIntervalSince1970: $0.to)) }
        replies = waits.mapValues { waits in
            let sorted = waits.sorted(), half = sorted.count / 2
            return Reply(middle: sorted.count % 2 == 1 ? sorted[half] : (sorted[half - 1] + sorted[half]) / 2, count: sorted.count)
        }
        (topWords, topEmoji) = (counter.topWords(Self.mostWords), counter.topEmoji(Self.mostEmoji))
    }

    /// Months and years as messages are dated, whatever calendar the phone is set to, with the
    /// week beginning where the reader's does.
    static var usualCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        (calendar.timeZone, calendar.locale, calendar.firstWeekday) = (.current, .current, Calendar.current.firstWeekday)
        return calendar
    }

    private mutating func addMonth(of day: Date, _ count: Split) {
        guard let start = calendar.dateInterval(of: .month, for: day)?.start else { return }
        // The quiet months in between are shown as what they are.
        while let last = months.last?.start, last < start, let next = calendar.date(byAdding: .month, value: 1, to: last), next < start { months.append(Month(start: next)) }
        if months.last?.start != start { months.append(Month(start: start)) }
        months[months.count - 1].messages.me += count.me
        months[months.count - 1].messages.them += count.them
        months[months.count - 1].messages.unknown += count.unknown
    }

    private static func streak(_ days: [ChatDays.Day], _ calendar: Calendar) -> (days: Int, from: Date, to: Date)? {
        var best: (days: Int, from: Date, to: Date)?, run: (days: Int, from: Date, to: Date)?
        for day in days {
            // Noon to noon: a day has 23 hours, or 25, twice a year.
            if let now = run, let next = calendar.date(byAdding: .day, value: 1, to: now.to), calendar.isDate(next, inSameDayAs: day.start) { run = (now.days + 1, now.from, day.start) }
            else { run = (1, day.start, day.start) }
            if let now = run, now.days > best?.days ?? 0 { best = now }
        }
        return best
    }

    // MARK: In words

    /// "3 days, 4 hours", as long as it needs to be and no longer.
    static func words(_ length: TimeInterval) -> String {
        let format = DateComponentsFormatter()
        (format.unitsStyle, format.maximumUnitCount) = (.full, 2)
        format.allowedUnits = length < 60 ? [.second] : length < 86_400 ? [.hour, .minute] : [.day, .hour]
        return format.string(from: length) ?? ""
    }

    /// The share of the messages somebody sent, of those whose sender is known.
    func share(_ side: Sides.Side) -> Double? {
        let known = messages.me + messages.them
        return known == 0 || side == .unknown ? nil : Double(messages[side]) / Double(known)
    }

    /// Two shares that come to 100 when they are read out together.
    var percents: (me: Int, them: Int)? {
        share(.me).map { let me = Int(($0 * 100).rounded()); return (me, 100 - me) }
    }

    var weekdayNames: [String] { calendar.weekdaySymbols }
    /// The days of the week in the order the reader's calendar has them.
    var weekOrder: [Int] { (0..<7).map { ($0 + calendar.firstWeekday - 1) % 7 } }

    /// "3 PM" or "15", as the phone is set to.
    func hourName(_ hour: Int) -> String {
        let format = DateFormatter()
        (format.locale, format.timeZone) = (.current, TimeZone(identifier: "GMT")!)
        format.setLocalizedDateFormatFromTemplate("j")
        return format.string(from: Date(timeIntervalSince1970: Double(hour) * 3_600))
    }

    /// How these numbers were come to, for whoever wants to check them.
    func method(isRedacted: Bool = false) -> [String] {
        var lines = ["Counted on this \(deviceName) from the messages in Unbubble, in the time zone \(calendar.timeZone.identifier)."]
        lines.append("\(deviceName) does not say who sent a message. Unbubble works it out from the names, or the person exporting said so.")
        lines.append("Reactions count as messages. They do not count as the first message of a day, as an answer, or as words.")
        lines.append("Answers are timed from the other person's last message, and left out when they took more than a day.")
        if !topWords.isEmpty { lines.append("The words list leaves out words of up to three letters and the most common English ones.") }
        if hasGaps { lines.append("Some of this chat was skipped or could not be read. That part is in none of these numbers, and is not counted as silence.") }
        if unread > 0 { lines.append("Words of \(unread == 1 ? "1 message" : "\(unread.formatted()) messages") with something redacted are not counted.") }
        return lines
    }
}

/// Counts words as a reader would tell them apart, in any language, and emoji.
struct WordCounter {
    private var words: [String: Int] = [:]
    private var emoji: [String: Int] = [:]
    private let tokenizer = NLTokenizer(unit: .word)

    /// Adds a message, and says how many words it has. A web address is none of them.
    mutating func add(_ message: String) -> Int {
        var text = message
        if message.utf8.contains(0x3A) || message.utf8.contains(0x2E) {
            for link in PDFText.links(in: message).reversed() { if let range = Range(link.range, in: text) { text.replaceSubrange(range, with: " ") } }
        }
        var count = 0
        tokenizer.string = text
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, attributes in
            // What it calls a word can be a bare number or an emoji.
            guard !attributes.contains(.emoji), !attributes.contains(.symbolic) else { return true }
            let word = text[range]
            guard word.contains(where: { $0.isLetter || $0.isNumber }) else { return true }
            count += 1
            let plain = Self.plain(word)
            if Self.isTelling(plain) { words[plain, default: 0] += 1 }
            return true
        }
        if message.utf8.contains(where: { $0 >= 0x80 }) {
            for character in message where Self.isEmoji(character) { emoji[String(character), default: 0] += 1 }
        }
        return count
    }

    static func plain(_ word: some StringProtocol) -> String {
        word.lowercased().precomposedStringWithCanonicalMapping.replacingOccurrences(of: "\u{2019}", with: "'")
    }

    /// Worth a place on the list: not the little words every sentence has.
    static func isTelling(_ word: String) -> Bool {
        guard let first = word.unicodeScalars.first, !word.allSatisfy(\.isNumber), !common.contains(word) else { return false }
        // Chinese, Japanese and Korean say in two letters what others say in six.
        let isDense = (0x3040...0x30FF).contains(first.value) || (0x3400...0x9FFF).contains(first.value) || (0xAC00...0xD7A3).contains(first.value)
        return word.count >= (isDense ? 2 : 4)
    }

    static func isEmoji(_ character: Character) -> Bool {
        let scalars = character.unicodeScalars
        guard let first = scalars.first, first.properties.isEmoji else { return false }
        return first.properties.isEmojiPresentation || scalars.contains { $0.value == 0xFE0F || $0.value == 0x20E3 } || (first.value > 0xFF && scalars.count > 1)
    }

    /// The most used first, and in one order whenever it is counted.
    private static func top(_ counts: [String: Int], _ most: Int) -> [ChatStatistics.Tally] {
        counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(most).map { .init(text: $0.key, count: $0.value) }
    }

    func topWords(_ most: Int) -> [ChatStatistics.Tally] { Self.top(words, most) }
    func topEmoji(_ most: Int) -> [ChatStatistics.Tally] { Self.top(emoji, most) }

    private static let common: Set<String> = Set("""
    about after again all also am and any are aren't around back because been before being both but came can can't cannot come could couldn't did didn't does doesn't doing don't \
    done down each even ever every for from get getting give goes going gone gonna good got had has hasn't have haven't having he'd he'll he's her here here's hers him his how how's \
    i'd i'll i'm i've into isn't it'd it'll it's its just know let let's like little look made make many maybe might more most much must need never not now off okay once one only other \
    our out over own really said same say see she she'd she'll she's should shouldn't since some something still such sure take tell than thank thanks that that'll that's their them then there \
    there's these they they'd they'll they're they've thing things think this those though thought through time today told tomorrow tonight too until upon very want wanna wants was wasn't \
    well went were weren't what what's when when's where where's which while who who's will with without won't would wouldn't yeah yes yesterday yet you you'd you'll you're you've your yours
    """.split(whereSeparator: \.isWhitespace).map(String.init))
}
