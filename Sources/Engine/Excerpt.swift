import Foundation

/// Some of a chat's messages, picked by their bookmarks or by a search, for one file. Every file
/// made from it says that it is an excerpt, how it was picked and of how many messages. It is
/// never kept with the other choices: a later file must not lack messages because of it.
struct Excerpt: Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case bookmarks, search }

    var kind: Kind
    /// The bookmark's label, or what was typed in the search. "" when there was neither.
    var words = ""
    /// What else the search asked for: who, when, photos.
    var asked: [String] = []
    /// As the marks name them (`Marks.refs`).
    var messages: Set<Marks.Message>
    /// How many messages before and after each come along, so that it can be read as it was said.
    var around = 0

    static let aroundChoices = [0, 2, 5, 10]

    /// What it holds, after a number: "bookmarked messages", "messages found by a search for “rent”".
    func what(_ count: Int, strike: (String) -> String = { $0 }) -> String {
        let one = count == 1, words = strike(words)
        switch kind {
        case .bookmarks: return one ? "bookmarked message" : "bookmarked messages" + (words.isEmpty ? "" : " with the label “\(words)”")
        case .search:
            return (one ? "message" : "messages") + " found by a search" + (words.isEmpty ? "" : " for “\(words)”") + (asked.isEmpty ? "" : " (\(asked.joined(separator: ", ")))")
        }
    }

    /// Every message the search found in one chat. Those that are alike in every way are all found, so each
    /// has its turn.
    init(search query: SearchIndex.Query, hits: [SearchIndex.Hit]) {
        (kind, words) = (.search, query.text.trimmingCharacters(in: .whitespacesAndNewlines))
        asked = Self.asked(query)
        var turns: [Marks.Message: Int] = [:]
        messages = Set(hits.map { hit in
            let first = Marks.Message(id: Marks.key(hit.message), time: hit.message.time), turn = turns[first, default: 0] + 1
            turns[first] = turn
            return turn == 1 ? first : Marks.Message(id: "\(first.id).\(turn)", time: first.time)
        })
    }

    init(bookmarks: [Marks.Bookmark], label: String = "") {
        (kind, words, messages) = (.bookmarks, label, Set(bookmarks.map(\.message)))
    }

    private static func asked(_ query: SearchIndex.Query) -> [String] {
        let day = DateFormatter()
        (day.dateStyle, day.timeStyle) = (.medium, .none)
        var asked: [String] = []
        if let side = query.side { asked.append(side == .me ? "sent messages only" : "received messages only") }
        if query.hasAttachment { asked.append("messages with a photo or file only") }
        if let from = query.from { asked.append("from \(day.string(from: Date(timeIntervalSince1970: from)))") }
        if let to = query.to { asked.append("up to \(day.string(from: Date(timeIntervalSince1970: to - 1)))") }
        return asked
    }
}

extension ExportRecord {
    /// What an excerpt came to, once it was taken.
    struct Taken: Sendable, Equatable {
        let excerpt: Excerpt
        /// Which of the messages here were picked. The rest came along with them.
        var picked: Set<Int>
        /// How many messages the whole read holds that went out.
        let total: Int
        /// Some that a search found are redacted, and are not here for that reason. How many is
        /// not said: that would tell what was in them.
        let hidesRedacted: Bool
    }

    /// Only the messages at these places and those around them, with the numbers they have in the
    /// whole chat. What the read could not get is still said, for the whole of it.
    func taking(_ excerpt: Excerpt, at picked: [Int], scheduled waiting: Set<Int>, hidesRedacted: Bool) -> ExportRecord {
        var places: [Int] = []
        for index in picked {
            let from = max(index - excerpt.around, places.last.map { $0 + 1 } ?? 0), to = min(messages.count - 1, index + excerpt.around)
            if from <= to { places += from...to }
        }
        var part = self
        part.messages = places.map { messages[$0] }
        part.numbers = places.map(number)
        part.attachments = [:]
        let chosen = Set(picked)
        var taken = Taken(excerpt: excerpt, picked: [], total: messages.count, hidesRedacted: hidesRedacted)
        for (index, place) in places.enumerated() {
            if let saved = attachments[place] { part.attachments[index] = saved }
            if chosen.contains(place) { taken.picked.insert(index) }
        }
        part.scheduled = scheduled.enumerated().filter { waiting.contains($0.offset) }.map(\.element)
        part.taken = taken
        return part
    }
}

extension ExportDocument {
    var excerpt: ExportRecord.Taken? { record.taken }

    /// What the cover, and every other file, says about it.
    var excerptWords: String? {
        guard let taken = excerpt else { return nil }
        let picked = taken.picked.count, all = count - counts.scheduled, excerpt = taken.excerpt
        let strike = { [redactor = record.redactor] (text: String) in redactor?.strike(text) ?? text }
        var words = "\(picked.formatted()) \(excerpt.what(picked, strike: strike))"
        if excerpt.around > 0 { words += ", with up to \(excerpt.around) messages before and after each: \(all.formatted()) in all" }
        words += ", of the \(taken.total.formatted()) messages read. Picked by the person exporting. The rest of the conversation is not in this file"
        if taken.hidesRedacted { words += ". Messages that are redacted are not among those a search finds" }
        return words
    }
}
