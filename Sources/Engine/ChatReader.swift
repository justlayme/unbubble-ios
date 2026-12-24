import Foundation
import Observation

/// The open chat as it is read on the screen: what each row says, where the reader is, and how
/// they get from one place to another. A chat can have hundreds of thousands of messages, so
/// rows are made for the stretch that is looked at, and let go of again. It changes nothing: a
/// bookmark or a redaction is made by the engine, and comes back here with the marks.
@Observable
@MainActor
final class ChatReader {
    /// One message, with everything its bubble needs, so drawing it looks nothing up.
    struct Row: Identifiable, Sendable, Equatable {
        /// Its place in the chat, which doesn't change while the chat is open.
        let id: Int
        let message: ExportedMessage
        let ref: Marks.Message
        let side: Sides.Side
        let sender: String
        /// Set on the first message of a day.
        let day: Date?
        /// The first of several in a row by one person, and the last: only these have the name, or the tail.
        let begins: Bool
        let ends: Bool
        let files: [SavedAttachment]
        var bookmark: Marks.Bookmark?
        /// Left out of files: all of it, some of its words, or some of its photos.
        var isGone = false
        var struck: [Range<String.Index>] = []
        var filesGone: Set<String> = []

        var date: Date { Date(timeIntervalSince1970: message.time) }
        /// Its words without the marks iOS leaves where a photo was.
        var text: String { message.text.replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines) }
        /// Photos it shows that were not saved here.
        var absent: Int { max(0, message.attachmentsShown - files.count) }

