import Foundation

/// Leaves out what the reader redacted, before anything is made of a chat. It goes over the
/// record that every file, preview and copy is made from, so what it takes out is not under a
/// black box or in a field nobody looks at: no exporter ever has it.
///
/// The messages on the phone are not changed. A mark stands in each place, and says nothing of
/// what was there, not even how long it was.
struct Redactor: Sendable, Equatable {
    let revision: String
    private let redactions: [Marks.Redaction]
    private let everywhere: [Phrase]

    private struct Phrase: Sendable, Equatable {
        let phrase: TextFold.Phrase
        let mark: String
    }

    static func mark(_ reason: String, file: Bool = false) -> String {
        let what = file ? "Photo or file redacted" : "Redacted", reason = reason.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return reason.isEmpty ? "[\(what)]" : "[\(what): \(reason)]"
    }

    init?(_ marks: Marks) {
        guard !marks.redactions.isEmpty else { return nil }
        (revision, redactions) = (marks.revision, marks.redactions)
        everywhere = marks.redactions.compactMap { redaction in
            guard case .phrase(let words, in: nil) = redaction.what else { return nil }
            return Phrase(phrase: .init(words), mark: Self.mark(redaction.reason))
        }.filter { !$0.phrase.units.isEmpty }
    }

    // MARK: Words

    /// A line of anything else a file can hold: a name, a note, a case, a file's own name.
    func strike(_ text: String) -> String { Self.strike(text, everywhere).text }

    private static func strike(_ text: String, _ phrases: [Phrase]) -> (text: String, count: Int) {
        guard !text.isEmpty, !phrases.isEmpty else { return (text, 0) }
        let mapped = TextFold.Mapped(text)
        var found: [(range: Range<String.Index>, mark: String)] = []
        for phrase in phrases { found += TextFold.ranges(of: phrase.phrase, in: mapped).map { ($0, phrase.mark) } }
        guard !found.isEmpty else { return (text, 0) }
        found.sort { $0.range.lowerBound < $1.range.lowerBound }
        // Where two overlap, both go, under the first one's mark.
        var merged: [(range: Range<String.Index>, mark: String)] = []
        for next in found {
            if let last = merged.last, next.range.lowerBound < last.range.upperBound {
                merged[merged.count - 1].range = last.range.lowerBound..<max(last.range.upperBound, next.range.upperBound)
            } else { merged.append(next) }
        }
        var result = "", from = text.startIndex
        for (range, mark) in merged {
            result += String(text.unicodeScalars[from..<range.lowerBound]) + mark
            from = range.upperBound
        }
        return (result + String(text.unicodeScalars[from...]), merged.count)
    }

    // MARK: Messages

