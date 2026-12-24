import Foundation

/// What a file will leave out, looked at before it is made. It is taken from the same document the
/// file is made from, and the words that were to go are looked for in it once more.
struct RedactionReview: Sendable, Equatable {
    struct Row: Identifiable, Sendable, Equatable {
        /// The message's place in the file.
        let id: Int
        let number: Int
        let date: Date
        let sender: String
        /// As it will stand in the file.
        let text: String
        let files: Int
    }

    let messages, passages, files: Int
    let rows: [Row]
    /// How many messages the file has.
    let count: Int
    /// Words that were to be left out everywhere and are still in it somewhere. Nothing known leaves
    /// any; if something does, the reader is told before there is a file.
    let still: [String]
    /// How many photos and files stay in. Nobody has looked at what can be seen in them.
    let filesKept: Int
    /// The marks it was made with, so that a file made after another change is looked at again.
    let revision: String

    var isClean: Bool { still.isEmpty }

    /// Call off the main thread. `words` are those that go wherever they are in the chat.
    init(_ document: ExportDocument, words: [String]) throws {
        let counts = document.counts
        (messages, passages, files, count) = (counts.redactedMessages, counts.redactedPassages, counts.redactedFiles, document.count)
        (filesKept, revision) = (document.options.holdsPhotos ? counts.attachments : 0, document.record.redactor?.revision ?? "")
        var rows: [Row] = [], left = words.map { (word: $0, phrase: TextFold.Phrase($0)) }.filter { !$0.phrase.units.isEmpty }, still: [String] = []
        func look(_ text: String) {
            guard !left.isEmpty, !text.isEmpty else { return }
            let mapped = TextFold.Mapped(text)
            left.removeAll { item in
                guard !TextFold.ranges(of: item.phrase, in: mapped).isEmpty else { return false }
                still.append(item.word)
                return true
            }
        }
        for item in document.items {
            if item.index % 500 == 0 { try Task.checkCancellation() }
            let message = item.message
            // A mark's own words, "Redacted", are no leak of the word "redacted".
            look(message.redacted.isAny ? Self.unmarked(item.text) : item.text)
            for file in item.attachments { look(file.file); look(file.name ?? "") }
            if message.redacted.isAny {
                rows.append(.init(id: item.index, number: item.number, date: item.date, sender: item.sender, text: item.text, files: Int(message.redacted.files)))
            }
        }
        for person in document.people {
            look(Self.unmarked(person.name))
            for given in person.given { look(Self.unmarked(given.label)) }
            for detail in person.details { look(Self.unmarked(detail.value)) }
        }
        let options = document.options
        for text in [document.record.chat, document.chatInMessages ?? "", options.exporter, options.caseName, options.caseNumber, options.exhibit] { look(Self.unmarked(text)) }
        (self.rows, self.still) = (rows, still)
    }

    /// Without the marks: "[Redacted]", "[Redacted: Address]", "[Photo or file redacted]".
    private static func unmarked(_ text: String) -> String {
        text.replacing(#/\[(?:Redacted|Photo or file redacted)(?:: [^\]]*)?\]/#, with: "\u{0}")
    }
}
