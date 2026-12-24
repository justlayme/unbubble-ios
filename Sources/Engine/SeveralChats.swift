import Foundation

/// Several saved chats in one zip: a file for each, an index to find them by, and a list of all
/// of it with the SHA-256 of each file, which Check an export and `shasum` both read.
///
/// One chat is taken up at a time and let go before the next, so ten take no more memory than
/// the longest of them. Each file is the one the chat would give on its own.
enum SeveralChats {
    struct Order: Sendable, Equatable {
        /// What each chat is made as.
        enum Kind: String, CaseIterable, Sendable {
            case pdf, csv, both, text, html, json, bundle, package

            var formats: [ExportOptions.Format] {
                switch self {
                case .pdf: [.pdf]
                case .csv: [.csv]
                case .both: [.pdf, .csv]
                case .text: [.text]
                case .html: [.html]
                case .json: [.json]
                case .bundle: [.bundle]
                case .package: [.package]
                }
            }
        }

        var chats: [String]
        var kind = Kind.pdf
        var paper = ExportOptions.Paper.letter
        var days: ExportOptions.Days?
        var usesOwnNames = false
        /// For messages that a search through all chats found: which ones, chat by chat.
        var excerpts: [String: Excerpt] = [:]

        func options(_ chat: String, _ format: ExportOptions.Format) -> ExportOptions {
            var options = ExportOptions()
            (options.format, options.paper, options.days, options.usesOwnNames, options.excerpt) = (format, paper, days, usesOwnNames, excerpts[chat])
            return options
        }
    }

    /// One chat's line in the index.
    struct Line: Sendable, Equatable {
        var chat: String
        var files: [String] = []
        var bytes = 0
        var messages = 0, sent = 0, received = 0
        var first: TimeInterval?, last: TimeInterval?
        var redacted: String?, excerpt: String?
        /// What is missing from the file or not sure, as its first page says.
        var doubts: [String] = []
        /// Why there is no file of it.
        var left: String?
    }

    struct Made: Sendable {
        var file: ExportFile
        /// The files in it, by chat, with what each chat's log and its list of files are to say.
        var files: [String: [ExportFile]] = [:]
        var lines: [Line] = []
    }

    enum Failure: LocalizedError {
        case none([Line])
        var errorDescription: String? {
            switch self {
            case .none(let lines): "No file could be made of any of them. " + lines.prefix(3).map { "\($0.chat): \($0.left ?? "")" }.joined(separator: " ")
            }
        }
    }

    static let index = "Index.pdf", sheet = "Index.csv", readMe = "Read me first.txt"