        static func == (a: Row, b: Row) -> Bool {
            a.id == b.id && a.ref == b.ref && a.sender == b.sender && a.day == b.day && a.begins == b.begins && a.ends == b.ends && a.files.map(\.id) == b.files.map(\.id)
                && a.bookmark == b.bookmark && a.isGone == b.isGone && a.struck == b.struck && a.filesGone == b.filesGone
        }
    }

    /// What was found in this chat, gone through one at a time.
    struct Find: Sendable {
        var query: SearchIndex.Query
        /// Newest first, as they are found.
        var results: SearchIndex.Results
        /// The one that is shown, counted from the newest.
        var at: Int
        /// As people count them: the first is the oldest.
        var number: Int { results.total - at }
        var hasEarlier: Bool { at + 1 < results.total }
        var hasLater: Bool { at > 0 }
    }

    private(set) var record: ExportRecord?
    private(set) var days: ChatDays?
    /// Goes up when what the rows say has changed, and reading a row looks at it.
    private(set) var version = 0
    private(set) var find: Find?
    /// Where the page is to go next. The page takes it and sets it back.
    var goal: Int?
    /// The one that was jumped to, to stand out for a moment.
    private(set) var landed: Int?
    /// The day that is at the top of the page.
    private(set) var dayInSight: ChatDays.Day?
    /// The marked messages' places, oldest first.
    private(set) var marked: [Marked] = []

    /// Where the reader is, for the next bookmark from here.
    @ObservationIgnored private var spot = 0

    struct Marked: Identifiable, Sendable, Equatable {
        let index: Int
        let bookmark: Marks.Bookmark
        var id: String { bookmark.id }
    }

    @ObservationIgnored private var shown = Shown([])
    @ObservationIgnored private var bookmarks: [Marks.Message: Marks.Bookmark] = [:]
    @ObservationIgnored private var names: [String: String] = [:]
    /// Rows by the part of the chat they are in, and the parts in the order they were asked for.
    @ObservationIgnored private var parts: [Int: [Row]] = [:]
    @ObservationIgnored private var order: [Int] = []

    /// How many rows are made at a time, and how many such parts are kept.
    static let part = 100, most = 6
    /// How many rows there are now, for the tests.
    var kept: Int { parts.values.reduce(0) { $0 + $1.count } }

    var count: Int { record?.messages.count ?? 0 }

    // MARK: Opening

    /// The days are worked out off the main thread: a long chat has thousands.
    func open(_ record: ExportRecord, marks: Marks, at message: Marks.Message? = nil, calendar: Calendar = .current) async {
        let days = await Task.detached(priority: .userInitiated) { ChatDays(record.messages, calendar: calendar) }.value
        (self.record, self.days, names) = (record, days, [:])
        (goal, landed, dayInSight, find, spot) = (nil, nil, nil, nil, 0)
        take(marks)
        jump(to: message.flatMap(place) ?? record.messages.count - 1, marksIt: message != nil)
    }

    /// The marks as they are now, after one was changed.
    func take(_ marks: Marks) {
        shown = Shown(marks.redactions)
        bookmarks = Dictionary(marks.bookmarks.map { ($0.message, $0) }, uniquingKeysWith: { a, _ in a })
        marked = bookmarks.compactMap { ref, bookmark in place(of: ref).map { Marked(index: $0, bookmark: bookmark) } }.sorted { $0.index < $1.index }
        (parts, order) = ([:], [])
        version += 1
    }

    // MARK: Rows

    /// The row of one message, made with those around it when it isn't here yet.
    func row(_ index: Int) -> Row? {
        _ = version
        guard (0..<count).contains(index) else { return nil }
        let part = index / Self.part
        if let rows = parts[part] {
            if order.last != part { order.removeAll { $0 == part }; order.append(part) }
            return rows[index - part * Self.part]
        }
        let rows = made(part * Self.part..<min(count, (part + 1) * Self.part))
        parts[part] = rows
        order.append(part)
        if order.count > Self.most { parts[order.removeFirst()] = nil }
        return rows[index - part * Self.part]
    }

    private func made(_ range: Range<Int>) -> [Row] {
        guard let record else { return [] }
        let refs = Self.refs(record.messages, in: range)
        return range.map { index in
            let message = record.messages[index], ref = refs[index - range.lowerBound], day = days?.day(of: index), isFirst = day?.first == index
            var row = Row(id: index, message: message, ref: ref, side: record.side(of: message), sender: name(message), day: isFirst ? day?.start : nil,
                          begins: isFirst || !Self.follows(message, index > 0 ? record.messages[index - 1] : nil),
                          ends: index + 1 >= record.messages.count || !Self.follows(record.messages[index + 1], message) || day?.range.upperBound == index + 1,
                          files: record.attachments[index] ?? [])
            row.bookmark = bookmarks[ref]
            row.isGone = shown.messages.contains(ref)
            if !row.isGone { row.struck = shown.ranges(in: message.text, ref) }
            row.filesGone = shown.files.isEmpty ? [] : Set(row.files.map(\.id).filter(shown.files.contains))
            return row
        }
    }

    /// By the same person, and soon after.
    private static func follows(_ message: ExportedMessage, _ before: ExportedMessage?) -> Bool {
        guard let before else { return false }
        return before.label == message.label && message.time - before.time < 600
    }

    /// Whoever sent it, as the screen calls them.
    func name(_ message: ExportedMessage) -> String {
        if let known = names[message.label] { return known }
        guard let record else { return "" }
        var options = ExportOptions()
        options.usesOwnNames = true
        let name = record.side(of: message) == .me ? "You" : record.ownName(message.label, options) ?? record.sender(of: message)
        names[message.label] = name
        return name
    }

    // MARK: Places

    /// What the marks call the messages of a stretch. A message has its turn among equals of the
    /// same moment, so those before it in that moment are counted too, and nothing else is.
    nonisolated static func refs(_ messages: [ExportedMessage], in range: Range<Int>) -> [Marks.Message] {
        guard !range.isEmpty else { return [] }
        var from = range.lowerBound
        while from > 0, messages[from - 1].time == messages[range.lowerBound].time { from -= 1 }
        var turns: [String: Int] = [:], refs: [Marks.Message] = []
        for index in from..<range.upperBound {
            if index > from, messages[index].time != messages[index - 1].time { turns = [:] }
            let key = Marks.key(messages[index]), turn = turns[key, default: 0] + 1
            turns[key] = turn
            if index >= range.lowerBound { refs.append(.init(id: turn == 1 ? key : "\(key).\(turn)", time: messages[index].time)) }
        }
        return refs
    }

    /// Where a marked or a found message is, by halving to its moment.
    func place(of ref: Marks.Message) -> Int? {
        guard let messages = record?.messages else { return nil }
        var low = 0, high = messages.count
        while low < high {
            let middle = (low + high) / 2
            if messages[middle].time < ref.time { low = middle + 1 } else { high = middle }
        }
        var end = low
        while end < messages.count, messages[end].time == ref.time { end += 1 }
        return Self.refs(messages, in: low..<end).firstIndex { $0.id == ref.id }.map { low + $0 }
    }

    /// Puts a message on the page, wherever in the chat it is.
    func jump(to index: Int, marksIt: Bool = true) {
        guard count > 0 else { return }
        let index = min(max(0, index), count - 1)
        (goal, landed, dayInSight, spot) = (index, marksIt ? index : nil, days?.day(of: index), index)
    }

    func jump(to date: Date) { if let day = days?.nearest(to: date) { jump(to: day.first) } }

    /// The next or last bookmark from a message, or from where the reader is.
    func bookmark(after index: Int? = nil) -> Int? { marked.first { $0.index > index ?? spot }?.index }
    func bookmark(before index: Int? = nil) -> Int? { marked.last { $0.index < index ?? spot }?.index }

    func settle() { landed = nil }

    /// The message that is at the top of the page now. Moved there by hand, it is also where the
    /// reader is; after a jump that is the message jumped to, which is further down.
    func see(_ first: Int, byHand: Bool = true) {
        if byHand { spot = first }
        let day = days?.day(of: first)
        if day != dayInSight { dayInSight = day }
    }

    // MARK: Finding

    /// Takes up a search at one of its results. False when that one isn't in the chat: it was
    /// set to be sent later, and has not been.
    @discardableResult
    func begin(_ query: SearchIndex.Query, _ results: SearchIndex.Results, at: Int) -> Bool {
        guard results.hits.indices.contains(at), let place = place(ofHit: at, in: results) else { return false }
        find = Find(query: query, results: results, at: at)
        jump(to: place)
        return true
    }

    /// The one before or after in the chat. `more` fetches the next page of results, when what
    /// is wanted is past those that are here.
    func go(earlier: Bool, more: (SearchIndex.Query, SearchIndex.Place) async -> SearchIndex.Results) async {
        guard var next = find else { return }
        let query = next.query
        while true {
            let at = next.at + (earlier ? 1 : -1)
            guard at >= 0, at < next.results.total else { return }
            // The last one here may have a twin on the next page, which tells which of the two it is.
            if at >= next.results.hits.count - 1, let from = next.results.next {
                let found = await more(query, from)
                guard find?.query == query else { return }
                next.results.hits += found.hits
                next.results.next = found.hits.isEmpty ? nil : found.next
            }
            guard at < next.results.hits.count else { return }
            next.at = at
            // One that waits to be sent has no place here, and is passed over.
            if let place = place(ofHit: at, in: next.results) {
                find = next
                return jump(to: place)
            }
        }
    }

    func endFind() { find = nil }

    /// Two that are alike in every way, sent in one second, are found twice and are two places.
    private func place(ofHit at: Int, in results: SearchIndex.Results) -> Int? {
        let hit = results.hits[at], key = Marks.key(hit.message)
        let turn = results.hits[at...].dropFirst().prefix { $0.message.time == hit.message.time }.count { Marks.key($0.message) == key } + 1
        return place(of: .init(id: turn == 1 ? key : "\(key).\(turn)", time: hit.message.time)) ?? place(of: .init(id: key, time: hit.message.time))
    }
}