    /// Goes over the messages, oldest first and the unsent ones among them, and the files
    /// saved with them. `Marks.refs` counts turns in this same order.
    func apply(to messages: inout [ExportedMessage], _ saved: inout [SavedAttachment]) {
        var whole: [Marks.Message: String] = [:], within: [Marks.Message: [Phrase]] = [:], files: [String: String] = [:]
        for redaction in redactions {
            let mark = Self.mark(redaction.reason)
            switch redaction.what {
            case .message(let message): whole[message] = whole[message] ?? redaction.reason
            case .phrase(let words, in: let message?): within[message, default: []].append(Phrase(phrase: .init(words), mark: mark))
            case .phrase: break
            case .file(let id): files[id] = files[id] ?? redaction.reason
            }
        }
        let refs = Marks.refs(messages, at: Set((Array(whole.keys) + Array(within.keys)).map(\.time)))
        let owners = saved.isEmpty ? [:] : ExportRecord.matched(saved, to: messages)
        var gone: [Int: (count: Int, reason: String)] = [:], taken: Set<String> = []
        // Several photos sent in one second can't be told apart by iPhone's dates, so with a
        // message that shows one they all go: which of them is that message's is a guess.
        var seconds: [Int: String] = [:]
        for (index, ref) in refs { if let reason = whole[ref], messages[index].showsAttachment || owners[index] != nil { seconds[Int(ref.time)] = reason } }
        for (index, items) in owners {
            for item in items {
                guard let reason = seconds[Int(item.time)] ?? files[item.id] else { continue }
                taken.insert(item.id)
                gone[index] = ((gone[index]?.count ?? 0) + 1, gone[index]?.reason ?? reason)
            }
        }
        // One that no message was found for has no row to mark, and goes all the same.
        saved.removeAll { taken.contains($0.id) || files[$0.id] != nil }

        var quoted = Quoted()
        for index in messages.indices {
            var message = messages[index]
            let ref = refs[index], original = message.text
            if let ref, let reason = whole[ref] {
                message.text = Self.mark(reason)
                (message.redacted.messages, message.redacted.files) = (1, UInt16(clamping: gone[index]?.count ?? 0))
            } else {
                let phrases = everywhere + (ref.flatMap { within[$0] } ?? [])
                let struck = Self.strike(message.text, phrases)
                (message.text, message.redacted.passages) = (struck.text, UInt16(clamping: struck.count))
                if gone[index] != nil || (seconds[Int(message.time)] != nil && message.showsAttachment) {
                    let count = max(1, gone[index]?.count ?? 0), mark = Self.mark(gone[index]?.reason ?? seconds[Int(message.time)] ?? "", file: true)
                    message.text = Self.markFiles(message.text, count: count, all: seconds[Int(message.time)] != nil, mark)
                    message.redacted.files = UInt16(clamping: count)
                }
            }
            guard message.redacted.isAny else { continue }
            if message.redacted.messages > 0 || message.redacted.passages > 0, !message.isReaction { quoted.add(original) }
            messages[index] = message
        }
        // A reaction quotes the message it answers, sometimes cut short.
        if !quoted.isEmpty {
            for index in messages.indices where messages[index].isReaction && messages[index].redacted.messages == 0 {
                guard let text = quoted.strike(messages[index].text) else { continue }
                messages[index].text = text
                messages[index].redacted.passages = max(1, messages[index].redacted.passages)
            }
        }
        for index in saved.indices { saved[index] = named(saved[index]) }
        Self.tellApart(&saved)
    }

    /// Puts the mark where the photos were in the text.
    private static func markFiles(_ text: String, count: Int, all: Bool, _ mark: String) -> String {
        guard text.contains("\u{FFFC}") else { return text.isEmpty ? mark : "\(mark) \(text)" }
        var left = all ? Int.max : count, isMarked = false, result = ""
        for scalar in text.unicodeScalars {
            if scalar == "\u{FFFC}", left > 0 {
                if !isMarked { result += mark }
                (left, isMarked) = (left - 1, true)
            } else { result.unicodeScalars.append(scalar) }
        }
        return result
    }

    private func named(_ item: SavedAttachment) -> SavedAttachment {
        let file = strike(item.file), name = item.name.map(strike)
        guard file != item.file || name != item.name else { return item }
        // The mark on a name can't hold a reason with a slash in it.
        var named = SavedAttachment(time: item.time, file: Exporter.plainName(file), bytes: item.bytes, name: name)
        (named.stored, named.folder) = (item.id, item.folder)
        return named
    }

    /// Two files whose names came to the same are numbered.
    private static func tellApart(_ saved: inout [SavedAttachment]) {
        var taken: Set<String> = []
        for index in saved.indices where !taken.insert(saved[index].file.lowercased()).inserted {
            let item = saved[index], url = URL(filePath: item.file), end = url.pathExtension.isEmpty ? "" : "." + url.pathExtension
            var turn = 2
            func name() -> String { String(item.file.dropLast(end.count)) + " \(turn)" + end }
            while !taken.insert(name().lowercased()).inserted { turn += 1 }
            var other = SavedAttachment(time: item.time, file: name(), bytes: item.bytes, name: item.name)
            (other.stored, other.folder) = (item.id, item.folder)
            saved[index] = other
        }
    }