    static func zip(_ chats: [SavedChat], _ order: Order, maker: ExportLog.Versions?, now: Date = Date(), progress: @escaping @Sendable (Double) -> Void = { _ in }) throws -> Made {
        let day = Exporter.fixed("yyyy-MM-dd").string(from: now), isExcerpt = !order.excerpts.isEmpty
        let name = "Unbubble - \(chats.count == 1 ? "1 chat" : "\(chats.count) chats") - \(day)" + (isExcerpt ? " - excerpt" : "")
        let url = Exporter.destination(name, "zip"), folder = name + "/"
        let place = Exporter.place ?? TemporaryFiles.messages, work = place.appending(path: "one-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: work) }
        do {
            let zip = try ZipWriter(url)
            var sums: [(name: String, sum: String)] = [], lines: [Line] = [], files: [String: [ExportFile]] = [:]
            var pages = 0, messages = 0, photos = ExportFile.Photos(added: 0, missing: 0)
            func put(_ added: ZipWriter.Added) { sums.append((String(added.name.dropFirst(folder.count)), added.sha256)) }

            let formats = order.kind.formats, digits = max(2, String(chats.count).count)
            for (turn, chat) in chats.enumerated() {
                try Task.checkCancellation()
                let share = 0.97 / Double(chats.count), start = share * Double(turn)
                var line = Line(chat: chat.name(turn + 1))
                do {
                    for (step, format) in formats.enumerated() {
                        try autoreleasepool {
                            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
                            defer { try? FileManager.default.removeItem(at: work) }
                            let document = try chat.document(order.options(chat.id, format), maker: maker)
                            guard document.count > 0 else { throw order.excerpts[chat.id] == nil ? SavedChat.Left.nothing : .nothingPicked }
                            var made = try Exporter.$place.withValue(work) {
                                try ExportEngine.told(try Exporter.file(document) { progress(start + share * (Double(step) + 0.95 * $0) / Double(formats.count)) }, document)
                            }
                            // Two chats can have one name, and the same first and last day.
                            let number = String(turn + 1), file = String(repeating: "0", count: max(0, digits - number.count)) + number + " " + made.url.lastPathComponent.replacing("Unbubble - ", with: "", maxReplacements: 1)
                            let isPacked = made.url.pathExtension == "zip"
                            let added = try zip.add(folder + file, from: made.url, date: now, deflates: !isPacked)
                            put(added)
                            if step == 0 { line = Self.line(document, chat) }
                            line.files.append(file)
                            line.bytes += added.bytes
                            if step == 0 { messages += document.count }
                            pages += made.pages ?? 0
                            if let had = made.photos { (photos.added, photos.missing) = (photos.added + had.added, photos.missing + had.missing) }
                            made.exhibit?.file = file
                            files[chat.id, default: []].append(made)
                        }
                    }
                } catch let left as SavedChat.Left where line.files.isEmpty {
                    // The others are still made, and the index says why this one isn't here.
                    line.left = left.words
                }
                lines.append(line)
                progress(start + share)
            }
            guard lines.contains(where: { !$0.files.isEmpty }) else { throw Failure.none(lines) }

            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            let list = work.appending(path: Self.index)
            FileManager.default.createFile(atPath: list.path, contents: nil, attributes: [.protectionKey: FileProtectionType.completeUnlessOpen])
            try pagesOf(lines, order, now: now).write(to: list, title: "Index of \(lines.count) chats")
            put(try zip.add(folder + Self.index, from: list, date: now))
            put(try zip.add(folder + Self.sheet, csv(lines), date: now))
            put(try zip.add(folder + Self.readMe, Data(readMe(lines, isExcerpt: isExcerpt).utf8), date: now))
            let manifest = try zip.add(folder + Exporter.PackageName.list, Data(sums.map { Exporter.sumLine($0.sum, $0.name) }.joined().utf8), date: now).sha256
            try zip.finish()
            Exporter.protect(url)
            progress(1)
            var file = ExportFile(url: url, manifest: manifest, list: Exporter.PackageName.list, pages: pages > 0 ? pages : nil)
            file.several = .init(chats: lines.count { $0.left == nil }, messages: messages, left: lines.filter { $0.left != nil }.map { "\($0.chat): \($0.left!)" })
            if order.kind.formats.contains(where: { order.options("", $0).holdsPhotos }) { file.photos = photos }
            return Made(file: file, files: files, lines: lines)
        } catch {
            try? FileManager.default.removeItem(at: url)
            if case CocoaError.fileWriteOutOfSpace = error { throw Exporter.Failure.noSpace }
            throw error
        }
    }

    private static func line(_ document: ExportDocument, _ chat: SavedChat) -> Line {
        // The list's own name for a chat is the reader's, and may hold what they redacted.
        var line = Line(chat: document.record.redactor?.strike(chat.title) ?? chat.title)
        (line.messages, line.sent, line.received) = (document.count, document.counts.sent, document.counts.received)
        (line.first, line.last) = (document.span?.first, document.span?.last)
        line.redacted = document.record.redactor == nil ? nil : document.redaction
        line.excerpt = document.excerptWords
        line.doubts = document.doubts.filter { !["Excerpt", "Redacted"].contains($0.label) }.map { "\($0.label): \($0.value)" }
        return line
    }

    // MARK: The index

    private static func pagesOf(_ lines: [Line], _ order: Order, now: Date) -> FlowPDF {
        let long = DateFormatter(), day = DateFormatter()
        (long.dateStyle, long.timeStyle, day.dateStyle, day.timeStyle) = (.long, .short, .long, .none)
        func date(_ time: TimeInterval) -> String { day.string(from: Date(timeIntervalSince1970: time)) }
        let here = lines.filter { $0.left == nil }
        var blocks: [FlowPDF.Block] = [
            .title(lines.count == 1 ? "Index of 1 chat" : "Index of \(lines.count.formatted()) chats"),
            .row("Files made on", long.string(from: now)), .row("Time zone", TimeZone.current.identifier),
            .row("Messages", here.reduce(0) { $0 + $1.messages }.formatted()),
        ]
        if !order.excerpts.isEmpty { blocks.append(.row("Excerpt", "These files hold only some messages of each chat, picked by the person exporting. The rest of each conversation is not here")) }
        if let days = order.days { blocks.append(.row("Dates chosen", days.from == days.to ? days.from : "\(days.from) to \(days.to)")) }
        blocks.append(.space)
        for (index, line) in lines.enumerated() {
            blocks += [.line, .heading("\(index + 1). \(line.chat)")]
            if let left = line.left { blocks += [.row("Not here", left), .space]; continue }
            blocks.append(.row(line.files.count == 1 ? "File" : "Files", line.files.joined(separator: "\n")))
            if let first = line.first, let last = line.last { blocks.append(.row("Dates", date(first) == date(last) ? date(first) : "\(date(first)) to \(date(last))")) }
            blocks.append(.row("Messages", "\(line.messages.formatted()) (\(line.sent.formatted()) sent, \(line.received.formatted()) received)"))
            if let excerpt = line.excerpt { blocks.append(.row("Excerpt", excerpt)) }
            if let redacted = line.redacted { blocks.append(.row("Redacted", redacted)) }
            blocks += line.doubts.map { doubt in
                let parts = doubt.split(separator: ": ", maxSplits: 1).map(String.init)
                return parts.count == 2 ? .row(parts[0], parts[1]) : .row("Note", doubt)
            }
            blocks.append(.space)
        }
        blocks += [.line, .note("Made with the Unbubble app from Messages on this \(deviceName). \(Exporter.PackageName.list) has the SHA-256 of every file here. \(ExportDocument.hashMeaning)")]
        return FlowPDF(blocks: blocks, paper: order.paper, footer: "Index")
    }

    private static func csv(_ lines: [Line]) -> Data {
        let stamp = Exporter.fixed("yyyy-MM-dd'T'HH:mm:ssxxx")
        func date(_ time: TimeInterval?) -> String { time.map { stamp.string(from: Date(timeIntervalSince1970: $0)) } ?? "" }
        var rows = [["Number", "Chat", "Files", "First Message", "Last Message", "Messages", "Sent", "Received", "Excerpt", "Redacted", "Missing Or Not Sure", "Why It Is Not Here"]]
        for (index, line) in lines.enumerated() {
            let isHere = line.left == nil
            rows.append([String(index + 1), line.chat, line.files.joined(separator: "; "), date(line.first), date(line.last), isHere ? String(line.messages) : "", isHere ? String(line.sent) : "",
                         isHere ? String(line.received) : "", line.excerpt ?? "", line.redacted ?? "", line.doubts.joined(separator: "; "), line.left ?? ""])
        }
        return Data([0xEF, 0xBB, 0xBF]) + Data(rows.map { $0.map(Exporter.strictCell).joined(separator: ",") + "\r\n" }.joined().utf8)
    }

    private static func readMe(_ lines: [Line], isExcerpt: Bool) -> String {
        let left = lines.filter { $0.left != nil }
        var text = ["Chats exported with Unbubble", ""]
        if isExcerpt { text += ["These are excerpts: only some messages of each chat, picked by the person exporting. Each file says how many of how many.", ""] }
        text += ["\(index) lists every chat with its dates, how many messages it has and what is missing. \(sheet) has the same as a spreadsheet.",
                 "Each chat's file has the number it has in the index."]
        if !left.isEmpty { text += ["", "Not here:"] + left.map { "\($0.chat): \($0.left!)" } }
        text += ["", "HOW TO CHECK THAT NOTHING HAS CHANGED", "",
                 "In Unbubble on an iPhone or iPad: choose Check an export and pick the zip. It works without the internet.",
                 "On a Mac: open the zip, open Terminal in the folder, and type shasum -a 256 -c \(Exporter.PackageName.list)",
                 "On Linux: the same with sha256sum -c \(Exporter.PackageName.list)", "", ExportDocument.hashMeaning]
        return text.joined(separator: "\r\n") + "\r\n"
    }
}
