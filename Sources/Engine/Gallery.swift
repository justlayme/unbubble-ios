import Foundation
import UniformTypeIdentifiers

/// The photos, videos, sound and files of a chat, and the links in it, newest first.
struct Gallery: Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case photo, video, audio, document, link

        /// By the end of its name alone: the file is not opened to find out.
        init(file: String) {
            guard let type = UTType(filenameExtension: (file as NSString).pathExtension.lowercased()) else { self = .document; return }
            self = type.conforms(to: .image) ? .photo : type.conforms(to: .audio) ? .audio : type.conforms(to: .audiovisualContent) ? .video : .document
        }

        var title: String {
            switch self {
            case .photo: "Photos"
            case .video: "Videos"
            case .audio: "Audio"
            case .document: "Files"
            case .link: "Links"
            }
        }

        func words(_ count: Int) -> String {
            let one = switch self {
            case .photo: "photo"
            case .video: "video"
            case .audio: "sound file"
            case .document: "file"
            case .link: "link"
            }
            return "\(count.formatted()) \(one)\(count == 1 ? "" : "s")"
        }
    }

    struct Item: Identifiable, Sendable, Equatable {
        /// Its file's name in the chat's folder, which no other has.
        var id: String { file.id }
        /// Its message's place in the chat.
        let index: Int
        let file: SavedAttachment
        let kind: Kind
        static func == (a: Item, b: Item) -> Bool { a.id == b.id && a.index == b.index }
    }

    struct Link: Identifiable, Sendable, Equatable {
        /// Where it is: the message's place, and its turn in the message.
        let index: Int
        let turn: Int
        let url: URL
        /// As it is written in the message.
        let text: String
        var id: String { "\(index) \(turn)" }
    }

    private(set) var items: [Item] = []
    private(set) var links: [Link] = []

    /// Goes through the whole chat for its links, so call it off the main thread.
    init(_ record: ExportRecord) {
        items = Self.files(of: record).reversed()
        for index in record.messages.indices.reversed() {
            let message = record.messages[index]
            // A reaction repeats the words it answers.
            guard !message.isReaction else { continue }
            if Task.isCancelled { return }
            let words = message.text as NSString
            for (turn, link) in PDFText.links(in: message.text).enumerated() { links.append(Link(index: index, turn: turn, url: link.url, text: words.substring(with: link.range))) }
        }
    }

    /// Everything that was sent with the messages, oldest first.
    static func files(of record: ExportRecord) -> [Item] {
        record.attachments.keys.sorted().flatMap { index in (record.attachments[index] ?? []).map { Item(index: index, file: $0, kind: Kind(file: $0.file)) } }
    }

    func items(_ kind: Kind) -> [Item] { items.filter { $0.kind == kind } }
    func count(_ kind: Kind) -> Int { kind == .link ? links.count : items.count { $0.kind == kind } }
    /// Those there is something of.
    var kinds: [Kind] { Kind.allCases.filter { count($0) > 0 } }

    // MARK: As one zip

    /// What went into a zip, and what did not.
    struct Packed: Sendable, Equatable {
        var added = 0
        /// On the list and not to be read from the phone.
        var missing = 0
    }

    /// The files in one zip, each named by its date and sender, with a list of them: when each was
    /// sent, by whom, in which message, what it was called, and its SHA-256. `document` is what
    /// every other file is made from, so what is redacted is not in it.
    static func zip(_ document: ExportDocument, only: Set<String>? = nil, named what: String = "Photos and files", to url: URL? = nil,
                    progress: (Double) -> Void = { _ in }) throws -> (url: URL, packed: Packed) {
        var chosen: [(item: ExportDocument.Item, file: SavedAttachment)] = []
        for item in document.items { for file in item.attachments where only?.contains(file.id) ?? true { chosen.append((item, file)) } }
        guard !chosen.isEmpty else { throw Failure.nothing }
        let url = url ?? Exporter.destination("\(Exporter.base(document)) - \(Exporter.plainName(what))", "zip")
        let whole = max(1, chosen.reduce(0) { $0 + $1.file.bytes }), date = Exporter.fixed("yyyy-MM-dd HH.mm.ss", zone: document.zone)
        let time = Exporter.fixed("yyyy-MM-dd'T'HH:mm:ssxxx", zone: document.zone)
        var packed = Packed(), done = 0, taken: Set<String> = [], rows = ["\u{FEFF}" + ["File", "Sent", "Sender", "Message Number", "Name As Given", "Bytes", "SHA-256"].map(Exporter.strictCell).joined(separator: ",")]
        do {
            let zip = try ZipWriter(url, zone: document.zone)
            for (item, file) in chosen {
                try Task.checkCancellation()
                let sender = item.sender, given = file.givenName ?? "", facts = [time.string(from: item.date), sender, String(item.number), given]
                guard FileManager.default.isReadableFile(atPath: file.url.path) else {
                    packed.missing += 1
                    rows.append(([""] + facts + ["", "Not on this \(deviceName) any more"]).map(Exporter.strictCell).joined(separator: ","))
                    continue
                }
                let name = name("\(date.string(from: item.date)) \(sender)", given.isEmpty ? file.file : given, &taken)
                let kind = Kind(file: file.file)
                // Photos, sound and video are packed small already.
                let added = try zip.add(name, from: file.url, date: item.date, deflates: kind == .document) { bytes in
                    done += bytes
                    progress(min(0.99, Double(done) / Double(whole)))
                }
                packed.added += 1
                rows.append(([name] + facts + [String(added.bytes), added.sha256]).map(Exporter.strictCell).joined(separator: ","))
            }
            guard packed.added > 0 else { throw Failure.gone }
            try zip.add("List.csv", Data((rows.joined(separator: "\r\n") + "\r\n").utf8))
            try zip.finish()
        } catch {
            try? FileManager.default.removeItem(at: url)
            if case CocoaError.fileWriteOutOfSpace = error { throw Exporter.Failure.noSpace }
            throw error
        }
        Exporter.protect(url)
        return (url, packed)
    }

    /// "2026-05-28 14.03.22 Alex Rivera beach.jpg", with a number when there is another.
    private static func name(_ start: String, _ given: String, _ taken: inout Set<String>) -> String {
        let end = (given as NSString).pathExtension, own = end.isEmpty ? given : String(given.dropLast(end.count + 1))
        let suffix = end.isEmpty ? "" : "." + Exporter.plainName(end)
        let plain = Exporter.plainName("\(start) \(own)").split(separator: " ").joined(separator: " ").clipped(to: 160)
        var name = plain + suffix, turn = 2
        while !taken.insert(name.lowercased()).inserted { name = "\(plain) \(turn)\(suffix)"; turn += 1 }
        return name
    }

    enum Failure: LocalizedError {
        case nothing, gone

        var errorDescription: String? {
            switch self {
            case .nothing: "There is nothing to put in it. What you left out of files is left out here too."
            case .gone: "None of these files are on this \(deviceName) any more."
            }
        }
    }
}
