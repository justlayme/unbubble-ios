import CryptoKit
import PDFKit
import UIKit
import XCTest
@testable import Unbubble

/// What is redacted is in none of the files made after, in any place a file can hold it.
@MainActor
final class RedactionTests: XCTestCase {
    private let start = 1_780_000_000.0
    private var root: URL!
    private var engine: ExportEngine!
    /// Nothing made may hold any of these, in capitals or not.
    private let secrets = ["zanzibar", "4471", "the safe code", "holiday-secret", "SECRETPHOTO", "gone.txt"]

    override func setUp() async throws {
        ExportEngine.testToken = nil
        root = URL.applicationSupportDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let folder = root.appending(path: "chats/\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder.appending(path: "attachments"), withIntermediateDirectories: true)
        let texts: [(String, String, String)] = [
            ("Trisha Zanzibar", "Hi there", "Message"), ("Jo", "Meet me in Zanzibar, at ZANZIBAR beach", "Message"), ("Trisha Zanzibar", "the safe code is 4471", "Message"),
            ("Jo", "Loved “the safe code is 4471”", "Reaction"), ("Jo", "Laughed at “the safe code is…”", "Reaction"), ("Trisha Zanzibar", "\u{FFFC}", "Message"), ("Jo", "keep \u{FFFC}", "Message"),
            ("Trisha Zanzibar", "see https://zanzibar.example/a and https://ok.example", "Message"), ("Jo", "bye", "Message"), ("Trisha Zanzibar", "\u{FFFC}", "Message")]
        let stamp = Exporter.fixed("yyyy-MM-dd'T'HH:mm:ssxxx")
        var lines = Data()
        for (index, (label, text, kind)) in texts.enumerated() {
            let time = start + Double(index) * 3_600
            lines += try JSONEncoder().encode(ExportedMessage(time: time, stamp: stamp.string(from: Date(timeIntervalSince1970: time)), label: label, text: text, kind: kind)) + Data([10])
        }
        try lines.write(to: folder.appending(path: "messages.jsonl"))
        var saved = Data()
        for (index, name, text) in [(5, "2026-05-28 holiday-secret.txt", "SECRETPHOTO"), (6, "2026-05-28 zanzibar map.txt", "a map"), (9, "gone.txt", "SECRETPHOTO too")] {
            try Data(text.utf8).write(to: folder.appending(path: "attachments/\(name)"))
            saved += try JSONEncoder().encode(SavedAttachment(time: start + Double(index) * 3_600, file: name, bytes: text.utf8.count, name: String(name.dropFirst(name == "gone.txt" ? 0 : 11)))) + Data([10])
        }
        try saved.write(to: folder.appending(path: "attachments.jsonl"))
        var progress = ExportProgress()
        (progress.chat, progress.read, progress.finished, progress.isWhole, progress.readAt) = ("Trisha Zanzibar", texts.count, true, true, start + 90_000)
        progress.labels = ["trisha zanzibar": 5, "jo": 5]
        progress.shown = ["trisha zanzibar": "Trisha Zanzibar", "jo": "Jo"]
        var store = ProgressStore(folder: folder)
        store.save(progress)
        let log = ExportLog(url: folder.appending(path: "log.jsonl"))
        log.add(.init(.began, note: "Trisha Zanzibar"))
        log.add(.init(.finished, kept: texts.count))
        engine = ExportEngine(library: ChatLibrary(root: root.appending(path: "chats"), old: root.appending(path: "none")))
        XCTAssertEqual(engine.messageCount, 10)
    }

    override func tearDown() async throws {
        engine = nil
        try? FileManager.default.removeItem(at: root)
    }

    private func redact() async throws {
        let whole = try await engine.whole(), refs = Marks.refs(whole.messages)
        XCTAssertTrue(engine.redact(.phrase("Zanzibar", in: nil), reason: "Address"))
        XCTAssertTrue(engine.redact(.message(try XCTUnwrap(refs[2]))))
        XCTAssertTrue(engine.redact(.message(try XCTUnwrap(refs[9]))))
        XCTAssertTrue(engine.redact(.file("2026-05-28 holiday-secret.txt"), reason: "Private"))
    }

    /// Every place words can be in a file: its own bytes, what a zip in it holds, and for a
    /// PDF its text, its properties, its outline, its links and their notes.
    private func everything(in url: URL) throws -> [(place: String, text: String)] {
        let data = try Data(contentsOf: url)
        var found = [("name of \(url.pathExtension)", url.lastPathComponent), ("bytes of \(url.lastPathComponent)", String(decoding: data, as: UTF8.self))]
        if let pdf = PDFDocument(data: data) {
            found.append(("properties", "\(pdf.documentAttributes ?? [:])"))
            found.append(("text", pdf.string ?? ""))
            func outline(_ item: PDFOutline?) { if let item { found.append(("outline", item.label ?? "")); (0..<item.numberOfChildren).forEach { outline(item.child(at: $0)) } } }
            outline(pdf.outlineRoot)
            for page in (0..<pdf.pageCount).compactMap(pdf.page) { for note in page.annotations { found.append(("link", "\(note.url?.absoluteString ?? "") \(note.contents ?? "")")) } }
        } else if let zip = try? ZipReader(url) {
            for entry in zip.entries {
                let inside = root.appending(path: "inside-\(UUID().uuidString)", directoryHint: .isDirectory)
                try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: inside) }
                found.append(("name in zip", entry.name))
                var data = Data()
                try zip.read(entry) { data.append($0) }
                let file = inside.appending(path: entry.name.split(separator: "/").last.map(String.init) ?? "x")
                try data.write(to: file)
                found += try everything(in: file).map { ("\(entry.name): \($0.place)", $0.text) }
            }
        }
        return found
    }

    private func check(_ url: URL, _ what: String) throws {
        for (place, text) in try everything(in: url) {
            for secret in secrets { XCTAssertNil(text.range(of: secret, options: [.caseInsensitive, .diacriticInsensitive]), "\(what): \(secret) is in the \(place)") }
        }
    }

    func testNothingRedactedIsInAnyFile() async throws {
        // The one made before has it all, and its number must not help anyone test a guess.
        var options = ExportOptions()
        options.format = .csv
        let before = try await engine.file(options) { _ in }
        // The search itself finds them where they are.
        for format in [ExportOptions.Format.pdf, .package] {
            options.format = format
            let open = try await engine.file(options) { _ in }, places = try everything(in: open.url)
            for secret in ["zanzibar", "4471"] { XCTAssertTrue(places.contains { !$0.place.hasPrefix("name") && $0.text.lowercased().contains(secret) }, "\(format) \(secret)") }
        }
        try await redact()
        var sums: [String] = [try Exporter.digest(try await wholeDocument())]
        sums.append(SHA256.hash(data: try Data(contentsOf: before.url)).map { String(format: "%02x", $0) }.joined())
        for format in ExportOptions.Format.allCases {
            for layout in ExportOptions.Layout.allCases where layout == .transcript || format == .pdf {
                options = ExportOptions()
                (options.format, options.layout, options.caseName, options.exporter, options.usesOwnNames) = (format, layout, "Zanzibar v. Jo", "Jo", true)
                options.moreColumns = true
                let made = try await engine.file(options) { _ in }
                try check(made.url, "\(format) \(layout)")
                XCTAssertTrue(made.url.lastPathComponent.contains("redacted"), made.url.lastPathComponent)
                for (place, text) in try everything(in: made.url) { for sum in sums { XCTAssertFalse(text.contains(sum), "\(format): the unredacted SHA-256 is in the \(place)") } }
                let document = try await engine.document(options)
                let facts = Declaration.facts(document, file: made, sha256: "x")
                for kind in Declaration.Kind.allCases { for form in [Declaration.Form.pdf, .richText] { try check(try Declaration.file(kind, facts, as: form).url, "\(kind)") } }
                TemporaryFiles.empty(TemporaryFiles.messages)
            }
        }
        // What is copied and read on the preview comes from the same document.
        let copied = Exporter.copied(try await engine.document(ExportOptions()))
        for secret in secrets { XCTAssertFalse(copied.lowercased().contains(secret.lowercased()), copied) }
        XCTAssertTrue(copied.contains("[Redacted: Address]") && copied.contains("[Photo or file redacted: Private]"), copied)
        XCTAssertTrue(copied.contains("Loved [Redacted]") && copied.contains("Laughed at [Redacted]"), copied)
    }

    private func wholeDocument() async throws -> ExportDocument {
        var options = ExportOptions()
        options.showsRedacted = true
        return try await engine.document(options)
    }

    func testEachRedactionIsCountedAndSaid() async throws {
        let messages = engine.library.folder(engine.id).appending(path: "messages.jsonl"), stored = try Data(contentsOf: messages)
        try await redact()
        let document = try await engine.document(ExportOptions())
        XCTAssertEqual(document.count, 10, "no message goes missing without a mark")
        XCTAssertEqual([document.counts.redactedMessages, document.counts.redactedFiles], [2, 2])
        // Two in one message, one in a link, and two reactions that quote a redacted one.
        XCTAssertEqual(document.counts.redactedPassages, 5)
        XCTAssertEqual(document.counts.attachmentsWithout, 0, "a photo that was taken out is not a missing photo")
        XCTAssertTrue(document.facts(fingerprint: "").contains { $0.label == "Redacted" && $0.value.hasPrefix("2 messages, 5 passages of text") }, document.redaction)
        XCTAssertEqual(Set(document.people.map(\.side)), [.me, .them], "the two people stay two")
        // Each person's side is as it was before their name was struck.
        XCTAssertEqual(document[0].side, .them)
        XCTAssertEqual(try Data(contentsOf: messages), stored, "the messages on the phone are not touched")
        // One copy with everything in it, asked for.
        let whole = try await wholeDocument()
        XCTAssertEqual(whole[2].body, "the safe code is 4471")
        XCTAssertEqual(whole.counts.redacted, 0)
        // And back again.
        for redaction in engine.marks.marks.redactions { XCTAssertTrue(engine.unredact(redaction.id)) }
        let again = try await engine.document(ExportOptions())
        XCTAssertEqual(try Exporter.digest(again), try Exporter.digest(whole))
        XCTAssertNil(again.record.redactor)
        XCTAssertFalse(Exporter.base(again).contains("redacted"))
    }

    /// Marks that can't be read never pass for none.
    func testMarksThatCannotBeReadStopEveryFile() async throws {
        try await redact()
        let id = engine.id, url = engine.library.folder(id).appending(path: "marks.json")
        try Data(#"{"redactions":[{"what":{"later":{}}}]}"#.utf8).write(to: url)
        let engine = ExportEngine(library: ChatLibrary(root: root.appending(path: "chats"), old: root.appending(path: "none")))
        XCTAssertEqual(engine.id, id)
        do {
            _ = try await engine.file(ExportOptions()) { _ in }
            XCTFail("a file was made without the redactions")
        } catch { XCTAssertTrue(error.localizedDescription.contains("redacted"), error.localizedDescription) }
        XCTAssertFalse(engine.redact(.phrase("x", in: nil)), "nothing is written over them")
        let whole = try await engine.whole()
        XCTAssertEqual(whole.messages.count, 10, "it can still be read on the phone")
    }

    func testOneMessageOrOnePassage() async throws {
        let whole = try await engine.whole(), refs = Marks.refs(whole.messages)
        XCTAssertTrue(engine.redact(.phrase("there", in: refs[0])))
        XCTAssertFalse(engine.redact(.phrase("  ", in: nil)))
        let document = try await engine.document(ExportOptions())
        XCTAssertEqual(document[0].body, "Hi [Redacted]")
        XCTAssertEqual(document[1].body, "Meet me in Zanzibar, at ZANZIBAR beach")
        XCTAssertEqual(document.record.chat, "Trisha Zanzibar")
    }

    /// Bookmarks stay on their messages when older ones are read, and when two are alike.
    func testMarksStayOnTheirMessages() {
        func message(_ time: Double, _ text: String) -> ExportedMessage { .init(time: time, stamp: "s\(time)", label: "Jo", text: text, kind: "Message") }
        let first = [message(5, "ok"), message(5, "ok"), message(6, "yes")], refs = Marks.refs(first)
        XCTAssertEqual(Set(refs.values.map(\.id)).count, 3)
        let later = Marks.refs([message(1, "older")] + first, at: [5])
        XCTAssertEqual([later[1], later[2]], [refs[0], refs[1]])
        XCTAssertNil(later[3])
    }

    func testBookmarksAndLabels() async throws {
        let whole = try await engine.whole(), refs = Marks.refs(whole.messages), one = try XCTUnwrap(refs[1])
        XCTAssertTrue(engine.bookmark(one))
        XCTAssertTrue(engine.bookmark(one, label: " Plans ", note: "where"))
        XCTAssertEqual(engine.marks.marks.bookmarks.map(\.label), ["Plans"])
        XCTAssertEqual(engine.marks.marks.labels, ["Plans"])
        let again = MarkFile(folder: engine.library.folder(engine.id))
        XCTAssertEqual(again.marks, engine.marks.marks)
        XCTAssertEqual(again.marks.revision, "", "a bookmark changes nothing about a file")
        engine.removeLabel("Plans")
        XCTAssertEqual(engine.marks.marks.bookmarks.map(\.label), [""])
        engine.removeBookmark(one)
        XCTAssertTrue(engine.marks.marks.isEmpty)
    }
}