    /// The texts something was taken from, as reactions quote them.
    private struct Quoted {
        private var exact: Set<[UInt32]> = [], starts: Set<[UInt32]> = [], all: [[UInt32]] = []
        private static let long = 24
        var isEmpty: Bool { all.isEmpty }

        private static func plain(_ text: some StringProtocol) -> [UInt32] {
            let folded = TextFold.folded(String(text)).filter { $0 != 0xFFFC }
            let words = folded.filter { $0 >= 0x80 || ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x7A) }.filter { $0 != 0x2026 }
            return words.isEmpty ? folded.filter { $0 != 32 } : words
        }

        mutating func add(_ text: String) {
            let plain = Self.plain(text)
            guard !plain.isEmpty, exact.insert(plain).inserted else { return }
            if plain.count >= Self.long { starts.insert(Array(plain.prefix(Self.long))) }
            all.append(plain)
        }

        /// The reaction without its quote, when it quotes one of these.
        func strike(_ text: String) -> String? {
            let close = text.lastIndex { "”\"“»」』›’'".contains($0) } ?? text.endIndex
            for open in text[..<close].indices.filter({ "“\"„«「『‹‘'".contains(text[$0]) }).prefix(4) {
                let inside = text[text.index(after: open)..<close], quote = Self.plain(inside)
                guard !quote.isEmpty else { continue }
                let isCut = inside.contains("…") || inside.contains("...")
                if exact.contains(quote) || (quote.count >= Self.long && starts.contains(Array(quote.prefix(Self.long)))) || (isCut && all.contains { $0.starts(with: quote) }) {
                    return String(text[..<open]) + Redactor.mark("")
                }
            }
            // Some languages quote without marks.
            guard all.count <= 200 else { return nil }
            let whole = Self.plain(text)
            return all.contains { $0.count >= 4 && Self.holds(whole, $0) } ? Redactor.mark("") : nil
        }

        private static func holds(_ text: [UInt32], _ part: [UInt32]) -> Bool {
            guard text.count >= part.count else { return false }
            return (0...(text.count - part.count)).contains { text[$0] == part[0] && text[$0..<($0 + part.count)].elementsEqual(part) }
        }
    }

    // MARK: Everything beside the messages

    /// The labels as they are to be written, no two of them alike: the two people must not come
    /// to be one by losing the part of their names that differs.
    func labels(_ labels: some Sequence<String>) -> [String: String] {
        guard !everywhere.isEmpty else { return [:] }
        var changed: [String: String] = [:], taken: Set<String> = []
        for label in Set(labels).sorted() {
            let struck = strike(label)
            guard struck != label else { continue }
            var name = struck, turn = 2
            while !taken.insert(Sides.normalized(name)).inserted { name = "\(struck) \(turn)"; turn += 1 }
            changed[label] = name
        }
        return changed
    }

    /// The log says how files were made before this one. A file made with other redactions, or
    /// none, is still in it, without the SHA-256 and the size that could be used to test a guess
    /// at what was taken out.
    func strike(_ entries: [ExportLog.Entry]) -> [ExportLog.Entry] {
        entries.map { entry in
            var entry = entry
            entry.note = entry.note.map(strike)
            if var file = entry.file, file.redactions != revision {
                (file.sha256, file.manifest, file.bytes, file.isWithheld) = ("", nil, 0, true)
                entry.file = file
            }
            return entry
        }
    }

    func strike(_ options: ExportOptions) -> ExportOptions {
        var options = options
        (options.exporter, options.caseName, options.caseNumber, options.exhibit) = (strike(options.exporter), strike(options.caseName), strike(options.caseNumber), strike(options.exhibit))
        if var bates = options.bates { bates.prefix = strike(bates.prefix); options.bates = bates }
        return options
    }
}

/// How much was taken out of one message.
struct Redacted: Sendable, Equatable {
    var messages: UInt16 = 0
    var passages: UInt16 = 0
    var files: UInt16 = 0
    var isAny: Bool { messages > 0 || passages > 0 || files > 0 }
}
