import Foundation

/// The people of one chat or of all of them, as contact cards or as a spreadsheet: their names,
/// and the numbers and emails that came with the messages or that the reader added.
struct PeopleFiles: Sendable, Equatable {
    struct Person: Sendable, Equatable {
        /// The reader's own name for them, or the one from Messages.
        var name: String
        var nameInMessages: String
        var side: Sides.Side
        var details: [PersonDetail]
        /// The chats they are in, as the list calls them.
        var chats: [String]
    }

    let people: [Person]
    enum Kind: Sendable { case cards, spreadsheet }

    enum Failure: LocalizedError {
        case nobody
        var errorDescription: String? { "No numbers, emails or names of your own have been kept for these people." }
    }

    /// Those there is something to say about beyond what the message list has: a number, an
    /// email, or a name the reader gave.
    init(_ people: [Person]) {
        var kept: [Person] = []
        for person in people where !person.details.isEmpty || person.name != person.nameInMessages {
            // The same person in two chats is one card when a number or an email says so. A name
            // alone does not: two people can be called Alex.
            if let at = kept.firstIndex(where: { other in other.side == person.side && (person.side == .me || person.details.contains { mine in other.details.contains { Sides.matcher([$0.value])(mine.value) } }) }) {
                for detail in person.details where !Sides.matcher(kept[at].details.map(\.value))(detail.value) { kept[at].details.append(detail) }
                for chat in person.chats where !kept[at].chats.contains(chat) { kept[at].chats.append(chat) }
                if kept[at].name == kept[at].nameInMessages, person.name != person.nameInMessages { kept[at].name = person.name }
            } else { kept.append(person) }
        }
        self.people = kept
    }

    /// The two people of a chat, from its folder. What is redacted in the chat is struck here too.
    /// Throws when that can't be read: then nothing may be made.
    static func people(in folder: URL, about: ChatLibrary.About, title: String) throws -> [Person] {
        let url = folder.appending(path: "marks.json")
        var marks = Marks()
        if FileManager.default.fileExists(atPath: url.path) {
            guard let data = try? Data(contentsOf: url), let found = try? JSONDecoder().decode(Marks.self, from: data) else { throw Exporter.Failure.redactionsShut }
            marks = found
        }
        var store = ProgressStore(folder: folder)
        guard let progress = store.load() else { return [] }
        return people(of: progress, about: about, title: title, redactor: Redactor(marks))
    }

    static func people(of progress: ExportProgress, about: ChatLibrary.About, title: String, redactor: Redactor?) -> [Person] {
        let sides = progress.sides, strike = { (text: String) in redactor?.strike(text) ?? text }
        let labels = progress.labels.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key).filter { $0 != Sides.noSender }
        return [Sides.Side.them, .me].map { side in
            let own = labels.filter { sides.side(of: $0) == side }
            func shown(_ label: String) -> String { (progress.shown[label] ?? label).trimmingCharacters(in: .whitespacesAndNewlines) }
            var details: [PersonDetail] = []
            func add(_ value: String, _ source: PersonDetail.Source, _ added: TimeInterval? = nil) {
                guard !Sides.matcher(details.map(\.value))(value) else { return }
                // One that is redacted is no longer a number, and is left out.
                if strike(value) == value { details.append(.init(side: side, value: value, source: source, added: added)) }
            }
            for name in (side == .them ? progress.names : []) + own.map(shown) where Sides.isHandle(Sides.normalized(name)) { add(name.trimmingCharacters(in: .whitespacesAndNewlines), .messages) }
            for detail in progress.details where detail.side == side { add(detail.value, detail.source, detail.added) }
            let given = own.map(shown).first { !$0.isEmpty && !Sides.isHandle(Sides.normalized($0)) }
            let inMessages = side == .them ? (given ?? progress.chat) : (given ?? "Me"), name = own.lazy.compactMap { about.names[$0] }.first { !$0.isEmpty } ?? inMessages
            return Person(name: strike(name), nameInMessages: strike(inMessages), side: side, details: details, chats: [strike(title)])
        }
    }

    // MARK: Files

    func file(_ kind: Kind, zone: TimeZone = .current, now: Date = Date()) throws -> ExportFile {
        guard !people.isEmpty else { throw Failure.nobody }
        let name = "Unbubble - People - " + Exporter.fixed("yyyy-MM-dd", zone: zone).string(from: now), url = Exporter.destination(name, kind == .cards ? "vcf" : "csv")
        do { try (kind == .cards ? cards() : spreadsheet(zone: zone)).write(to: url) } catch { try? FileManager.default.removeItem(at: url); throw error }
        Exporter.protect(url)
        return ExportFile(url: url)
    }

    /// vCard 3.0 (RFC 2426), which phones, computers and mail services all take.
    func cards() -> Data {
        var lines: [String] = []
        for person in people {
            lines += ["BEGIN:VCARD", "VERSION:3.0"]
            // The parts of a name are a guess, so the whole name is in FN as it is.
            let isHandle = Sides.isHandle(Sides.normalized(person.name)), parts = isHandle ? nil : PersonNameComponentsFormatter().personNameComponents(from: person.name)
            let fields = parts.map { [$0.familyName, $0.givenName, $0.middleName, $0.namePrefix, $0.nameSuffix].map { $0 ?? "" } } ?? ["", isHandle ? "" : person.name, "", "", ""]
            lines.append("N:" + fields.map(Self.escaped).joined(separator: ";"))
            lines.append("FN:" + Self.escaped(person.name))
            for detail in person.details { lines.append(detail.value.contains("@") ? "EMAIL;TYPE=INTERNET:\(Self.escaped(detail.value))" : "TEL;TYPE=VOICE:\(Self.escaped(detail.value))") }
            lines.append("END:VCARD")
        }
        return Data(lines.map(Self.folded).joined().utf8)
    }

    static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: ";", with: "\\;").replacingOccurrences(of: ",", with: "\\,")
            .replacingOccurrences(of: "\r\n", with: "\\n").replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "\r", with: "\\n")
    }

    /// No line longer than 75 bytes, and none cut inside a letter.
    static func folded(_ line: String) -> String {
        var out = "", used = 0
        for scalar in line.unicodeScalars {
            let size = String(scalar).utf8.count
            if used + size > 75 { out += "\r\n "; used = 1 }
            out.unicodeScalars.append(scalar)
            used += size
        }
        return out + "\r\n"
    }

    /// One row to a number or an email, and one for somebody who has only a name.
    func spreadsheet(zone: TimeZone = .current) -> Data {
        let date = Exporter.fixed("yyyy-MM-dd HH:mm:ss", zone: zone)
        var rows = [["Name", "Name In Messages", "Who", "Kind", "Number Or Email", "Where From", "Added", "Chats"]]
        for person in people {
            let start = [person.name, person.nameInMessages, person.side == .me ? "Owner of the \(deviceName)" : "Other person"], chats = person.chats.joined(separator: "; ")
            if person.details.isEmpty { rows.append(start + ["", "", "", "", chats]) }
            for detail in person.details {
                rows.append(start + [detail.value.contains("@") ? "Email" : "Phone", detail.value, Exporter.words(detail.source), detail.added.map { date.string(from: Date(timeIntervalSince1970: $0)) } ?? "", chats])
            }
        }
        return Data(("\u{FEFF}" + rows.map { $0.map(Exporter.strictCell).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n").utf8)
    }
}