/// The redactions, sorted by what a row has to know.
struct Shown {
    private(set) var messages: Set<Marks.Message> = []
    private(set) var files: Set<String> = []
    private var everywhere: [TextFold.Phrase] = []
    private var within: [Marks.Message: [TextFold.Phrase]] = [:]

    init(_ redactions: [Marks.Redaction]) {
        for redaction in redactions {
            switch redaction.what {
            case .message(let message): messages.insert(message)
            case .file(let id): files.insert(id)
            case .phrase(let words, in: nil): everywhere.append(.init(words))
            case .phrase(let words, in: let message?): within[message, default: []].append(.init(words))
            }
        }
    }

    func ranges(in text: String, _ ref: Marks.Message?) -> [Range<String.Index>] {
        let phrases = everywhere + (ref.flatMap { within[$0] } ?? [])
        guard !phrases.isEmpty, !text.isEmpty else { return [] }
        let mapped = TextFold.Mapped(text)
        return TextFold.merged(phrases.flatMap { TextFold.ranges(of: $0, in: mapped) })
    }
}

/// What the app knows of one message, and how it knows it, as rows to read.
struct MessageDetails: Equatable, Sendable {
    struct Row: Equatable, Identifiable, Sendable {
        let title: String
        let value: String
        var id: String { title }
    }

    let rows: [Row]

    init(_ record: ExportRecord, at index: Int, name: String, zone: TimeZone = .current) {
        let message = record.messages[index], side = record.side(of: message), basis = side == .unknown ? Sides.Basis.unknown : record.sides.basis(of: message.label)
        let date = DateFormatter()
        (date.dateStyle, date.timeStyle, date.timeZone) = (.full, .medium, zone)
        var rows = [Row(title: "Sent", value: "\(date.string(from: Date(timeIntervalSince1970: message.time))) (\(zone.identifier))")]
        rows.append(Row(title: "Date as given", value: message.stamp.isEmpty ? "None" : message.stamp))
        rows.append(Row(title: "Side", value: side == .me ? "Yours" : side == .them ? "\(name)'s" : "Not known"))
        rows.append(Row(title: "How that is known", value: Self.why(side, basis, isShared: record.isShared(message))))
        let label = message.label.trimmingCharacters(in: .whitespacesAndNewlines)
        rows.append(Row(title: "Sender as given", value: message.label == Sides.noSender ? "No message came with this photo or file" : label.isEmpty ? "Blank" : label))
        rows.append(Row(title: "Type as given", value: message.kind.isEmpty ? "None" : message.kind))
        rows.append(Row(title: "Number", value: "\(record.number(index).formatted()) of \(record.messages.count.formatted()) in this chat, as far as it has been read"))
        let files = record.attachments[index] ?? []
        for (place, file) in files.enumerated() {
            rows.append(Row(title: files.count == 1 ? "File" : "File \(place + 1)", value: "\(file.givenName ?? file.file), \(StorageUse.words(file.bytes))"))
        }
        let absent = max(0, message.attachmentsShown - files.count)
        if absent > 0 { rows.append(Row(title: "Not saved here", value: absent == 1 ? "1 photo or file" : "\(absent.formatted()) photos or files")) }
        self.rows = rows
    }

    static func why(_ side: Sides.Side, _ basis: Sides.Basis, isShared: Bool) -> String {
        if isShared { return "\(deviceName) puts the same name on both people's messages, so it does not say who sent this one." }
        switch basis {
        case .contact: return "The conversation goes by the name on it."
        case .picked: return "You said which name is yours."
        case .inferred: return "Worked out from the other names and chats. \(deviceName) does not say it."
        case .unknown: return "\(deviceName) does not say who sent it, and nothing else tells."
        }
    }
}
