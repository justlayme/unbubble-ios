import Foundation

/// Everything a file is made from: the messages with their numbers, who sent them and how
/// that is known, the people, what is missing, and how the reader wants it made. Every
/// exporter reads this and nothing else, so no two files can tell the same chat differently.
final class ExportDocument: Sendable {
    let options: ExportOptions
    let zone: TimeZone
    /// The messages chosen, with what iPhone gave and could not give.
    let record: ExportRecord
    /// How the export was made, oldest first. Empty when it isn't asked for.
    let log: [ExportLog.Entry]
    /// The app and phone making this file, which need not be the ones that read the chat.
    let maker: ExportLog.Versions?
    /// What was measured of the same chat before, when somebody keeps it.
    let measurements: Measurements?
    let people: [Person]
    let counts: Counts
    private let voices: [String: Voice]
    private let waiting: ExportedMessage.Unsent
    /// What Messages calls the chat, when the file goes by the reader's name for it.
    let chatInMessages: String?

    /// What a sender label comes to. The same for every message that carries it.
    private struct Voice: Sendable {
        let side: Sides.Side
        let basis: Sides.Basis
        let sender: String
        /// The name from Messages, where `sender` is one the reader gave.
        let phoneSender: String
        let isShared: Bool
        var details: [PersonDetail]
    }

    struct Counts: Sendable, Equatable {
        /// Of the messages that went out. Reactions are messages here too.
        var sent = 0, received = 0, unknown = 0
        var reactions = 0, stickers = 0
        /// In this file, though they had not been sent when the chat was read.
        var scheduled = 0
        /// Photos and files the messages show a place for, and those of them that aren't here.
        var attachmentsShown = 0, attachmentsWithout = 0
        var attachments = 0
        var byBasis: [Sides.Basis: Int] = [:]
        /// Messages left out whole, passages taken out of others, and photos and files.
        var redactedMessages = 0, redactedPassages = 0, redactedFiles = 0
        var redacted: Int { redactedMessages + redactedPassages + redactedFiles }
    }

    struct Person: Sendable, Equatable {
        /// As every file writes them.
        let name: String
        let side: Sides.Side
        /// Each name iPhone put on their messages, busiest first; "" is a message with none.
        var given: [Given]
        var details: [PersonDetail]
        var messages: Int

        struct Given: Sendable, Equatable {
            let label: String
            var messages: Int
            let basis: Sides.Basis
        }
    }

    init(_ whole: ExportRecord, options: ExportOptions = ExportOptions(), log: [ExportLog.Entry] = [], maker: ExportLog.Versions? = nil,
         measurements: Measurements? = nil) {
        var options = options.format == .package ? options.forPackage : options
        if let redactor = whole.redactor { options = redactor.strike(options) }
        // Numbers that jump say where something was left out, on every page of it.
        if whole.taken != nil { options.numbering = .wholeChat }
        self.options = options
        self.log = whole.redactor?.strike(log) ?? log
        self.maker = maker
        self.measurements = measurements
        let zone = options.zone
        self.zone = zone
        var record = whole
        if let days = options.days?.dates(in: zone) {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            record = record.within(from: days.from, to: days.to, calendar: calendar)
        }
        if options.includesScheduled { record = record.withScheduled() }
        if options.attachments == .left { record.attachments = [:] }
        let waiting = record.waiting
        self.waiting = waiting

        var tallies: [String: Int] = [:]
        var counts = Counts()
        let hasScheduled = options.includesScheduled && !whole.scheduled.isEmpty
        for (index, message) in record.messages.enumerated() {
            tallies[message.label, default: 0] += 1
            if message.redacted.isAny {
                counts.redactedMessages += Int(message.redacted.messages)
                counts.redactedPassages += Int(message.redacted.passages)
                counts.redactedFiles += Int(message.redacted.files)
            }
            if hasScheduled, message.isPending(waiting) { counts.scheduled += 1 }
            switch message.type {
            case .reaction: counts.reactions += 1
            case .sticker: counts.stickers += 1
            default: break
            }
            counts.attachmentsShown += message.attachmentsShown
            counts.attachmentsWithout += max(0, message.attachmentsShown - (record.attachments[index]?.count ?? 0))
        }
        counts.attachments = record.attachmentCount

        // One entry for each name iPhone gave, worked out once however long the chat is.
        var voices: [String: Voice] = [:]
        var people: [Person] = []
        var owner: [String: Int] = [:]
        let handles = (record.names + [record.chat]).filter { Sides.isHandle(Sides.normalized($0)) }
        // One name for each side, however many labels it has: the one the reader gave its busiest.
        var names: [Sides.Side: String] = [:]
        if options.usesOwnNames, !record.ownNames.isEmpty {
            for (label, _) in tallies.sorted(by: { ($0.value, $1.key) > ($1.value, $0.key) }) {
                let side = record.side(of: ExportedMessage(time: 0, stamp: "", label: label, text: "", kind: ""))
                if side != .unknown, names[side] == nil, let name = record.ownName(label, options) { names[side] = name }
            }
        }
        for (label, messages) in tallies.sorted(by: { ($0.value, $1.key) > ($1.value, $0.key) }) {
            let sample = ExportedMessage(time: 0, stamp: "", label: label, text: "", kind: "")
            let side = record.side(of: sample)
            let phoneSender = record.sender(of: sample), sender = names[side].flatMap { side == .unknown ? nil : $0 } ?? record.ownName(label, options) ?? phoneSender
            let basis = side == .unknown ? Sides.Basis.unknown : record.sides.basis(of: label)
            let given = Person.Given(label: label == Sides.noSender ? "" : label.trimmingCharacters(in: .whitespacesAndNewlines), messages: messages, basis: basis)
            let own = Sides.isHandle(Sides.normalized(label)) ? [PersonDetail(side: side, value: given.label, source: .messages)] : []
            if let at = people.firstIndex(where: { $0.side == side && $0.name == sender }) {
                owner[label] = at
                people[at].given.append(given)
                people[at].messages += messages
                people[at].details += own
            } else {
                owner[label] = people.count
                people.append(Person(name: sender, side: side, given: [given], details: own, messages: messages))
            }
            voices[label] = Voice(side: side, basis: basis, sender: sender, phoneSender: phoneSender, isShared: record.isShared(sample), details: [])
            switch side {
            case .me: counts.sent += messages
            case .them: counts.received += messages
            case .unknown: counts.unknown += messages
            }
            counts.byBasis[basis, default: 0] += messages
        }
        if counts.scheduled > 0 {
            // Nobody has sent these yet, so they are on nobody's count of messages.
            for message in record.messages where message.isPending(waiting) {
                if let at = owner[message.label] { people[at].messages -= 1 }
                if let basis = voices[message.label]?.basis { counts.byBasis[basis, default: 0] -= 1 }
                switch voices[message.label]?.side {
                case .me: counts.sent -= 1
                case .them: counts.received -= 1
                default: counts.unknown -= 1
                }
            }
        }
        // What the chat goes by, and what the reader added, is the busiest one's on that side.
        for side in [Sides.Side.them, .me] {
            let named = people.firstIndex { $0.side == side && (side != .them || Sides.matcher([record.chat])($0.name)) }
            guard let at = named ?? people.firstIndex(where: { $0.side == side }) else { continue }
            if side == .them { people[at].details += handles.map { PersonDetail(side: side, value: $0, source: .messages) } }
            people[at].details += record.details.filter { $0.side == side }
        }
        for at in people.indices {
            var kept: [PersonDetail] = []
            for detail in people[at].details where !Sides.matcher(kept.map(\.value))(detail.value) { kept.append(detail) }
            people[at].details = kept
        }
        for (label, at) in owner { voices[label]?.details = people[at].details }
        counts.byBasis = counts.byBasis.filter { $0.value > 0 }
        // Only now: who is who goes by the names Messages gave.
        if options.usesOwnNames, !record.title.isEmpty { (chatInMessages, record.chat) = (record.chat, record.title) } else { chatInMessages = nil }
        self.record = record
        self.voices = voices
        self.people = people
        self.counts = counts
    }

