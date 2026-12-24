import CryptoKit
import Foundation
import Observation

/// What the reader puts beside a chat's messages: bookmarks, labels, and what is to be left out
/// of the files made from it. The messages themselves are never changed by any of it.
struct Marks: Codable, Equatable, Sendable {
    /// Which message a mark is on. A message has no name of its own in Messages, and its number
    /// moves when older ones are read, so it is known by what it is: its date, its sender's label
    /// and its text, as a hash, and its turn among messages that are alike in all three.
    struct Message: Codable, Hashable, Sendable {
        let id: String
        let time: TimeInterval
    }

    struct Bookmark: Codable, Equatable, Identifiable, Sendable {
        let message: Message
        /// One of `labels`, or "" for a plain bookmark.
        var label = ""
        var note = ""
        var at: TimeInterval
        var id: String { message.id }
    }

    /// One decision to leave something out. The words of `phrase` are here, on this phone, and in
    /// no file.
    struct Redaction: Codable, Equatable, Identifiable, Sendable {
        enum What: Codable, Equatable, Sendable {
            /// All of a message: its text, and its photos and files, also ones that come later.
            case message(Message)
            /// One photo or file, by its name in the chat's folder.
            case file(String)
            /// These words, wherever they are in the chat, or in one message only.
            case phrase(String, in: Message?)
        }

        var id = UUID().uuidString
        var what: What
        /// Printed beside the mark, when there is one.
        var reason = ""
        var at: TimeInterval
    }

    var bookmarks: [Bookmark] = []
    /// The reader's labels, in their order.
    var labels: [String] = []
    var redactions: [Redaction] = []
    /// A new one with every change to what is left out, so the log can tell files made before it
    /// from files made after. Drawn at random: it says nothing about what was redacted.
    var revision = ""

    init() {}

    /// A bookmark that can't be read is one bookmark less. A redaction that can't be read must
    /// never pass for none, so that one fails, and no file is made (`MarkFile`).
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        bookmarks = values.lenient(.bookmarks, [])
        labels = values.lenient(.labels, [])
        redactions = try values.decodeIfPresent([Redaction].self, forKey: .redactions) ?? []
        revision = values.lenient(.revision, "")
    }

    var isEmpty: Bool { bookmarks.isEmpty && labels.isEmpty && redactions.isEmpty }

    /// What a message is known by, but for its turn among equals.
    static func key(_ message: ExportedMessage) -> String {
        ExportEngine.key(message).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// The marks' own names for messages in the order they are read in. Only those of a time
    /// that has a mark on it are worked out when `times` is given.
    static func refs(_ messages: [ExportedMessage], at times: Set<TimeInterval>? = nil) -> [Int: Message] {
        var refs: [Int: Message] = [:], turns: [String: Int] = [:]
        for (index, message) in messages.enumerated() where times?.contains(message.time) ?? true {
            let key = key(message), turn = turns[key, default: 0] + 1
            turns[key] = turn
            refs[index] = Message(id: turn == 1 ? key : "\(key).\(turn)", time: message.time)
        }
        return refs
    }
}

/// The marks of one chat, in `marks.json` beside it.
@Observable
@MainActor
final class MarkFile {
    private(set) var marks = Marks()
    /// The file is there and can't be read. Nothing is written over it, and no file is made
    /// from the chat but one the reader asks for without redactions.
    private(set) var isShut = false
    private let url: URL

    init(folder: URL) {
        url = folder.appending(path: "marks.json")
        read()
    }

    func read() {
        guard FileManager.default.fileExists(atPath: url.path) else { (marks, isShut) = (Marks(), false); return }
        guard let data = try? Data(contentsOf: url), let found = try? JSONDecoder().decode(Marks.self, from: data) else { isShut = true; return }
        (marks, isShut) = (found, false)
    }

    /// False when the change could not be kept: then the marks are as they were.
    @discardableResult
    func edit(_ change: (inout Marks) -> Void) -> Bool {
        guard !isShut else { return false }
        var next = marks
        change(&next)
        guard next != marks else { return true }
        if next.redactions != marks.redactions { next.revision = UUID().uuidString }
        guard ChatLibrary.write(next, url) else { return false }
        marks = next
        return true
    }
}
