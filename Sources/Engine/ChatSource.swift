import Foundation

/// What a file is made from, taken from a chat's own folder. The chat on the screen and one that
/// is only on the list go through the same lines here, so a file made of either says the same.
extension ExportProgress {
    func count(of side: Sides.Side) -> Int {
        let sides = sides
        return labels.reduce(0) { $0 + (sides.side(of: $1.key) == side ? $1.value : 0) }
    }

    var oneSided: OneSided? {
        OneSided(mine: count(of: .me), theirs: count(of: .them), unknown: count(of: .unknown), oneName: sides.oneName, knowsReader: knowsReader, quotes: quotes)
    }

    /// The name still owed its newest messages, when the read was stopped before that.
    var owedName: String? { finished && againMs != nil ? also.last : nil }
}

extension ExportRecord.Source {
    init(_ progress: ExportProgress, folder: URL, about: ChatLibrary.About?, marks: Marks, historyEdge: Date?, options: ExportOptions?) {
        let showsRedacted = options?.showsRedacted == true
        self.init(chat: progress.chat, sides: progress.sides, oneSided: progress.oneSided,
                  messagesURL: folder.appending(path: "messages.jsonl"), attachmentsURL: folder.appending(path: "attachments.jsonl"),
                  unread: progress.unread, capped: progress.capped, gaps: progress.gaps,
                  stoppedAt: progress.isCut ? Date(timeIntervalSince1970: progress.endMs / 1000) : nil,
                  readAt: progress.readAt.map(Date.init(timeIntervalSince1970:)), owedName: progress.owedName,
                  skipped: progress.skipped, floor: progress.floorMs.map { Date(timeIntervalSince1970: $0 / 1000) },
                  names: progress.names, details: progress.details, historyEdge: historyEdge,
                  phoneZones: progress.zones.compactMap(TimeZone.init(identifier:)),
                  unsent: progress.unsent, firstReadAt: progress.firstReadAt.map(Date.init(timeIntervalSince1970:)),
                  title: about?.title ?? "", ownNames: about?.names ?? [:],
                  redactor: showsRedacted ? nil : Redactor(marks),
                  isUncut: showsRedacted && !marks.redactions.isEmpty, excerpt: options?.excerpt)
    }
}

/// A saved chat to make a file of without opening it.
struct SavedChat: Sendable {
    let id: String
    let folder: URL
    let about: ChatLibrary.About
    let title: String

    /// Why there is no file of a chat among those that were asked for.
    enum Left: LocalizedError, Equatable {
        case shut, unfinished, redactionsShut, nothing, nothingPicked

        var errorDescription: String? { words }

        var words: String {
            switch self {
            case .shut: "It can't be read just now. Try again with this \(deviceName) unlocked."
            case .unfinished: "It has not been read to the end yet. Open it and finish reading, then make this again."
            case .redactionsShut: "What you redacted in it can't be read just now, so nothing was made of it."
            case .nothing: "It has no messages on those dates."
            case .nothingPicked: "None of the messages you picked can go into a file: they are redacted, or not on those dates."
            }
        }
    }

    /// What the reader left out of files. Never taken for nothing when it can't be read.
    func marks() throws -> Marks {
        let url = folder.appending(path: "marks.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return Marks() }
        guard let marks = ChatLibrary.read(Marks.self, url) else { throw Left.redactionsShut }
        return marks
    }

    /// What a list calls it in a file. The reader's own name for a chat can hold what they left out of files,
    /// so without knowing what that is, it goes by its number.
    func name(_ number: Int) -> String {
        guard let marks = try? marks() else { return "Chat \(number)" }
        return Redactor(marks)?.strike(title) ?? title
    }

    /// Everything a file is made from. The same is worked out here as when the chat is opened
    /// (`ExportEngine.review`), and nothing in the folder is changed. Call off the main thread.
    func document(_ options: ExportOptions, maker: ExportLog.Versions?) throws -> ExportDocument {
        let marks = options.showsRedacted ? ((try? self.marks()) ?? Marks()) : try self.marks()
        var store = ProgressStore(folder: folder)
        guard var progress = store.load() ?? ProgressStore.rebuilt(folder) else { throw Left.shut }
        guard progress.finished else { throw Left.unfinished }
        let waiting = progress.waiting, sides = progress.sides
        var reader = OneSided.Quotes.Reader(), kinds = ExportProgress.Kinds()
        try MessageFile.forEach(in: folder.appending(path: "messages.jsonl")) { message in
            kinds.add(message, waiting: waiting)
            guard !message.isPending(waiting) else { return }
            reader.add(message, sides.side(of: message.label))
        }
        try Task.checkCancellation()
        let edge = PhoneHistory.edge(progress.isWhole ? progress.phone : [:], chat: progress.days, floor: progress.floorMs.map { Date(timeIntervalSince1970: $0 / 1000) })
        progress.quotes = reader.quotes
        _ = progress.settle(kinds)
        let source = ExportRecord.Source(progress, folder: folder, about: about, marks: marks, historyEdge: edge, options: options)
        return ExportDocument(try ExportRecord.load(source), options: options, log: ExportLog.entries(folder.appending(path: "log.jsonl")), maker: maker)
    }
}