    var count: Int { record.messages.count }
    var items: some Sequence<Item> { (0..<count).lazy.map { Item(document: self, index: $0) } }
    subscript(_ index: Int) -> Item { Item(document: self, index: index) }

    /// The first and last message that went out: the span the cover gives.
    var span: (first: TimeInterval, last: TimeInterval)? {
        let sent = counts.scheduled == 0 ? nil : record.messages.filter { !$0.isPending(waiting) }
        guard let first = (sent ?? record.messages).first?.time, let last = (sent ?? record.messages).last?.time else { return nil }
        return (first, last)
    }

    // MARK: What is not here

    /// Messages held back because they had not been sent yet.
    var scheduledLeftOut: Int { record.scheduled.count }
    var gaps: [Stretch] { record.gaps }
    var skipped: [SkippedStretch] { record.skipped }
    var floor: Date? { record.floor }
    var filter: ExportRecord.Part? { record.part }

    /// One message, as it stands in this file.
    struct Item {
        let document: ExportDocument
        let index: Int

        private var record: ExportRecord { document.record }
        private var voice: Voice? { document.voices[message.label] }
        var message: ExportedMessage { document.record.messages[index] }
        /// Its number in the whole chat, as far as that has been read (`ExportRecord.number`).
        var wholeNumber: Int { document.record.number(index) }
        /// The number this file prints.
        var number: Int { document.options.numbering == .wholeChat ? wholeNumber : index + 1 }
        var date: Date { Date(timeIntervalSince1970: message.time) }
        var side: Sides.Side { voice?.side ?? .unknown }
        var basis: Sides.Basis { voice?.basis ?? .unknown }
        /// The one name this person goes by in the file.
        var sender: String { voice?.sender ?? "Unknown" }
        /// The one Messages has for them, which the spreadsheet always keeps to.
        var phoneSender: String { voice?.phoneSender ?? "Unknown" }
        /// The name exactly as iPhone gave it, blank when it gave none.
        var givenSender: String { message.label == Sides.noSender ? "" : message.label }
        /// Both people's messages carry this name.
        var isShared: Bool { voice?.isShared ?? false }
        var details: [PersonDetail] { voice?.details ?? [] }
        /// It had not been sent when the chat was read.
        var isPending: Bool { document.counts.scheduled > 0 && message.isPending(document.waiting) }
        var attachments: [SavedAttachment] { document.record.attachments[index] ?? [] }
        /// It has text, and a photo or file that isn't here. Without text the placeholder says so.
        var lacksAttachment: Bool { attachments.isEmpty && message.showsAttachment && !text.isEmpty }

        /// Its words. iOS marks an attachment's place in the text with an object-replacement
        /// character, which prints as a box, and hands over a payment, a game or a poll as
        /// nothing but a replacement character.
        var text: String {
            let message = message
            guard message.text.unicodeScalars.contains(where: { $0 == "\u{FFFC}" || $0 == "\u{FFFD}" }) else { return message.text }
            let text = message.text.replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            return text == "\u{FFFD}" ? "" : text
        }

        /// Its words, or what stands for a message that has neither words nor a file here.
        var body: String {
            let text = text
            return text.isEmpty && attachments.isEmpty ? Exporter.noText : text
        }
    }
}
